import 'package:material_ui/material_ui.dart';

import '../models/file_item.dart';
import '../services/trash_service.dart';
import '../state/app_state.dart';
import '../theme/clay_theme.dart';
import '../utils/format.dart';
import '../widgets/clay.dart';
import '../widgets/dialogs.dart';
import '../widgets/file_tile.dart';
import '../l10n/strings.dart';

class TrashScreen extends StatefulWidget {
  const TrashScreen({super.key});

  @override
  State<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends State<TrashScreen> {
  List<TrashEntry>? _entries;
  int _lastFs = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    if (state.fsVersion != _lastFs) {
      _lastFs = state.fsVersion;
      Future.microtask(() => mounted ? _load() : null);
    }
  }

  Future<void> _load() async {
    final roots = AppScope.read(context).volumeRoots;
    final list = await TrashService.list(roots);
    if (mounted) setState(() => _entries = list);
  }

  Future<void> _restore(TrashEntry e) async {
    final state = AppScope.read(context);
    try {
      final path = await TrashService.restore(e);
      state.fileSystemChanged(scanPaths: [path]);
      if (mounted) showToast(context, tr('Restored to ${e.originalPath}'));
    } catch (err) {
      if (mounted) showToast(context, describeError(err));
    }
  }

  Future<void> _deleteForever(TrashEntry e) async {
    final ok = await showConfirmDialog(
      context,
      title: tr('Delete permanently?'),
      message: tr('"${e.name}" will be gone forever.'),
      confirmLabel: tr('Delete'),
      icon: Icons.delete_forever_rounded,
      color: ClayColors.danger,
    );
    if (!ok || !mounted) return;
    final state = AppScope.read(context);
    try {
      await TrashService.deleteForever(e);
      state.fileSystemChanged();
    } catch (err) {
      if (mounted) showToast(context, describeError(err));
    }
  }

  Future<void> _empty() async {
    final ok = await showConfirmDialog(
      context,
      title: tr('Empty recycle bin?'),
      message: tr('This can\'t be undone.'),
      confirmLabel: tr('Empty'),
      icon: Icons.delete_sweep_rounded,
      color: ClayColors.danger,
    );
    if (!ok || !mounted) return;
    final state = AppScope.read(context);
    await runWithProgress<void>(
      context,
      title: tr('Emptying recycle bin'),
      cancellable: false,
      task: (_) => TrashService.empty(state.volumeRoots),
    );
    state.fileSystemChanged();
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    final total = entries?.fold<int>(0, (a, e) => a + e.size) ?? 0;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
              child: Row(
                children: [
                  ClayIconButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: tr('Back'),
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('Recycle bin'), style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                        Text(
                          entries == null ? 'Loading…' : '${entries.length} items · ${formatBytes(total)}',
                          style: const TextStyle(color: ClayColors.textSecondary, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                  if (entries != null && entries.isNotEmpty)
                    ClayIconButton(
                      icon: Icons.delete_sweep_rounded,
                      iconColor: ClayColors.danger,
                      tooltip: tr('Empty'),
                      onTap: _empty,
                    ),
                ],
              ),
            ),
            Expanded(
              child: entries == null
                  ? const Center(child: CircularProgressIndicator())
                  : entries.isEmpty
                  ? EmptyState(
                      icon: Icons.auto_delete_rounded,
                      title: tr('Recycle bin is empty'),
                      message: tr('Deleted files show here'),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(10, 4, 10, 40),
                        itemCount: entries.length,
                        itemBuilder: (_, i) {
                          final e = entries[i];
                          final item = FileItem(
                            path: e.originalPath,
                            isDir: e.isDir,
                            size: e.size,
                            modified: e.deletedAt,
                          );
                          return FileListTile(
                            item: item,
                            subtitle: tr('${formatBytes(e.size)} · deleted ${formatRelative(e.deletedAt)}'),
                            onTap: () => _entrySheet(e, item),
                            onMore: () => _entrySheet(e, item),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _entrySheet(TrashEntry e, FileItem item) {
    return showClaySheet<void>(
      context,
      builder: (ctx) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                FileThumb(item: item, size: 50),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(e.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                      Text(
                        tr('From ${item.parent}'),
                        style: const TextStyle(color: ClayColors.textSecondary, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClaySheetAction(
              icon: Icons.restore_rounded,
              label: tr('Restore'),
              color: ClayColors.success,
              onTap: () {
                Navigator.pop(ctx);
                _restore(e);
              },
            ),
            ClaySheetAction(
              icon: Icons.delete_forever_rounded,
              label: tr('Delete permanently'),
              color: ClayColors.danger,
              onTap: () {
                Navigator.pop(ctx);
                _deleteForever(e);
              },
            ),
          ],
        );
      },
    );
  }
}

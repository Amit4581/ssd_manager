import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../models/file_item.dart';
import '../services/file_service.dart';
import '../theme/clay_theme.dart';
import '../utils/format.dart';
import '../widgets/clay.dart';
import '../widgets/dialogs.dart';
import '../widgets/file_actions.dart';
import '../widgets/file_tile.dart';
import '../l10n/strings.dart';

/// Lists the contents of a ZIP archive without extracting it.
class ArchiveScreen extends StatefulWidget {
  const ArchiveScreen({super.key, required this.path});
  final String path;

  @override
  State<ArchiveScreen> createState() => _ArchiveScreenState();
}

class _ArchiveScreenState extends State<ArchiveScreen> {
  late final Future<List<({String name, int size, bool isDir})>> _entries = FileService.zipEntries(widget.path);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
              child: Row(
                children: [
                  ClayIconButton(icon: Icons.arrow_back_rounded, onTap: () => Navigator.of(context).maybePop()),
                  const SizedBox(width: 14),
                  const ClayIconBadge(icon: Icons.folder_zip_rounded, color: ClayColors.amber, size: 44),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      p.basename(widget.path),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: FutureBuilder(
                future: _entries,
                builder: (context, snap) {
                  if (snap.hasError) {
                    return EmptyState(
                      icon: Icons.error_outline_rounded,
                      title: tr('Can\'t read archive'),
                      message: describeError(snap.error!),
                    );
                  }
                  if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                  final entries = snap.data!.where((e) => !e.isDir).toList();
                  final total = entries.fold<int>(0, (a, e) => a + e.size);
                  return ListView.builder(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 120),
                    itemCount: entries.length + 1,
                    itemBuilder: (_, i) {
                      if (i == 0) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 14, left: 4),
                          child: Text(
                            tr('${entries.length} files · ${formatBytes(total)} uncompressed'),
                            style: const TextStyle(color: ClayColors.textSecondary),
                          ),
                        );
                      }
                      final e = entries[i - 1];
                      final item = FileItem(path: e.name, isDir: false, size: e.size, modified: DateTime.now());
                      return FileListTile(
                        item: item,
                        subtitle: '${formatBytes(e.size)} · ${p.dirname(e.name) == '.' ? '/' : p.dirname(e.name)}',
                        onTap: () {},
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: ClayPrimaryButton(
        label: tr('Extract'),
        icon: Icons.unarchive_rounded,
        onTap: () async {
          final item = await FileService.stat(widget.path);
          if (item != null && context.mounted) {
            await FileActions.extract(context, item, intoFolder: true);
          }
        },
      ),
    );
  }
}

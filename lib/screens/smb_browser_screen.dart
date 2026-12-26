import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/file_item.dart';
import '../services/file_service.dart';
import '../services/smb_service.dart';
import '../state/app_state.dart';
import '../theme/clay_theme.dart';
import '../widgets/clay.dart';
import '../widgets/dialogs.dart';
import '../widgets/file_actions.dart';
import '../widgets/file_tile.dart';
import '../l10n/strings.dart';

/// Browses one saved network location: its shares, then folders inside.
class SmbBrowserScreen extends StatefulWidget {
  const SmbBrowserScreen({super.key, required this.connection});

  final SmbConnection connection;

  @override
  State<SmbBrowserScreen> createState() => _SmbBrowserScreenState();
}

class _SmbBrowserScreenState extends State<SmbBrowserScreen> {
  SmbSession? _session;

  /// null while showing the list of shares.
  String? _share;
  String _dir = '';

  List<String> _shares = [];
  List<RemoteEntry> _entries = [];
  bool _loading = true;
  String? _error;
  final Set<String> _selected = {};

  @override
  void initState() {
    super.initState();
    _connect();
  }

  @override
  void dispose() {
    _session?.close();
    super.dispose();
  }

  Future<void> _connect() async {
    try {
      _session = await SmbSession.open(widget.connection);
      if (widget.connection.share.isNotEmpty) {
        _share = widget.connection.share;
      }
      await _reload();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = describeSmbError(e);
        });
      }
    }
  }

  Future<void> _reload() async {
    final s = _session;
    if (s == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (_share == null) {
        final shares = await s.listShares();
        if (!mounted) return;
        setState(() {
          _shares = shares;
          _loading = false;
        });
      } else {
        final showHidden = AppScope.read(context).showHidden;
        final list = await s.list(_share!, _dir);
        list.removeWhere((e) => !showHidden && e.hidden);
        list.sort((a, b) {
          if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
        if (!mounted) return;
        setState(() {
          _entries = list;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = describeSmbError(e);
        });
      }
    }
  }

  void _go(String? share, String dir) {
    setState(() {
      _share = share;
      _dir = dir;
      _selected.clear();
      _entries = [];
    });
    _reload();
  }

  bool get _atTop => _share == null || (_dir.isEmpty && widget.connection.share.isNotEmpty);

  void _back() {
    if (_selected.isNotEmpty) {
      setState(_selected.clear);
    } else if (_dir.isNotEmpty) {
      final i = _dir.lastIndexOf('/');
      _go(_share, i < 0 ? '' : _dir.substring(0, i));
    } else if (_share != null && widget.connection.share.isEmpty) {
      _go(null, '');
    } else {
      Navigator.of(context).pop();
    }
  }

  FileItem _asItem(RemoteEntry e) => FileItem(path: e.path, isDir: e.isDir, size: e.size, modified: e.modified);

  // ---------------------------------------------------------------- actions

  Future<void> _openFile(RemoteEntry e) async {
    final cache = await getTemporaryDirectory();
    final dir = Directory(p.join(cache.path, 'smb', widget.connection.id));
    await dir.create(recursive: true);
    final local = p.join(dir.path, e.name);
    if (File(local).existsSync()) File(local).deleteSync();
    if (!mounted) return;
    final ok = await runWithProgress<List<String>>(
      context,
      title: tr('Opening ${e.name}'),
      task: (pr) => _session!.download(_share!, [e], dir.path, pr),
    );
    if (ok == null || !mounted) return;
    final f = File(ok.first);
    await FileActions.open(
      context,
      FileItem(path: f.path, isDir: false, size: f.lengthSync(), modified: DateTime.now()),
    );
  }

  Future<void> _download(List<RemoteEntry> items) async {
    final state = AppScope.read(context);
    final downloads = p.join(state.primaryRoot, 'Download');
    final current = state.currentFolder;
    final dest = await showClaySheet<String>(
      context,
      builder: (ctx) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(4, 4, 4, 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(tr('Save to'), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              ),
            ),
            ClaySheetAction(
              icon: Icons.download_rounded,
              label: tr('Downloads'),
              subtitle: downloads,
              color: ClayColors.blue,
              onTap: () => Navigator.pop(ctx, downloads),
            ),
            if (current != null && current != downloads)
              ClaySheetAction(
                icon: Icons.folder_rounded,
                label: tr('Folder open in Files'),
                subtitle: current,
                onTap: () => Navigator.pop(ctx, current),
              ),
            for (final v in state.volumes.skip(1))
              ClaySheetAction(
                icon: Icons.usb_rounded,
                label: v.name,
                subtitle: v.path,
                color: ClayColors.teal,
                onTap: () => Navigator.pop(ctx, v.path),
              ),
          ],
        );
      },
    );
    if (dest == null || !mounted) return;
    await Directory(dest).create(recursive: true);
    if (!mounted) return;
    final res = await runWithProgress<List<String>>(
      context,
      title: items.length == 1 ? tr('Downloading ${items.first.name}') : tr('Downloading ${items.length} items'),
      task: (pr) => _session!.download(_share!, items, dest, pr),
    );
    if (res == null || !mounted) return;
    state.fileSystemChanged(scanPaths: res);
    setState(_selected.clear);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('Saved to ${p.basename(dest)}')),
        action: SnackBarAction(
          label: tr('Show'),
          onPressed: () {
            state.openInBrowser(dest);
            Navigator.of(context).popUntil((r) => r.isFirst);
          },
        ),
      ),
    );
  }

  Future<void> _upload(List<String> paths, {bool move = false}) async {
    final state = AppScope.read(context);
    final res = await runWithProgress<bool>(
      context,
      title: paths.length == 1 ? tr('Uploading ${p.basename(paths.first)}') : tr('Uploading ${paths.length} items'),
      task: (pr) async {
        await _session!.upload(_share!, paths, _dir, pr);
        return true;
      },
    );
    if (res != true || !mounted) return;
    if (move) {
      for (final path in paths) {
        try {
          await FileService.deleteForever(path);
        } catch (_) {}
      }
      state.fileSystemChanged();
    }
    state.clearClipboard();
    if (!mounted) return;
    showToast(context, move ? 'Moved to ${widget.connection.label}' : 'Uploaded');
    _reload();
  }

  Future<void> _newFolder() async {
    final name = await showNameDialog(
      context,
      title: tr('New folder'),
      icon: Icons.create_new_folder_rounded,
      confirmLabel: tr('Create'),
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    try {
      await _session!.mkdir(_share!, _dir.isEmpty ? name.trim() : '$_dir/${name.trim()}');
      _reload();
    } catch (e) {
      if (mounted) showToast(context, describeSmbError(e));
    }
  }

  Future<void> _rename(RemoteEntry e) async {
    final name = await showNameDialog(context, title: tr('Rename'), initial: e.name, confirmLabel: tr('Rename'));
    if (name == null || name.trim().isEmpty || name.trim() == e.name || !mounted) return;
    final parent = p.posix.dirname(e.path);
    final to = parent == '.' ? name.trim() : '$parent/${name.trim()}';
    try {
      await _session!.rename(_share!, e.path, to);
      _reload();
    } catch (err) {
      if (mounted) showToast(context, describeSmbError(err));
    }
  }

  Future<void> _delete(List<RemoteEntry> items) async {
    final ok = await showConfirmDialog(
      context,
      title: items.length == 1 ? tr('Delete "${items.first.name}"?') : tr('Delete ${items.length} items?'),
      message: tr('This can\'t be undone.'),
      confirmLabel: tr('Delete'),
      icon: Icons.delete_forever_rounded,
      color: ClayColors.danger,
    );
    if (!ok || !mounted) return;
    final res = await runWithProgress<bool>(
      context,
      title: tr('Deleting'),
      cancellable: false,
      task: (pr) async {
        for (final e in items) {
          pr.label.value = e.name;
          await _session!.delete(_share!, e);
        }
        return true;
      },
    );
    if (!mounted) return;
    setState(_selected.clear);
    if (res == true) showToast(context, tr('Deleted'));
    _reload();
  }

  void _itemMenu(RemoteEntry e) {
    showClaySheet<void>(
      context,
      builder: (ctx) {
        void run(VoidCallback f) {
          Navigator.pop(ctx);
          f();
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
              child: Row(
                children: [
                  FileThumb(item: _asItem(e), size: 40, preview: false),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      e.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                    ),
                  ),
                ],
              ),
            ),
            if (!e.isDir)
              ClaySheetAction(icon: Icons.open_in_new_rounded, label: tr('Open'), onTap: () => run(() => _openFile(e))),
            ClaySheetAction(
              icon: Icons.download_rounded,
              label: tr('Download to phone'),
              color: ClayColors.blue,
              onTap: () => run(() => _download([e])),
            ),
            ClaySheetAction(
              icon: Icons.drive_file_rename_outline_rounded,
              label: tr('Rename'),
              color: ClayColors.teal,
              onTap: () => run(() => _rename(e)),
            ),
            ClaySheetAction(
              icon: Icons.delete_outline_rounded,
              label: tr('Delete'),
              color: ClayColors.danger,
              onTap: () => run(() => _delete([e])),
            ),
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------- build

  String get _title {
    if (_share == null) return widget.connection.label;
    if (_dir.isEmpty) return _share!;
    return p.posix.basename(_dir);
  }

  String get _subtitle {
    if (_share == null) return 'Choose a shared folder';
    return '${widget.connection.host}/${_share!}${_dir.isEmpty ? '' : '/$_dir'}';
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final clip = state.clipboard;
    final selecting = _selected.isNotEmpty;
    final selectedItems = _entries.where((e) => _selected.contains(e.path)).toList();

    return PopScope(
      canPop: _atTop && !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                child: Row(
                  children: [
                    ClayIconButton(
                      icon: selecting ? Icons.close_rounded : Icons.arrow_back_rounded,
                      tooltip: selecting ? tr('Clear selection') : tr('Back'),
                      onTap: _back,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            selecting ? '${_selected.length} selected' : _title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
                          ),
                          if (!selecting)
                            Text(
                              _subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: ClayColors.textMuted, fontSize: 12.5),
                            ),
                        ],
                      ),
                    ),
                    if (_share != null && !selecting) ...[
                      ClayIconButton(
                        icon: Icons.create_new_folder_outlined,
                        tooltip: tr('New folder'),
                        onTap: _newFolder,
                      ),
                      const SizedBox(width: 10),
                    ],
                    ClayIconButton(icon: Icons.refresh_rounded, tooltip: tr('Refresh'), onTap: _reload),
                  ],
                ),
              ),
              Expanded(child: _body()),
            ],
          ),
        ),
        bottomNavigationBar: selecting
            ? _BottomBar(
                children: [
                  _BarAction(Icons.download_rounded, 'Download', () => _download(selectedItems)),
                  _BarAction(
                    Icons.delete_outline_rounded,
                    'Delete',
                    () => _delete(selectedItems),
                    color: ClayColors.danger,
                  ),
                ],
              )
            : (_share != null && clip != null)
            ? _BottomBar(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Text(
                        '${clip.paths.length} item${clip.paths.length == 1 ? '' : 's'} from your phone',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  TextButton(onPressed: state.clearClipboard, child: Text(tr('Cancel'))),
                  const SizedBox(width: 6),
                  ClayPrimaryButton(
                    label: clip.move ? tr('Move here') : tr('Upload here'),
                    icon: Icons.upload_rounded,
                    onTap: () => _upload(clip.paths, move: clip.move),
                  ),
                ],
              )
            : null,
      ),
    );
  }

  Widget _body() {
    if (_loading && _entries.isEmpty && _shares.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return EmptyState(
        icon: Icons.cloud_off_rounded,
        title: tr('Can\'t open this folder'),
        message: _error!,
        action: ClayPrimaryButton(label: tr('Try again'), icon: Icons.refresh_rounded, onTap: _reload),
      );
    }
    if (_share == null) {
      if (_shares.isEmpty) {
        return EmptyState(
          icon: Icons.folder_off_rounded,
          title: tr('No shared folders'),
          message: tr('No shared folders'),
        );
      }
      return RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 40),
          children: [
            for (final s in _shares)
              FileListTile(
                item: FileItem(path: s, isDir: true, size: 0, modified: DateTime.now()),
                subtitle: tr('Shared folder'),
                preview: false,
                onTap: () => _go(s, ''),
              ),
          ],
        ),
      );
    }
    final hasClip = AppScope.of(context).clipboard != null;
    if (_entries.isEmpty) {
      return EmptyState(
        icon: Icons.folder_open_rounded,
        title: tr('This folder is empty'),
        message: hasClip ? 'Tap Upload here' : null,
      );
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 40),
        itemCount: _entries.length,
        itemBuilder: (_, i) {
          final e = _entries[i];
          final selected = _selected.contains(e.path);
          return FileListTile(
            item: _asItem(e),
            preview: false,
            selected: selected,
            selectionMode: _selected.isNotEmpty,
            onTap: () {
              if (_selected.isNotEmpty) {
                setState(() => selected ? _selected.remove(e.path) : _selected.add(e.path));
              } else if (e.isDir) {
                _go(_share, e.path);
              } else {
                _openFile(e);
              }
            },
            onLongPress: () => setState(() => _selected.add(e.path)),
            onMore: () => _itemMenu(e),
          );
        },
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ClayContainer(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        radius: 24,
        padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
        child: Row(children: children),
      ),
    );
  }
}

class _BarAction extends StatelessWidget {
  const _BarAction(this.icon, this.label, this.onTap, {this.color = ClayColors.textPrimary});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

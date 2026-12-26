import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/file_item.dart';
import '../services/file_service.dart';
import '../services/usb_drive_service.dart';
import '../state/app_state.dart';
import '../theme/clay_theme.dart';
import '../utils/format.dart';
import '../widgets/clay.dart';
import '../widgets/dialogs.dart';
import '../widgets/file_actions.dart';
import '../widgets/file_tile.dart';
import '../widgets/radial_menu.dart';
import 'phone_picker_screen.dart';
import '../l10n/strings.dart';

/// Browses an NTFS USB drive (e.g. an SSD) through the app's own driver,
/// and copies files both ways.
///
/// With [incoming] set, the screen is a destination picker: the user opens a
/// folder and taps "Copy here" to put those phone files on the drive.
class UsbDriveScreen extends StatefulWidget {
  const UsbDriveScreen({super.key, this.incoming, this.moveIncoming = false});

  final List<String>? incoming;
  final bool moveIncoming;

  @override
  State<UsbDriveScreen> createState() => _UsbDriveScreenState();
}

class _UsbDriveScreenState extends State<UsbDriveScreen> {
  UsbDriveInfo? _drive;
  final List<(String, int)> _stack = [];
  List<UsbEntry> _entries = [];
  bool _loading = true;
  String? _error;
  final Set<int> _selected = {};
  List<String>? _incoming;

  /// Items copied or cut on the drive itself, waiting to be pasted.
  _DriveClip? _clip;
  bool _searchOpen = false;
  String _filter = '';
  final _searchCtl = TextEditingController();

  List<UsbEntry> get _visible {
    if (_filter.isEmpty) return _entries;
    final q = _filter.toLowerCase();
    return _entries.where((e) => e.name.toLowerCase().contains(q)).toList();
  }

  void _closeSearch() {
    setState(() {
      _searchOpen = false;
      _filter = '';
      _searchCtl.clear();
    });
  }

  @override
  void initState() {
    super.initState();
    _incoming = widget.incoming;
    _open();
  }

  @override
  void dispose() {
    // Releasing the drive lets Android see it again.
    UsbDriveService.close();
    _searchCtl.dispose();
    super.dispose();
  }

  String get _driveName => _drive?.label ?? 'USB drive';

  Future<void> _open() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await UsbDriveService.open();
      _drive = d;
      if (mounted) {
        AppScope.read(context)
          ..lastUsbLabel = d.label
          ..setUsbSpace(d.total, d.free);
      }
      _stack
        ..clear()
        ..add((d.label, UsbDriveService.rootRef));
      await _reload();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = UsbDriveService.describe(e);
        });
      }
    }
  }

  int get _ref => _stack.last.$2;

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final showHidden = AppScope.read(context).showHidden;
      final list = await UsbDriveService.list(_ref);
      list.removeWhere((e) => e.hidden && (!showHidden || e.name.startsWith(r'$')));
      list.sort((a, b) {
        if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      if (!mounted) return;
      setState(() {
        _entries = list;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = UsbDriveService.describe(e);
        });
      }
    }
  }

  /// Re-reads drive info (free space) after a write.
  Future<void> _refreshInfo() async {
    try {
      final d = await UsbDriveService.open();
      if (mounted) {
        setState(() => _drive = d);
        AppScope.read(context).setUsbSpace(d.total, d.free);
      }
    } catch (_) {}
  }

  void _enter(UsbEntry e) {
    setState(() {
      _filter = '';
      _searchCtl.clear();
      _stack.add((e.name, e.ref));
      _selected.clear();
      _entries = [];
    });
    _reload();
  }

  void _goTo(int depth) {
    if (depth >= _stack.length - 1) return;
    setState(() {
      _stack.removeRange(depth + 1, _stack.length);
      _selected.clear();
      _entries = [];
    });
    _reload();
  }

  void _back() {
    if (_searchOpen) {
      _closeSearch();
    } else if (_selected.isNotEmpty) {
      setState(_selected.clear);
    } else if (_stack.length > 1) {
      _goTo(_stack.length - 2);
    } else {
      Navigator.of(context).pop();
    }
  }

  FileItem _asItem(UsbEntry e) => FileItem(path: e.name, isDir: e.isDir, size: e.size, modified: e.modified);

  // ---------------------------------------------------------------- drive → phone

  Future<void> _openFile(UsbEntry e) async {
    final cache = await getTemporaryDirectory();
    final dir = Directory(p.join(cache.path, 'usb_open'));
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    await dir.create(recursive: true);
    if (!mounted) return;
    final paths = await runWithProgress<List<String>>(
      context,
      title: tr('Opening ${e.name}'),
      task: (pr) => UsbDriveService.copy([e.ref], dir.path, pr),
    );
    if (paths == null || paths.isEmpty || !mounted) return;
    final f = File(paths.first);
    await FileActions.open(context, FileItem(path: f.path, isDir: false, size: f.lengthSync(), modified: e.modified));
  }

  Future<void> _copyToPhone(List<UsbEntry> items) async {
    final state = AppScope.read(context);
    final downloads = p.join(state.primaryRoot, 'Download');
    final current = state.currentFolder;
    var dest = await showClaySheet<String>(
      context,
      builder: (ctx) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SheetTitle(tr('Copy to phone')),
            ClaySheetAction(
              icon: Icons.folder_open_rounded,
              label: tr('Choose a folder…'),
              subtitle: tr('Pick a phone folder'),
              color: ClayColors.primary,
              onTap: () => Navigator.pop(ctx, '?'),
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
                color: ClayColors.amber,
                onTap: () => Navigator.pop(ctx, current),
              ),
          ],
        );
      },
    );
    if (dest == '?' && mounted) {
      final picked = await Navigator.of(context).push<List<String>>(
        MaterialPageRoute(
          builder: (_) => PhonePickerScreen(
            title: items.length == 1 ? tr('Save ${items.first.name}') : tr('Save ${items.length} items'),
            actionLabel: tr('Save here'),
            chooseFolder: true,
          ),
        ),
      );
      dest = picked?.firstOrNull;
    }
    final to = dest;
    if (to == null || !mounted) return;
    final res = await runWithProgress<List<String>>(
      context,
      title: items.length == 1 ? tr('Copying ${items.first.name}') : tr('Copying ${items.length} items'),
      task: (pr) => UsbDriveService.copy([for (final e in items) e.ref], to, pr),
    );
    if (res == null || !mounted) return;
    state.fileSystemChanged(scanPaths: res);
    setState(_selected.clear);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('Copied to ${p.basename(to)} on your phone')),
        action: SnackBarAction(
          label: tr('Show'),
          onPressed: () {
            state.openInBrowser(to);
            Navigator.of(context).popUntil((r) => r.isFirst);
          },
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- phone → drive

  Future<void> _pickFromPhone() async {
    final paths = await Navigator.of(context).push<List<String>>(
      MaterialPageRoute(
        builder: (_) => PhonePickerScreen(title: tr('Add to $_driveName'), actionLabel: tr('Copy here')),
      ),
    );
    if (paths == null || paths.isEmpty || !mounted) return;
    await _copyIn(paths, move: false);
  }

  Future<void> _pasteClipboard() async {
    final state = AppScope.read(context);
    final clip = state.clipboard;
    if (clip == null) return;
    final ok = await _copyIn(clip.paths, move: clip.move);
    if (ok && clip.move) state.clearClipboard();
  }

  /// Copies phone [paths] into the open folder. Returns true on success.
  Future<bool> _copyIn(List<String> paths, {required bool move}) async {
    final existing = paths.where((s) => FileSystemEntity.typeSync(s) != FileSystemEntityType.notFound).toList();
    if (existing.isEmpty) {
      showToast(context, tr('Those files are no longer on the phone'));
      return false;
    }
    final folder = _stack.last.$1;
    final names = await runWithProgress<List<String>>(
      context,
      title: existing.length == 1
          ? 'Copying ${p.basename(existing.first)} to $_driveName'
          : 'Copying ${existing.length} items to $_driveName',
      task: (pr) => UsbDriveService.copyIn(existing, _ref, pr),
      onError: _showWriteError,
    );
    if (names == null || !mounted) {
      await _reload();
      return false;
    }
    final state = AppScope.read(context);
    if (move) {
      for (final s in existing) {
        try {
          await FileService.deleteForever(s);
        } catch (_) {}
      }
      state.fileSystemChanged(scanPaths: existing);
    }
    await _reload();
    _refreshInfo();
    if (!mounted) return true;
    final renamed = names.where((n) => !existing.any((s) => p.basename(s) == n)).length;
    showToast(
      context,
      '${move ? 'Moved' : 'Copied'} ${names.length} item${names.length == 1 ? '' : 's'} to $folder'
      '${renamed > 0 ? ' ($renamed renamed to avoid a clash)' : ''}',
    );
    return true;
  }

  /// Destination-picker mode: copy the files Files sent us into this folder.
  Future<void> _copyIncomingHere() async {
    final incoming = _incoming;
    if (incoming == null) return;
    final ok = await _copyIn(incoming, move: widget.moveIncoming);
    if (ok && mounted) setState(() => _incoming = null);
  }

  void _showWriteError(Object e) {
    final msg = UsbDriveService.describe(e);
    final windowsHint = msg.contains('Windows did not shut the drive down');
    showDialog<void>(
      context: context,
      builder: (ctx) => ClayDialog(
        title: windowsHint ? tr('Drive needs a clean eject from Windows') : tr('Couldn\'t copy to the drive'),
        icon: windowsHint ? Icons.laptop_windows_rounded : Icons.error_outline_rounded,
        iconColor: ClayColors.warning,
        actions: [ClayPrimaryButton(label: tr('OK'), onTap: () => Navigator.pop(ctx))],
        child: Text(
          windowsHint
              ? 'Windows marked this drive "in use", so it is read-only for now. Your files are safe.\n\n'
                    'Fix: on the PC, use "Safely Remove Hardware" before unplugging.'
              : msg,
          style: const TextStyle(color: ClayColors.textSecondary, height: 1.4),
        ),
      ),
    );
  }

  Future<void> _newFolder() async {
    final name = await showNameDialog(
      context,
      title: tr('New folder on $_driveName'),
      confirmLabel: tr('Create'),
      icon: Icons.create_new_folder_rounded,
      selectBaseName: false,
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    final clean = name.trim();
    if (RegExp(r'[\\/:*?"<>|]').hasMatch(clean)) {
      showToast(context, tr('A name can\'t contain \\ / : * ? " < > |'));
      return;
    }
    try {
      await UsbDriveService.mkdir(_ref, clean);
      await _reload();
    } catch (e) {
      if (mounted) _showWriteError(e);
    }
  }

  bool _badName(String name) {
    if (RegExp(r'[\\/:*?"<>|]').hasMatch(name)) {
      showToast(context, tr('A name can\'t contain \\ / : * ? " < > |'));
      return true;
    }
    return false;
  }

  Future<void> _newFile() async {
    final name = await showNameDialog(
      context,
      title: tr('New file in ${_stack.last.$1}'),
      initial: 'New file.txt',
      confirmLabel: tr('Create'),
      icon: Icons.note_add_rounded,
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    final clean = name.trim();
    if (_badName(clean)) return;
    try {
      await UsbDriveService.newFile(_ref, clean);
      await _reload();
      if (mounted) showToast(context, tr('Created $clean'));
    } catch (e) {
      if (mounted) _showWriteError(e);
    }
  }

  Future<void> _rename(UsbEntry e) async {
    final name = await showNameDialog(
      context,
      title: tr('Rename'),
      initial: e.name,
      confirmLabel: tr('Rename'),
      selectBaseName: !e.isDir,
    );
    if (name == null || !mounted) return;
    final clean = name.trim();
    if (clean.isEmpty || clean == e.name || _badName(clean)) return;
    try {
      await UsbDriveService.rename(_ref, e.name, clean);
      setState(_selected.clear);
      await _reload();
      if (mounted) showToast(context, tr('Renamed to $clean'));
    } catch (err) {
      if (mounted) _showWriteError(err);
    }
  }

  /// Puts items on the drive's own clipboard; paste them in another folder.
  void _setClip(List<UsbEntry> items, {required bool move}) {
    setState(() {
      _clip = _DriveClip(
        refs: [for (final e in items) e.ref],
        names: [for (final e in items) e.name],
        srcDir: _ref,
        srcName: _stack.last.$1,
        move: move,
      );
      _selected.clear();
    });
    showToast(
      context,
      '${move ? 'Cut' : 'Copied'} ${items.length == 1 ? '"${items.first.name}"' : '${items.length} items'}. '
      'Open a folder and tap Paste here.',
    );
  }

  Future<void> _pasteDrive() async {
    final clip = _clip;
    if (clip == null) return;
    final what = clip.names.length == 1 ? '"${clip.names.first}"' : '${clip.names.length} items';
    if (clip.move && clip.srcDir == _ref) {
      showToast(context, tr('Those items are already in this folder'));
      return;
    }
    final names = await runWithProgress<List<String>>(
      context,
      title: '${clip.move ? 'Moving' : 'Copying'} $what',
      cancellable: !clip.move,
      task: (pr) => clip.move
          ? UsbDriveService.moveWithin(clip.refs, clip.srcDir, _ref)
          : UsbDriveService.copyWithin(clip.refs, clip.srcDir, _ref, pr),
      onError: _showWriteError,
    );
    await _reload();
    if (names == null || !mounted) return;
    setState(() => _clip = null);
    _refreshInfo();
    final renamed = names.where((n) => !clip.names.contains(n)).length;
    showToast(
      context,
      '${clip.move ? 'Moved' : 'Copied'} $what to ${_stack.last.$1}'
      '${renamed > 0 ? ' ($renamed renamed to avoid a clash)' : ''}',
    );
  }

  Future<void> _share(UsbEntry e) async {
    final cache = await getTemporaryDirectory();
    final dir = Directory(p.join(cache.path, 'usb_share'));
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    await dir.create(recursive: true);
    if (!mounted) return;
    final paths = await runWithProgress<List<String>>(
      context,
      title: tr('Preparing ${e.name}'),
      task: (pr) => UsbDriveService.copy([e.ref], dir.path, pr),
    );
    if (paths == null || paths.isEmpty || !mounted) return;
    await FileActions.share(context, paths);
  }

  void _details(UsbEntry e) {
    final where = [for (final s in _stack) s.$1].join(' › ');
    showClaySheet<void>(
      context,
      builder: (ctx) {
        Widget row(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 96,
                child: Text(k, style: const TextStyle(color: ClayColors.textMuted, fontSize: 13.5)),
              ),
              Expanded(
                child: SelectableText(v, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        );
        final ext = p.extension(e.name).replaceFirst('.', '').toUpperCase();
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                FileThumb(item: _asItem(e), size: 44, preview: false),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(e.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            row('Type', e.isDir ? 'Folder' : (ext.isEmpty ? 'File' : '$ext file')),
            if (!e.isDir) row('Size', '${formatBytes(e.size)} (${e.size} bytes)'),
            row('Modified', formatDate(e.modified)),
            row('Location', where),
            row('Drive', '$_driveName (NTFS)'),
            if (e.hidden) row('Hidden', 'Yes'),
            const SizedBox(height: 8),
          ],
        );
      },
    );
  }

  Future<void> _delete(List<UsbEntry> items) async {
    final what = items.length == 1 ? '"${items.first.name}"' : '${items.length} items';
    final ok = await showConfirmDialog(
      context,
      title: tr('Delete $what?'),
      message:
          'This removes ${items.length == 1 ? 'it' : 'them'} from $_driveName for good. '
          'USB drives have no recycle bin.',
      confirmLabel: tr('Delete'),
      icon: Icons.delete_rounded,
      color: ClayColors.danger,
    );
    if (!ok || !mounted) return;
    final res = await runWithProgress<bool>(
      context,
      title: tr('Deleting $what'),
      cancellable: false,
      task: (_) async {
        await UsbDriveService.delete(_ref, [for (final e in items) e.ref]);
        return true;
      },
      onError: _showWriteError,
    );
    setState(_selected.clear);
    await _reload();
    _refreshInfo();
    if (res == true && mounted) showToast(context, tr('Deleted $what'));
  }

  // ---------------------------------------------------------------- menus

  void _itemMenu(UsbEntry e) {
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
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          e.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                        ),
                        Text(
                          e.isDir ? formatDate(e.modified) : '${formatBytes(e.size)} · ${formatDate(e.modified)}',
                          style: const TextStyle(color: ClayColors.textMuted, fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            ClaySheetAction(
              icon: e.isDir ? Icons.folder_open_rounded : Icons.open_in_new_rounded,
              label: tr('Open'),
              onTap: () => run(() => e.isDir ? _enter(e) : _openFile(e)),
            ),
            ClaySheetAction(
              icon: Icons.copy_rounded,
              label: tr('Copy'),
              subtitle: tr('Paste on this drive'),
              color: ClayColors.primary,
              onTap: () => run(() => _setClip([e], move: false)),
            ),
            ClaySheetAction(
              icon: Icons.content_cut_rounded,
              label: tr('Move'),
              subtitle: tr('Move on this drive'),
              color: ClayColors.primaryLight,
              onTap: () => run(() => _setClip([e], move: true)),
            ),
            ClaySheetAction(
              icon: Icons.download_rounded,
              label: tr('Copy to phone'),
              subtitle: tr('Save to phone'),
              color: ClayColors.blue,
              onTap: () => run(() => _copyToPhone([e])),
            ),
            ClaySheetAction(
              icon: Icons.drive_file_rename_outline_rounded,
              label: tr('Rename'),
              color: ClayColors.amber,
              onTap: () => run(() => _rename(e)),
            ),
            if (!e.isDir)
              ClaySheetAction(
                icon: Icons.share_rounded,
                label: tr('Share'),
                color: ClayColors.teal,
                onTap: () => run(() => _share(e)),
              ),
            ClaySheetAction(
              icon: Icons.check_circle_outline_rounded,
              label: tr('Select'),
              color: ClayColors.teal,
              onTap: () => run(() => setState(() => _selected.add(e.ref))),
            ),
            ClaySheetAction(
              icon: Icons.info_outline_rounded,
              label: tr('Details'),
              color: ClayColors.slate,
              onTap: () => run(() => _details(e)),
            ),
            ClaySheetAction(
              icon: Icons.delete_rounded,
              label: tr('Delete from drive'),
              color: ClayColors.danger,
              onTap: () => run(() => _delete([e])),
            ),
          ],
        );
      },
    );
  }

  void _quickMenu(UsbEntry e) {
    showRadialMenu(
      context,
      title: e.name,
      center: FileThumb(item: _asItem(e), size: 46, preview: false),
      actions: [
        RadialAction(
          icon: Icons.check_circle_rounded,
          label: tr('Select'),
          color: ClayColors.teal,
          onTap: () => setState(() => _selected.add(e.ref)),
        ),
        RadialAction(icon: Icons.copy_rounded, label: tr('Copy'), onTap: () => _setClip([e], move: false)),
        RadialAction(
          icon: Icons.content_cut_rounded,
          label: tr('Move'),
          color: ClayColors.primaryLight,
          onTap: () => _setClip([e], move: true),
        ),
        RadialAction(
          icon: Icons.download_rounded,
          label: tr('To phone'),
          color: ClayColors.blue,
          onTap: () => _copyToPhone([e]),
        ),
        RadialAction(
          icon: Icons.drive_file_rename_outline_rounded,
          label: tr('Rename'),
          color: ClayColors.amber,
          onTap: () => _rename(e),
        ),
        RadialAction(
          icon: Icons.delete_rounded,
          label: tr('Delete'),
          color: ClayColors.danger,
          onTap: () => _delete([e]),
        ),
        RadialAction(
          icon: Icons.more_horiz_rounded,
          label: tr('More'),
          color: ClayColors.slate,
          onTap: () => _itemMenu(e),
        ),
      ],
    );
  }

  void _addMenu() {
    final clip = AppScope.read(context).clipboard;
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
            _SheetTitle(tr('Add to ${_stack.last.$1}')),
            if (_clip != null)
              ClaySheetAction(
                icon: Icons.content_paste_go_rounded,
                label: 'Paste ${_clip!.names.length} item${_clip!.names.length == 1 ? '' : 's'} here',
                subtitle: '${_clip!.move ? 'Cut' : 'Copied'} from ${_clip!.srcName} on this drive',
                color: ClayColors.success,
                onTap: () => run(_pasteDrive),
              ),
            ClaySheetAction(
              icon: Icons.phone_android_rounded,
              label: tr('Copy files from phone'),
              subtitle: tr('Photos, videos, files'),
              color: ClayColors.primary,
              onTap: () => run(_pickFromPhone),
            ),
            if (clip != null)
              ClaySheetAction(
                icon: Icons.content_paste_rounded,
                label:
                    '${clip.move ? 'Move' : 'Paste'} ${clip.paths.length} item${clip.paths.length == 1 ? '' : 's'} here',
                subtitle: tr('From phone clipboard'),
                color: ClayColors.success,
                onTap: () => run(_pasteClipboard),
              ),
            ClaySheetAction(
              icon: Icons.create_new_folder_rounded,
              label: tr('New folder'),
              color: ClayColors.amber,
              onTap: () => run(_newFolder),
            ),
            ClaySheetAction(
              icon: Icons.note_add_rounded,
              label: tr('New file'),
              subtitle: tr('Empty text file'),
              color: ClayColors.teal,
              onTap: () => run(_newFile),
            ),
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final selecting = _selected.isNotEmpty;
    final selectedItems = _entries.where((e) => _selected.contains(e.ref)).toList();
    final incoming = _incoming;
    final title = selecting
        ? '${_selected.length} selected'
        : incoming != null
        ? 'Choose a folder'
        : (_stack.isEmpty ? 'USB drive' : _stack.first.$1);
    final d = _drive;
    final subtitle = incoming != null
        ? 'Open the folder for ${incoming.length} item${incoming.length == 1 ? '' : 's'}, then tap Copy here'
        : d == null
        ? 'NTFS drive'
        : [
            'NTFS',
            if (d.free != null) '${formatBytes(d.free!)} free of ${formatBytes(d.total)}' else formatBytes(d.total),
          ].join(' · ');

    return PopScope(
      canPop: _stack.length <= 1 && !selecting && !_searchOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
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
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
                          ),
                          if (!selecting)
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: ClayColors.textMuted, fontSize: 12.5),
                            ),
                        ],
                      ),
                    ),
                    if (selecting)
                      ClayIconButton(
                        icon: Icons.select_all_rounded,
                        tooltip: tr('Select all'),
                        onTap: () => setState(() {
                          if (_selected.length == _entries.length) {
                            _selected.clear();
                          } else {
                            _selected.addAll(_entries.map((e) => e.ref));
                          }
                        }),
                      )
                    else if (d != null && incoming != null)
                      ClayIconButton(
                        icon: Icons.create_new_folder_rounded,
                        tooltip: tr('New folder'),
                        onTap: _newFolder,
                      )
                    else ...[
                      ClayIconButton(
                        icon: _searchOpen ? Icons.search_off_rounded : Icons.search_rounded,
                        tooltip: _searchOpen ? tr('Close search') : tr('Search this folder'),
                        onTap: _searchOpen ? _closeSearch : () => setState(() => _searchOpen = true),
                      ),
                      const SizedBox(width: 8),
                      ClayIconButton(
                        icon: Icons.create_new_folder_rounded,
                        tooltip: tr('New folder'),
                        onTap: d == null ? null : _newFolder,
                      ),
                    ],
                  ],
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
                child: !_searchOpen
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                        child: ClayContainer(
                          radius: 18,
                          depth: 0.5,
                          emboss: true,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: TextField(
                            controller: _searchCtl,
                            autofocus: true,
                            onChanged: (v) => setState(() => _filter = v.trim()),
                            decoration: InputDecoration(
                              border: InputBorder.none,
                              filled: false,
                              icon: const Icon(Icons.search_rounded, color: ClayColors.textMuted),
                              hintText: 'Search in ${_stack.isEmpty ? 'drive' : _stack.last.$1}',
                            ),
                          ),
                        ),
                      ),
              ),
              if (_stack.length > 1) _breadcrumbs(),
              Expanded(child: _body()),
            ],
          ),
        ),
        floatingActionButton: (!selecting && incoming == null && _clip == null && d != null && _error == null)
            ? ClayPrimaryButton(label: tr('Add'), icon: Icons.add_rounded, onTap: _addMenu)
            : null,
        bottomNavigationBar: selecting
            ? _selectionBar(selectedItems)
            : incoming != null && d != null
            ? _incomingBar(incoming)
            : _clip != null && d != null
            ? _pasteBar(_clip!)
            : null,
      ),
    );
  }

  Widget _breadcrumbs() {
    return SizedBox(
      height: 38,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          for (var i = 0; i < _stack.length; i++) ...[
            if (i > 0) const Icon(Icons.chevron_right_rounded, size: 18, color: ClayColors.textMuted),
            TextButton.icon(
              onPressed: i == _stack.length - 1 ? null : () => _goTo(i),
              icon: i == 0 ? const Icon(Icons.usb_rounded, size: 17) : const SizedBox.shrink(),
              label: Text(
                _stack[i].$1,
                style: TextStyle(
                  fontWeight: i == _stack.length - 1 ? FontWeight.w700 : FontWeight.w500,
                  color: i == _stack.length - 1 ? ClayColors.textPrimary : ClayColors.primary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _selectionBar(List<UsbEntry> items) {
    final bytes = items.fold<int>(0, (a, e) => a + e.size);
    return SafeArea(
      child: ClayContainer(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        radius: 24,
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                items.where((e) => !e.isDir).isEmpty ? '${items.length}' : formatBytes(bytes),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            ClayIconButton(
              icon: Icons.delete_rounded,
              iconColor: ClayColors.danger,
              tooltip: tr('Delete from drive'),
              onTap: () => _delete(items),
            ),
            const SizedBox(width: 6),
            ClayIconButton(
              icon: Icons.copy_rounded,
              tooltip: tr('Copy (paste on this drive)'),
              onTap: () => _setClip(items, move: false),
            ),
            const SizedBox(width: 6),
            ClayIconButton(
              icon: Icons.content_cut_rounded,
              tooltip: tr('Move (paste on this drive)'),
              onTap: () => _setClip(items, move: true),
            ),
            if (items.length == 1) ...[
              const SizedBox(width: 6),
              ClayIconButton(
                icon: Icons.drive_file_rename_outline_rounded,
                tooltip: tr('Rename'),
                onTap: () => _rename(items.first),
              ),
            ],
            const SizedBox(width: 8),
            ClayIconButton(
              icon: Icons.download_rounded,
              tooltip: tr('Copy to phone'),
              iconColor: ClayColors.blue,
              onTap: () => _copyToPhone(items),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pasteBar(_DriveClip clip) {
    final n = clip.names.length;
    return SafeArea(
      child: ClayContainer(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        radius: 24,
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Icon(clip.move ? Icons.content_cut_rounded : Icons.copy_rounded, color: ClayColors.primary, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    n == 1 ? clip.names.first : '$n items',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '${clip.move ? 'Move' : 'Copy'} into ${_stack.last.$1}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: ClayColors.textMuted, fontSize: 12.5),
                  ),
                ],
              ),
            ),
            TextButton(onPressed: () => setState(() => _clip = null), child: Text(tr('Cancel'))),
            ClayPrimaryButton(label: tr('Paste here'), icon: Icons.content_paste_rounded, onTap: _pasteDrive),
          ],
        ),
      ),
    );
  }

  Widget _incomingBar(List<String> incoming) {
    final names = incoming.map(p.basename).toList();
    return SafeArea(
      child: ClayContainer(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        radius: 24,
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    names.length == 1 ? names.first : '${names.length} items',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    tr('into ${_stack.last.$1}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: ClayColors.textMuted, fontSize: 12.5),
                  ),
                ],
              ),
            ),
            TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Cancel'))),
            ClayPrimaryButton(
              label: widget.moveIncoming ? tr('Move here') : tr('Copy here'),
              icon: Icons.upload_rounded,
              onTap: _copyIncomingHere,
            ),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading && _entries.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_drive != null)
              const SizedBox(height: 380, width: 400, child: SkeletonList(rows: 6))
            else
              const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              _drive == null ? tr('Connecting to the drive…') : tr('Reading folder…'),
              style: const TextStyle(color: ClayColors.textSecondary),
            ),
            if (_drive == null) ...[
              const SizedBox(height: 6),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 40),
                child: Text(
                  tr('Allow USB access if asked'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: ClayColors.textMuted, fontSize: 12.5),
                ),
              ),
            ],
          ],
        ),
      );
    }
    if (_error != null) {
      return EmptyState(
        icon: Icons.usb_off_rounded,
        title: tr('Can\'t read the drive'),
        message: _error!,
        action: ClayPrimaryButton(
          label: tr('Try again'),
          icon: Icons.refresh_rounded,
          onTap: _drive == null ? _open : _reload,
        ),
      );
    }
    final visible = _visible;
    if (_entries.isNotEmpty && visible.isEmpty) {
      return EmptyState(icon: Icons.search_off_rounded, title: tr('Nothing named "$_filter" here'));
    }
    if (_entries.isEmpty) {
      return EmptyState(
        icon: Icons.folder_open_rounded,
        title: tr('This folder is empty'),
        message: _incoming != null ? 'Tap Copy here' : null,
      );
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 96),
        itemCount: visible.length,
        itemBuilder: (_, i) {
          final e = visible[i];
          final selected = _selected.contains(e.ref);
          final picking = _incoming != null;
          return Opacity(
            // While choosing a destination, files are just context.
            opacity: picking && !e.isDir ? 0.45 : 1,
            child: FileListTile(
              item: _asItem(e),
              preview: false,
              subtitle: e.isDir ? formatRelative(e.modified) : null,
              selected: selected,
              selectionMode: _selected.isNotEmpty,
              onSelect: () => setState(() => selected ? _selected.remove(e.ref) : _selected.add(e.ref)),
              onTap: () {
                if (_selected.isNotEmpty && !e.isDir) {
                  setState(() => selected ? _selected.remove(e.ref) : _selected.add(e.ref));
                } else if (e.isDir) {
                  _enter(e);
                } else if (!picking) {
                  _openFile(e);
                }
              },
              onLongPress: picking
                  ? null
                  : () => _selected.isEmpty
                        ? _quickMenu(e)
                        : setState(() => selected ? _selected.remove(e.ref) : _selected.add(e.ref)),
              onMore: picking ? null : () => _itemMenu(e),
            ),
          );
        },
      ),
    );
  }
}

class _SheetTitle extends StatelessWidget {
  const _SheetTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
      ),
    );
  }
}

class _DriveClip {
  _DriveClip({
    required this.refs,
    required this.names,
    required this.srcDir,
    required this.srcName,
    required this.move,
  });

  final List<int> refs;
  final List<String> names;
  final int srcDir;
  final String srcName;
  final bool move;
}

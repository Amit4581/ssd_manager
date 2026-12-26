import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../models/file_item.dart';
import '../screens/archive_screen.dart';
import '../screens/image_viewer_screen.dart';
import '../screens/text_editor_screen.dart';
import '../screens/usb_drive_screen.dart';
import '../services/file_service.dart';
import '../services/trash_service.dart';
import '../state/app_state.dart';
import '../theme/clay_theme.dart';
import '../utils/format.dart';
import 'clay.dart';
import 'dialogs.dart';
import 'file_tile.dart';
import 'radial_menu.dart';
import '../l10n/strings.dart';

/// All user-facing file operations (open, copy, rename, delete …) in one
/// place so every screen behaves the same way.
class FileActions {
  FileActions._();

  // ---------------------------------------------------------------- open

  static Future<void> open(BuildContext context, FileItem item, {List<FileItem> siblings = const []}) async {
    final state = AppScope.read(context);
    if (item.isDir) {
      state.openInBrowser(item.path);
      Navigator.of(context).popUntil((r) => r.isFirst);
      return;
    }
    state.addRecent(item.path);
    if (item.kind == FileKind.image && item.ext != 'svg') {
      final images = siblings.where((f) => f.kind == FileKind.image && f.ext != 'svg').toList();
      final list = images.isEmpty ? [item] : images;
      final index = list.indexWhere((f) => f.path == item.path).clamp(0, list.length - 1);
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ImageViewerScreen(images: list, initialIndex: index),
        ),
      );
      return;
    }
    if (isTextLike(item) && item.size < 5 * 1024 * 1024) {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => TextEditorScreen(path: item.path)));
      return;
    }
    if (isExtractable(item)) {
      await showArchiveSheet(context, item);
      return;
    }
    if (item.kind == FileKind.apk) {
      await _showApkSheet(context, item);
      return;
    }
    await openExternal(context, item.path);
  }

  /// SSD Manager doesn't install apps itself (that needs a restricted
  /// permission), so offer to hand the APK to another app.
  static Future<void> _showApkSheet(BuildContext context, FileItem item) {
    return showClaySheet<void>(
      context,
      builder: (ctx) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SheetHeader(item: item),
            Padding(
              padding: EdgeInsets.fromLTRB(6, 0, 6, 12),
              child: Text(
                tr('To install, open it with your phone\'s installer.'),
                style: TextStyle(color: ClayColors.textSecondary, height: 1.4),
              ),
            ),
            ClaySheetAction(
              icon: Icons.open_in_new_rounded,
              label: tr('Open with another app'),
              color: ClayColors.blue,
              onTap: () {
                Navigator.pop(ctx);
                openExternal(context, item.path);
              },
            ),
            ClaySheetAction(
              icon: Icons.share_rounded,
              label: tr('Share'),
              color: ClayColors.pink,
              onTap: () {
                Navigator.pop(ctx);
                share(context, [item.path]);
              },
            ),
          ],
        );
      },
    );
  }

  static Future<void> openExternal(BuildContext context, String path) async {
    final messenger = ScaffoldMessenger.of(context);
    String r;
    try {
      r = await const MethodChannel('ssd_manager/storage').invokeMethod<String>('openFile', {
            'path': path,
            'mime': lookupMimeType(path) ?? '*/*',
          }) ??
          'error';
    } on PlatformException {
      r = 'error';
    }
    if (r != 'done') {
      messenger.showSnackBar(
        SnackBar(content: Text(tr(r == 'noApp' ? 'No app found to open this file' : 'Could not open file'))),
      );
    }
  }

  static Future<void> showArchiveSheet(BuildContext context, FileItem item) {
    return showClaySheet<void>(
      context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _SheetHeader(item: item),
          if (isZip(item))
            ClaySheetAction(
              icon: Icons.visibility_rounded,
              label: tr('View contents'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => ArchiveScreen(path: item.path)));
              },
            ),
          ClaySheetAction(
            icon: Icons.unarchive_rounded,
            label: tr('Extract here'),
            color: ClayColors.amber,
            onTap: () {
              Navigator.pop(ctx);
              extract(context, item, intoFolder: false);
            },
          ),
          ClaySheetAction(
            icon: Icons.drive_folder_upload_rounded,
            label: tr('Extract to "${p.basenameWithoutExtension(item.name)}"'),
            color: ClayColors.orange,
            onTap: () {
              Navigator.pop(ctx);
              extract(context, item, intoFolder: true);
            },
          ),
          ClaySheetAction(
            icon: Icons.open_in_new_rounded,
            label: tr('Open with another app'),
            color: ClayColors.blue,
            onTap: () {
              Navigator.pop(ctx);
              openExternal(context, item.path);
            },
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- item menu

  /// Long-press menu: round buttons fanned out in a half circle around the
  /// finger. "More" opens the full sheet.
  static Future<void> showQuickMenu(BuildContext context, FileItem item, {VoidCallback? onSelect}) {
    final state = AppScope.read(context);
    return showRadialMenu(
      context,
      title: item.name,
      center: FileThumb(item: item, size: 46, preview: !item.isDir),
      actions: [
        if (onSelect != null)
          RadialAction(icon: Icons.check_circle_rounded, label: tr('Select'), color: ClayColors.teal, onTap: onSelect),
        RadialAction(icon: Icons.copy_rounded, label: tr('Copy'), onTap: () => copy(context, [item.path])),
        RadialAction(
          icon: Icons.content_cut_rounded,
          label: tr('Move'),
          color: ClayColors.primaryLight,
          onTap: () => cut(context, [item.path]),
        ),
        if (state.hasDirectUsbDrive)
          RadialAction(
            icon: Icons.usb_rounded,
            label: tr('To SSD'),
            color: ClayColors.success,
            onTap: () => sendToUsbDrive(context, [item.path]),
          )
        else
          RadialAction(
            icon: Icons.share_rounded,
            label: tr('Share'),
            color: ClayColors.pink,
            onTap: () => share(context, [item.path]),
          ),
        RadialAction(
          icon: Icons.drive_file_rename_outline_rounded,
          label: tr('Rename'),
          color: ClayColors.amber,
          onTap: () => rename(context, item),
        ),
        RadialAction(
          icon: Icons.delete_rounded,
          label: tr('Delete'),
          color: ClayColors.danger,
          onTap: () => delete(context, [item.path]),
        ),
        RadialAction(
          icon: Icons.more_horiz_rounded,
          label: tr('More'),
          color: ClayColors.slate,
          onTap: () => showItemMenu(context, item),
        ),
      ],
    );
  }

  static Future<void> showItemMenu(BuildContext context, FileItem item) {
    final state = AppScope.read(context);
    return showClaySheet<void>(
      context,
      builder: (ctx) {
        void run(void Function() f) {
          Navigator.pop(ctx);
          f();
        }

        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _SheetHeader(item: item),
              if (!item.isDir)
                ClaySheetAction(
                  icon: Icons.open_in_new_rounded,
                  label: tr('Open with'),
                  color: ClayColors.blue,
                  onTap: () => run(() => openExternal(context, item.path)),
                ),
              ClaySheetAction(
                icon: Icons.copy_rounded,
                label: tr('Copy'),
                onTap: () => run(() => copy(context, [item.path])),
              ),
              ClaySheetAction(
                icon: Icons.content_cut_rounded,
                label: tr('Move'),
                color: ClayColors.primaryLight,
                onTap: () => run(() => cut(context, [item.path])),
              ),
              if (state.hasDirectUsbDrive)
                ClaySheetAction(
                  icon: Icons.usb_rounded,
                  label: tr('Copy to ${state.directUsbName}'),
                  subtitle: tr('Choose a folder on the drive'),
                  color: ClayColors.teal,
                  onTap: () => run(() => sendToUsbDrive(context, [item.path])),
                ),
              if (state.volumes.length > 1)
                ClaySheetAction(
                  icon: Icons.send_to_mobile_rounded,
                  label: tr('Send to another storage'),
                  subtitle: tr('Phone ⇄ USB drive / SD card'),
                  color: ClayColors.success,
                  onTap: () => run(() => sendTo(context, [item.path])),
                ),
              ClaySheetAction(
                icon: Icons.drive_file_rename_outline_rounded,
                label: tr('Rename'),
                color: ClayColors.teal,
                onTap: () => run(() => rename(context, item)),
              ),
              if (!item.isDir)
                ClaySheetAction(
                  icon: Icons.share_rounded,
                  label: tr('Share'),
                  color: ClayColors.pink,
                  onTap: () => run(() => share(context, [item.path])),
                ),
              ClaySheetAction(
                icon: Icons.folder_zip_rounded,
                label: tr('Compress to ZIP'),
                color: ClayColors.amber,
                onTap: () => run(() => compress(context, [item.path], item.parent)),
              ),
              if (isExtractable(item))
                ClaySheetAction(
                  icon: Icons.unarchive_rounded,
                  label: tr('Extract'),
                  color: ClayColors.orange,
                  onTap: () => run(() => showArchiveSheet(context, item)),
                ),
              if (item.isDir)
                ClaySheetAction(
                  icon: state.isFavorite(item.path) ? Icons.star_rounded : Icons.star_outline_rounded,
                  label: state.isFavorite(item.path) ? 'Remove from favourites' : 'Add to favourites',
                  color: ClayColors.warning,
                  onTap: () => run(() => state.toggleFavorite(item.path)),
                ),
              ClaySheetAction(
                icon: Icons.info_rounded,
                label: tr('Details'),
                color: ClayColors.slate,
                onTap: () => run(() => details(context, item)),
              ),
              ClaySheetAction(
                icon: Icons.delete_rounded,
                label: tr('Delete'),
                color: ClayColors.danger,
                onTap: () => run(() => delete(context, [item.path])),
              ),
            ],
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------- clipboard

  static void copy(BuildContext context, List<String> paths) {
    AppScope.read(context).setClipboard(paths, move: false);
    showToast(context, '${paths.length} item${paths.length == 1 ? '' : 's'} copied — open a folder and tap Paste');
  }

  static void cut(BuildContext context, List<String> paths) {
    AppScope.read(context).setClipboard(paths, move: true);
    showToast(
      context,
      '${paths.length} item${paths.length == 1 ? '' : 's'} ready to move — open a folder and tap Paste',
    );
  }

  static Future<void> paste(BuildContext context, String destDir) async {
    final state = AppScope.read(context);
    final clip = state.clipboard;
    if (clip == null) return;
    final existing = clip.paths.where((s) => File(s).existsSync() || Directory(s).existsSync()).toList();
    if (existing.isEmpty) {
      state.clearClipboard();
      showToast(context, tr('The copied items no longer exist'));
      return;
    }
    final count = await transferTo(context, existing, destDir, move: clip.move);
    if (clip.move && count != null) state.clearClipboard();
  }

  /// Copies or moves [sources] into [destDir] with conflict handling and a
  /// progress dialog. Returns the number of items transferred, or null.
  static Future<int?> transferTo(
    BuildContext context,
    List<String> existing,
    String destDir, {
    required bool move,
  }) async {
    final state = AppScope.read(context);
    var policy = ConflictPolicy.keepBoth;
    final conflicts = await FileService.conflicts(existing, destDir);
    if (conflicts.isNotEmpty) {
      if (!context.mounted) return null;
      final chosen = await showConflictDialog(context, conflicts);
      if (chosen == null) return null;
      policy = chosen;
    }
    if (!context.mounted) return null;
    final count = await runWithProgress<int>(
      context,
      title: move ? tr('Moving') : tr('Copying'),
      task: (prog) => FileService.transfer(existing, destDir, move: move, policy: policy, progress: prog),
    );
    state.fileSystemChanged(scanPaths: [destDir, ...existing]);
    if (count != null && context.mounted) {
      showToast(context, '${move ? 'Moved' : 'Copied'} $count item${count == 1 ? '' : 's'} to ${p.basename(destDir)}');
    }
    return count;
  }

  /// Opens the NTFS USB drive in "choose a folder" mode for [paths].
  static Future<void> sendToUsbDrive(BuildContext context, List<String> paths, {bool move = false}) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => UsbDriveScreen(incoming: paths, moveIncoming: move),
      ),
    );
  }

  /// Quick transfer between storages (e.g. phone ⇄ USB SSD): pick a drive
  /// and copy/move straight into its root folder.
  static Future<void> sendTo(BuildContext context, List<String> paths) {
    final state = AppScope.read(context);
    final targets = state.volumes.where((v) => !paths.every((x) => FileService.isInside(x, v.path))).toList();
    return showClaySheet<void>(
      context,
      builder: (ctx) {
        if (targets.isEmpty) {
          return Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              tr('No USB drive or SD card'),
              textAlign: TextAlign.center,
              style: TextStyle(color: ClayColors.textSecondary),
            ),
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(
                'Send ${paths.length} item${paths.length == 1 ? '' : 's'} to',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
            for (final v in targets)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: ClayContainer(
                  radius: 22,
                  depth: 0.6,
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      ClayIconBadge(
                        icon: v.usb
                            ? Icons.usb_rounded
                            : (v.removable ? Icons.sd_card_rounded : Icons.phone_android_rounded),
                        color: v.usb ? ClayColors.teal : ClayColors.primary,
                        size: 42,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(v.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                            Text(
                              v.total > 0 ? '${formatBytes(v.free)} free' : v.path,
                              style: const TextStyle(color: ClayColors.textSecondary, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          transferTo(context, paths, v.path, move: false);
                        },
                        child: Text(tr('Copy'), style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          transferTo(context, paths, v.path, move: true);
                        },
                        child: Text(tr('Move'), style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------- create / rename

  static Future<void> createFolder(BuildContext context, String parent) async {
    final name = await showNameDialog(
      context,
      title: tr('New folder'),
      confirmLabel: tr('Create'),
      icon: Icons.create_new_folder_rounded,
      selectBaseName: false,
    );
    if (name == null || !context.mounted) return;
    try {
      await FileService.createFolder(parent, name);
      if (context.mounted) AppScope.read(context).fileSystemChanged();
    } catch (e) {
      if (context.mounted) showToast(context, describeError(e));
    }
  }

  static Future<void> createFile(BuildContext context, String parent) async {
    final name = await showNameDialog(
      context,
      title: tr('New text file'),
      initial: 'New file.txt',
      confirmLabel: tr('Create'),
      icon: Icons.note_add_rounded,
    );
    if (name == null || !context.mounted) return;
    try {
      final path = await FileService.createFile(parent, name);
      if (!context.mounted) return;
      AppScope.read(context).fileSystemChanged(scanPaths: [path]);
      final item = await FileService.stat(path);
      if (item != null && isTextLike(item) && context.mounted) {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => TextEditorScreen(path: path)));
      }
    } catch (e) {
      if (context.mounted) showToast(context, describeError(e));
    }
  }

  static Future<void> rename(BuildContext context, FileItem item) async {
    final name = await showNameDialog(
      context,
      title: tr('Rename'),
      initial: item.name,
      confirmLabel: tr('Rename'),
      selectBaseName: !item.isDir,
    );
    if (name == null || name == item.name || !context.mounted) return;
    final state = AppScope.read(context);
    try {
      final newPath = await FileService.rename(item.path, name);
      if (state.isFavorite(item.path)) {
        state.toggleFavorite(item.path);
        state.toggleFavorite(newPath);
      }
      state.fileSystemChanged(scanPaths: [item.path, newPath]);
      if (context.mounted) {
        showUndoToast(context, tr('Renamed to ${p.basename(newPath)}'), () async {
          final back = await FileService.rename(newPath, item.name);
          if (state.isFavorite(newPath)) {
            state.toggleFavorite(newPath);
            state.toggleFavorite(back);
          }
          state.fileSystemChanged(scanPaths: [newPath, back]);
        });
      }
    } catch (e) {
      if (context.mounted) showToast(context, describeError(e));
    }
  }

  // ---------------------------------------------------------------- delete

  static Future<bool> delete(BuildContext context, List<String> paths) async {
    final state = AppScope.read(context);
    final toTrash = state.useTrash;
    final label = paths.length == 1 ? '"${p.basename(paths.first)}"' : '${paths.length} items';
    if (state.confirmDelete || !toTrash) {
      final ok = await showConfirmDialog(
        context,
        title: toTrash ? tr('Move to recycle bin?') : tr('Delete permanently?'),
        message: toTrash ? 'You can restore it from the recycle bin.' : 'This can\'t be undone.',
        confirmLabel: toTrash ? tr('Move') : tr('Delete'),
        icon: Icons.delete_rounded,
        color: ClayColors.danger,
      );
      if (!ok || !context.mounted) return false;
    }
    final binned = <TrashEntry>[];
    final done = await runWithProgress<bool>(
      context,
      title: toTrash ? tr('Moving to recycle bin') : tr('Deleting'),
      task: (prog) async {
        for (var i = 0; i < paths.length; i++) {
          prog.check();
          prog.label.value = p.basename(paths[i]);
          prog.fraction.value = i / paths.length;
          if (toTrash) {
            final e = await TrashService.moveToTrash(paths[i], state.volumeRoots);
            if (e != null) binned.add(e);
          } else {
            await FileService.deleteForever(paths[i]);
          }
        }
        return true;
      },
    );
    for (final path in paths) {
      if (state.isFavorite(path)) state.toggleFavorite(path);
    }
    state.fileSystemChanged(scanPaths: paths);
    if (done == true && context.mounted) {
      if (toTrash && binned.isNotEmpty) {
        showUndoToast(context, tr('Moved $label to the recycle bin'), () async {
          final restored = <String>[];
          for (final e in binned) {
            restored.add(await TrashService.restore(e));
          }
          state.fileSystemChanged(scanPaths: restored);
        });
      } else {
        showToast(context, toTrash ? 'Moved to recycle bin' : 'Deleted');
      }
    }
    return done == true;
  }

  // ---------------------------------------------------------------- share

  static Future<void> share(BuildContext context, List<String> paths) async {
    final files = paths.where((x) => FileSystemEntity.isFileSync(x)).toList();
    if (files.isEmpty) {
      showToast(context, tr('Folders can\'t be shared — compress them to ZIP first'));
      return;
    }
    if (files.length < paths.length) {
      showToast(context, tr('Folders were skipped'));
    }
    await SharePlus.instance.share(ShareParams(files: files.map((f) => XFile(f)).toList()));
  }

  // ---------------------------------------------------------------- archives

  static Future<void> compress(BuildContext context, List<String> paths, String destDir) async {
    final suggested = paths.length == 1 ? '${p.basenameWithoutExtension(paths.first)}.zip' : 'Archive.zip';
    final name = await showNameDialog(
      context,
      title: tr('Compress to ZIP'),
      initial: suggested,
      confirmLabel: tr('Compress'),
      icon: Icons.folder_zip_rounded,
    );
    if (name == null || !context.mounted) return;
    final zipName = name.toLowerCase().endsWith('.zip') ? name : '$name.zip';
    final target = FileService.uniquePath(destDir, zipName);
    final ok = await runWithProgress<bool>(
      context,
      title: tr('Compressing'),
      cancellable: false,
      task: (prog) async {
        prog.label.value = p.basename(target);
        await FileService.compress(paths, target);
        return true;
      },
    );
    if (!context.mounted) return;
    AppScope.read(context).fileSystemChanged(scanPaths: [target]);
    if (ok == true) showToast(context, tr('Created ${p.basename(target)}'));
  }

  static Future<void> extract(BuildContext context, FileItem item, {required bool intoFolder}) async {
    var base = item.name;
    for (final ext in ['.tar.gz', '.tar.bz2', '.tar.xz', '.tgz', '.zip', '.jar', '.tar', '.gz', '.bz2', '.xz']) {
      if (base.toLowerCase().endsWith(ext)) {
        base = base.substring(0, base.length - ext.length);
        break;
      }
    }
    final out = intoFolder ? FileService.uniquePath(item.parent, base) : item.parent;
    final ok = await runWithProgress<bool>(
      context,
      title: tr('Extracting'),
      cancellable: false,
      task: (prog) async {
        prog.label.value = item.name;
        await FileService.extract(item.path, out);
        return true;
      },
    );
    if (!context.mounted) return;
    AppScope.read(context).fileSystemChanged(scanPaths: [out]);
    if (ok == true) showToast(context, tr('Extracted to ${p.basename(out)}'));
  }

  // ---------------------------------------------------------------- details

  static Future<void> details(BuildContext context, FileItem item) {
    return showClaySheet<void>(context, builder: (ctx) => _DetailsSheet(item: item));
  }
}

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({required this.item});
  final FileItem item;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          FileThumb(item: item, size: 52),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
                const SizedBox(height: 2),
                Text(subtitleFor(item), style: const TextStyle(color: ClayColors.textSecondary, fontSize: 12.5)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailsSheet extends StatelessWidget {
  const _DetailsSheet({required this.item});
  final FileItem item;

  @override
  Widget build(BuildContext context) {
    Widget row(String k, String v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(
              k,
              style: const TextStyle(color: ClayColors.textSecondary, fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(
            child: SelectableText(v, style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SheetHeader(item: item),
          ClayContainer(
            emboss: true,
            depth: 0.6,
            radius: 20,
            color: ClayColors.background,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Column(
              children: [
                row('Type', item.isDir ? 'Folder' : (item.ext.isEmpty ? 'File' : '${item.ext.toUpperCase()} file')),
                row('Location', item.parent),
                row('Modified', formatDate(item.modified)),
                if (!item.isDir) row('Size', '${formatBytes(item.size)} (${item.size} bytes)'),
                if (item.isDir)
                  FutureBuilder<DirStats>(
                    future: FileService.dirStats(item.path),
                    builder: (_, snap) {
                      if (!snap.hasData) return row('Size', 'Calculating…');
                      final s = snap.data!;
                      return Column(
                        children: [
                          row('Size', formatBytes(s.bytes)),
                          row('Contains', '${s.files} files, ${s.folders} folders'),
                        ],
                      );
                    },
                  ),
                row('Hidden', item.isHidden ? 'Yes' : 'No'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

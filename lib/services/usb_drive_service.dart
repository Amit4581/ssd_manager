import 'package:flutter/services.dart';

import 'file_service.dart';

/// A USB drive opened through the app's own driver (for NTFS drives
/// Android itself can't mount).
class UsbDriveInfo {
  UsbDriveInfo(this.device, this.label, this.total, this.product, this.free);
  final String device;
  final String label;
  final int total;
  final String product;

  /// Free bytes, or null when the drive did not report it.
  final int? free;
}

class UsbEntry {
  UsbEntry({
    required this.ref,
    required this.name,
    required this.isDir,
    required this.size,
    required this.modified,
    required this.hidden,
  });

  /// MFT record number: the drive's own id for this file or folder.
  final int ref;
  final String name;
  final bool isDir;
  final int size;
  final DateTime modified;
  final bool hidden;
}

class UsbDriveService {
  UsbDriveService._();

  static const _ch = MethodChannel('ssd_manager/usb');
  static const rootRef = 5;
  static OpProgress? _progress;

  static void _ensureHandler() {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'progress') {
        final m = (call.arguments as Map).cast<String, Object?>();
        final p = _progress;
        if (p == null) return;
        final total = (m['total'] as num).toInt();
        final done = (m['done'] as num).toInt();
        p.fraction.value = total > 0 ? done / total : null;
        p.label.value = m['name'] as String? ?? '';
      }
    });
  }

  /// USB storage devices currently attached (whether or not Android mounted them).
  static Future<List<Map<String, Object?>>> devices() async {
    try {
      final r = await _ch.invokeListMethod<Map>('devices') ?? [];
      return [for (final m in r) m.cast<String, Object?>()];
    } on MissingPluginException {
      return [];
    }
  }

  /// Opens the first (or given) USB drive. Android shows a permission
  /// prompt the first time.
  static Future<UsbDriveInfo> open({String? device}) async {
    _ensureHandler();
    final m = (await _ch.invokeMapMethod<String, Object?>('open', {'device': device}))!;
    return UsbDriveInfo(
      m['device'] as String,
      m['label'] as String? ?? 'USB drive',
      (m['total'] as num?)?.toInt() ?? 0,
      m['product'] as String? ?? '',
      (m['free'] as num?)?.toInt(),
    );
  }

  static Future<List<UsbEntry>> list(int ref) async {
    final r = await _ch.invokeListMethod<Map>('list', {'ref': ref}) ?? [];
    return [
      for (final raw in r)
        () {
          final m = raw.cast<String, Object?>();
          return UsbEntry(
            ref: (m['ref'] as num).toInt(),
            name: m['name'] as String,
            isDir: m['dir'] as bool,
            size: (m['size'] as num).toInt(),
            modified: DateTime.fromMillisecondsSinceEpoch((m['mtime'] as num).toInt()),
            hidden: m['hidden'] as bool,
          );
        }(),
    ];
  }

  /// Copies items off the drive into [destDir]. Returns the paths created.
  static Future<List<String>> copy(List<int> refs, String destDir, OpProgress progress) async {
    _ensureHandler();
    _progress = progress;
    var stop = false;
    // Forward the dialog's Cancel button to the native copy loop.
    Future<void> watch() async {
      while (!stop) {
        if (progress.cancelled) {
          await _ch.invokeMethod('cancel');
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }

    watch();
    try {
      final r = await _ch.invokeListMethod<String>('copy', {'refs': refs, 'dest': destDir});
      return r ?? [];
    } on PlatformException catch (e) {
      if (e.code == 'CANCELLED') throw OperationCancelled();
      rethrow;
    } finally {
      stop = true;
      _progress = null;
    }
  }

  /// Copies phone files/folders into folder [dirRef] on the drive.
  /// Returns the names created there (renamed like "a (1).jpg" on clashes).
  static Future<List<String>> copyIn(List<String> paths, int dirRef, OpProgress progress) =>
      _withProgress(progress, () => _ch.invokeListMethod<String>('copyIn', {'paths': paths, 'dirRef': dirRef}));

  /// Copies items of folder [srcDir] into folder [dstDir] on the same drive.
  static Future<List<String>> copyWithin(List<int> refs, int srcDir, int dstDir, OpProgress progress) => _withProgress(
    progress,
    () => _ch.invokeListMethod<String>('copyWithin', {'refs': refs, 'srcDir': srcDir, 'dstDir': dstDir}),
  );

  /// Moves items of folder [srcDir] into folder [dstDir]. Only names change, so it is instant.
  static Future<List<String>> moveWithin(List<int> refs, int srcDir, int dstDir) async =>
      await _ch.invokeListMethod<String>('moveWithin', {'refs': refs, 'srcDir': srcDir, 'dstDir': dstDir}) ?? [];

  static Future<void> rename(int dirRef, String name, String newName) =>
      _ch.invokeMethod('rename', {'dirRef': dirRef, 'name': name, 'newName': newName});

  /// Creates an empty file.
  static Future<void> newFile(int dirRef, String name) => _ch.invokeMethod('newFile', {'dirRef': dirRef, 'name': name});

  static Future<void> mkdir(int dirRef, String name) => _ch.invokeMethod('mkdir', {'dirRef': dirRef, 'name': name});

  /// Deletes items (folders with everything inside) from folder [dirRef].
  static Future<void> delete(int dirRef, List<int> refs) =>
      _ch.invokeMethod('delete', {'dirRef': dirRef, 'refs': refs});

  static Future<List<String>> _withProgress(OpProgress progress, Future<List<String>?> Function() run) async {
    _ensureHandler();
    _progress = progress;
    var stop = false;
    Future<void> watch() async {
      while (!stop) {
        if (progress.cancelled) {
          await _ch.invokeMethod('cancel');
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }

    watch();
    try {
      return await run() ?? [];
    } on PlatformException catch (e) {
      if (e.code == 'CANCELLED') throw OperationCancelled();
      rethrow;
    } finally {
      stop = true;
      _progress = null;
    }
  }

  static Future<void> close() async {
    try {
      await _ch.invokeMethod('close');
    } catch (_) {}
  }

  static String describe(Object e) {
    if (e is PlatformException) return e.message ?? e.code;
    return e.toString();
  }
}

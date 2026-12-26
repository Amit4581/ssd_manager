import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'file_service.dart';

class TrashEntry {
  TrashEntry({
    required this.trashPath,
    required this.originalPath,
    required this.deletedAt,
    required this.isDir,
    required this.size,
  });

  final String trashPath;
  final String originalPath;
  final DateTime deletedAt;
  final bool isDir;
  final int size;

  String get name => p.basename(originalPath);
}

/// Recycle bin: deleted items are moved into `<volume>/.SSDTrash` (same
/// volume, so it is a fast rename) and tracked in an index file.
class TrashService {
  TrashService._();

  static const dirName = '.SSDTrash';
  static const _indexName = '.index.json';

  static String _rootFor(String path, List<String> volumeRoots) {
    String? best;
    for (final r in volumeRoots) {
      if (FileService.isInside(path, r) && (best == null || r.length > best.length)) {
        best = r;
      }
    }
    return best ?? p.dirname(path);
  }

  static Future<Map<String, dynamic>> _readIndex(Directory trash) async {
    final f = File(p.join(trash.path, _indexName));
    if (!await f.exists()) return {};
    try {
      return Map<String, dynamic>.from(jsonDecode(await f.readAsString()) as Map);
    } catch (_) {
      return {};
    }
  }

  static Future<void> _writeIndex(Directory trash, Map<String, dynamic> index) async {
    await File(p.join(trash.path, _indexName)).writeAsString(jsonEncode(index));
  }

  /// Returns the bin entry (for undo), or null if [path] was already in the bin and got deleted.
  static Future<TrashEntry?> moveToTrash(String path, List<String> volumeRoots) async {
    final trash = Directory(p.join(_rootFor(path, volumeRoots), dirName));
    if (FileService.isInside(path, trash.path)) {
      await FileService.deleteForever(path);
      return null;
    }
    await trash.create(recursive: true);
    final nomedia = File(p.join(trash.path, '.nomedia'));
    if (!await nomedia.exists()) await nomedia.create();

    final isDir = await FileSystemEntity.isDirectory(path);
    final size = isDir ? (await FileService.dirStats(path)).bytes : await File(path).length();
    final stored = '${DateTime.now().millisecondsSinceEpoch}_${p.basename(path)}';
    final target = p.join(trash.path, stored);
    try {
      if (isDir) {
        await Directory(path).rename(target);
      } else {
        await File(path).rename(target);
      }
    } on FileSystemException {
      // Rename failed (e.g. restricted path): copy then delete.
      await FileService.transfer([path], trash.path, move: true);
      final moved = p.join(trash.path, p.basename(path));
      if (isDir) {
        await Directory(moved).rename(target);
      } else {
        await File(moved).rename(target);
      }
    }
    final index = await _readIndex(trash);
    index[stored] = {
      'original': path,
      'deletedAt': DateTime.now().millisecondsSinceEpoch,
      'isDir': isDir,
      'size': size,
    };
    await _writeIndex(trash, index);
    return TrashEntry(trashPath: target, originalPath: path, deletedAt: DateTime.now(), isDir: isDir, size: size);
  }

  static Future<List<TrashEntry>> list(List<String> volumeRoots) async {
    final out = <TrashEntry>[];
    for (final root in volumeRoots) {
      final trash = Directory(p.join(root, dirName));
      if (!await trash.exists()) continue;
      final index = await _readIndex(trash);
      var changed = false;
      for (final key in index.keys.toList()) {
        final meta = index[key] as Map;
        final tp = p.join(trash.path, key);
        if (await FileSystemEntity.type(tp) == FileSystemEntityType.notFound) {
          index.remove(key);
          changed = true;
          continue;
        }
        out.add(
          TrashEntry(
            trashPath: tp,
            originalPath: meta['original'] as String,
            deletedAt: DateTime.fromMillisecondsSinceEpoch(meta['deletedAt'] as int),
            isDir: meta['isDir'] as bool? ?? false,
            size: (meta['size'] as num?)?.toInt() ?? 0,
          ),
        );
      }
      if (changed) await _writeIndex(trash, index);
    }
    out.sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
    return out;
  }

  static Future<void> _forget(TrashEntry e) async {
    final trash = Directory(p.dirname(e.trashPath));
    final index = await _readIndex(trash);
    index.remove(p.basename(e.trashPath));
    await _writeIndex(trash, index);
  }

  /// Restores to the original location (renamed if something now exists
  /// there). Returns the restored path.
  static Future<String> restore(TrashEntry e) async {
    final parent = p.dirname(e.originalPath);
    await Directory(parent).create(recursive: true);
    final target = FileService.uniquePath(parent, p.basename(e.originalPath));
    if (e.isDir) {
      await Directory(e.trashPath).rename(target);
    } else {
      await File(e.trashPath).rename(target);
    }
    await _forget(e);
    return target;
  }

  static Future<void> deleteForever(TrashEntry e) async {
    await FileService.deleteForever(e.trashPath);
    await _forget(e);
  }

  static Future<void> empty(List<String> volumeRoots) async {
    for (final e in await list(volumeRoots)) {
      await deleteForever(e);
    }
  }
}

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../models/file_item.dart';

class OperationCancelled implements Exception {
  @override
  String toString() => 'Operation cancelled';
}

/// Progress reporting / cancellation handle for long operations.
class OpProgress {
  final ValueNotifier<double?> fraction = ValueNotifier<double?>(null);
  final ValueNotifier<String> label = ValueNotifier<String>('');
  bool cancelled = false;

  void check() {
    if (cancelled) throw OperationCancelled();
  }

  void dispose() {
    fraction.dispose();
    label.dispose();
  }
}

enum ConflictPolicy { replace, keepBoth, skip }

typedef DirStats = ({int files, int folders, int bytes});

/// All file-system work. Heavy, synchronous walks run in background isolates.
class FileService {
  FileService._();

  // ---------------------------------------------------------------- listing

  static Future<List<FileItem>> list(String dir, {bool showHidden = false}) async {
    final raw = await Isolate.run(() => _listSync(dir, showHidden));
    return raw.map(FileItem.fromRaw).toList();
  }

  static List<RawEntry> _listSync(String dir, bool showHidden) {
    final out = <RawEntry>[];
    final entries = Directory(dir).listSync(followLinks: false);
    for (final e in entries) {
      final name = p.basename(e.path);
      if (!showHidden && name.startsWith('.')) continue;
      try {
        final st = e.statSync();
        final isDir = st.type == FileSystemEntityType.directory;
        int? children;
        if (isDir) {
          try {
            final kids = Directory(e.path).listSync(followLinks: false);
            children = showHidden ? kids.length : kids.where((k) => !p.basename(k.path).startsWith('.')).length;
          } catch (_) {
            children = null;
          }
        }
        out.add((
          path: e.path,
          isDir: isDir,
          size: isDir ? 0 : st.size,
          modifiedMs: st.modified.millisecondsSinceEpoch,
          children: children,
        ));
      } catch (_) {
        // Unreadable entry: skip.
      }
    }
    return out;
  }

  static Future<FileItem?> stat(String path) async {
    final type = await FileSystemEntity.type(path);
    if (type == FileSystemEntityType.notFound) return null;
    final st = await FileStat.stat(path);
    return FileItem(path: path, isDir: type == FileSystemEntityType.directory, size: st.size, modified: st.modified);
  }

  // ---------------------------------------------------------------- create / rename

  static String validateName(String name) {
    final n = name.trim();
    if (n.isEmpty) return 'Name cannot be empty';
    if (n == '.' || n == '..') return 'Invalid name';
    if (RegExp(r'[\\/:*?"<>|]').hasMatch(n)) return r'Name cannot contain \ / : * ? " < > |';
    return '';
  }

  static Future<String> createFolder(String parent, String name) async {
    final target = p.join(parent, name.trim());
    if (await FileSystemEntity.type(target) != FileSystemEntityType.notFound) {
      throw FileSystemException('An item with this name already exists', target);
    }
    await Directory(target).create();
    return target;
  }

  static Future<String> createFile(String parent, String name) async {
    final target = p.join(parent, name.trim());
    if (await FileSystemEntity.type(target) != FileSystemEntityType.notFound) {
      throw FileSystemException('An item with this name already exists', target);
    }
    await File(target).create();
    return target;
  }

  static Future<String> rename(String path, String newName) async {
    final target = p.join(p.dirname(path), newName.trim());
    if (target == path) return path;
    final caseOnly = target.toLowerCase() == path.toLowerCase();
    if (!caseOnly && await FileSystemEntity.type(target) != FileSystemEntityType.notFound) {
      throw FileSystemException('An item with this name already exists', target);
    }
    final type = await FileSystemEntity.type(path);
    if (type == FileSystemEntityType.directory) {
      await Directory(path).rename(target);
    } else {
      await File(path).rename(target);
    }
    return target;
  }

  /// "name (1).ext", "name (2).ext", ... until free.
  static String uniquePath(String dir, String name) {
    var candidate = p.join(dir, name);
    if (FileSystemEntity.typeSync(candidate) == FileSystemEntityType.notFound) {
      return candidate;
    }
    final isDir = FileSystemEntity.isDirectorySync(candidate);
    final base = isDir ? name : p.basenameWithoutExtension(name);
    final ext = isDir ? '' : p.extension(name);
    for (var i = 1; ; i++) {
      candidate = p.join(dir, '$base ($i)$ext');
      if (FileSystemEntity.typeSync(candidate) == FileSystemEntityType.notFound) {
        return candidate;
      }
    }
  }

  // ---------------------------------------------------------------- copy / move

  static bool isInside(String child, String parent) => p.equals(child, parent) || p.isWithin(parent, child);

  static Future<List<String>> conflicts(List<String> sources, String destDir) async {
    final out = <String>[];
    for (final s in sources) {
      final t = p.join(destDir, p.basename(s));
      if (!p.equals(t, s) && await FileSystemEntity.type(t) != FileSystemEntityType.notFound) {
        out.add(p.basename(s));
      }
    }
    return out;
  }

  /// Copies or moves [sources] into [destDir]. Returns the number of
  /// top-level items transferred.
  static Future<int> transfer(
    List<String> sources,
    String destDir, {
    required bool move,
    ConflictPolicy policy = ConflictPolicy.keepBoth,
    OpProgress? progress,
  }) async {
    for (final s in sources) {
      if (FileSystemEntity.isDirectorySync(s) && isInside(destDir, s)) {
        throw FileSystemException('Cannot paste a folder into itself', s);
      }
    }
    progress?.label.value = 'Preparing…';
    final total = await Isolate.run(() => _totalBytes(sources));
    var done = 0;
    var count = 0;

    void onBytes(int n) {
      done += n;
      if (total > 0) progress?.fraction.value = (done / total).clamp(0.0, 1.0);
    }

    for (final src in sources) {
      progress?.check();
      final name = p.basename(src);
      var target = p.join(destDir, name);

      if (p.equals(target, src)) {
        if (move) continue; // moving into same folder: nothing to do
        target = uniquePath(destDir, name); // duplicate in place
      } else if (await FileSystemEntity.type(target) != FileSystemEntityType.notFound) {
        switch (policy) {
          case ConflictPolicy.skip:
            continue;
          case ConflictPolicy.keepBoth:
            target = uniquePath(destDir, name);
          case ConflictPolicy.replace:
            await deleteForever(target);
        }
      }

      progress?.label.value = name;
      final isDir = FileSystemEntity.isDirectorySync(src);
      if (move) {
        try {
          if (isDir) {
            await Directory(src).rename(target);
          } else {
            await File(src).rename(target);
          }
          onBytes(await Isolate.run(() => _totalBytes([target])));
          count++;
          continue;
        } on FileSystemException {
          // Cross-volume: fall through to copy + delete.
        }
      }
      if (isDir) {
        await _copyDir(src, target, onBytes, progress);
      } else {
        await _copyFile(src, target, onBytes, progress);
      }
      if (move) await deleteForever(src);
      count++;
    }
    progress?.fraction.value = 1;
    return count;
  }

  static int _totalBytes(List<String> paths) {
    var total = 0;
    for (final path in paths) {
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type == FileSystemEntityType.file) {
        total += File(path).lengthSync();
      } else if (type == FileSystemEntityType.directory) {
        try {
          for (final e in Directory(path).listSync(recursive: true, followLinks: false)) {
            if (e is File) {
              try {
                total += e.lengthSync();
              } catch (_) {}
            }
          }
        } catch (_) {}
      }
    }
    return total;
  }

  static Future<void> _copyDir(String src, String dst, void Function(int) onBytes, OpProgress? progress) async {
    await Directory(dst).create(recursive: true);
    await for (final e in Directory(src).list(followLinks: false)) {
      progress?.check();
      final t = p.join(dst, p.basename(e.path));
      if (e is Directory) {
        await _copyDir(e.path, t, onBytes, progress);
      } else if (e is File) {
        await _copyFile(e.path, t, onBytes, progress);
      } else if (e is Link) {
        try {
          await Link(t).create(await e.target());
        } catch (_) {}
      }
    }
  }

  static Future<void> _copyFile(String src, String dst, void Function(int) onBytes, OpProgress? progress) async {
    final input = File(src);
    final sink = File(dst).openWrite();
    try {
      await for (final chunk in input.openRead()) {
        if (progress?.cancelled ?? false) throw OperationCancelled();
        sink.add(chunk);
        onBytes(chunk.length);
      }
      await sink.flush();
    } catch (_) {
      await sink.close();
      try {
        await File(dst).delete();
      } catch (_) {}
      rethrow;
    }
    await sink.close();
    try {
      await File(dst).setLastModified(await input.lastModified());
    } catch (_) {}
  }

  // ---------------------------------------------------------------- delete

  static Future<void> deleteForever(String path) async {
    final type = await FileSystemEntity.type(path, followLinks: false);
    switch (type) {
      case FileSystemEntityType.directory:
        await Directory(path).delete(recursive: true);
      case FileSystemEntityType.notFound:
        return;
      default:
        await File(path).delete();
    }
  }

  // ---------------------------------------------------------------- archives

  static Future<void> compress(List<String> sources, String zipPath) {
    return Isolate.run(() async {
      final enc = ZipFileEncoder();
      enc.create(zipPath);
      try {
        for (final s in sources) {
          if (FileSystemEntity.isDirectorySync(s)) {
            await enc.addDirectory(Directory(s), includeDirName: true);
          } else {
            await enc.addFile(File(s));
          }
        }
      } finally {
        await enc.close();
      }
    });
  }

  static Future<void> extract(String archivePath, String outDir) {
    return Isolate.run(() async {
      await Directory(outDir).create(recursive: true);
      await extractFileToDisk(archivePath, outDir);
    });
  }

  /// Lists entry names inside a zip without extracting.
  static Future<List<({String name, int size, bool isDir})>> zipEntries(String zipPath) {
    return Isolate.run(() {
      final input = InputFileStream(zipPath);
      try {
        final archive = ZipDecoder().decodeStream(input);
        return [for (final f in archive.files) (name: f.name, size: f.size, isDir: !f.isFile)];
      } finally {
        input.closeSync();
      }
    });
  }

  // ---------------------------------------------------------------- stats / search / scan

  static Future<DirStats> dirStats(String path) => Isolate.run(() {
    var files = 0, folders = 0, bytes = 0;
    try {
      for (final e in Directory(path).listSync(recursive: true, followLinks: false)) {
        if (e is File) {
          files++;
          try {
            bytes += e.lengthSync();
          } catch (_) {}
        } else if (e is Directory) {
          folders++;
        }
      }
    } catch (_) {}
    return (files: files, folders: folders, bytes: bytes);
  });

  static Future<List<FileItem>> search(
    List<String> roots,
    String query, {
    bool showHidden = false,
    FileKind? kind,
    int limit = 3000,
  }) async {
    final q = query.trim().toLowerCase();
    final raw = await Isolate.run(() {
      final out = <RawEntry>[];
      void walk(String dir) {
        if (out.length >= limit) return;
        List<FileSystemEntity> kids;
        try {
          kids = Directory(dir).listSync(followLinks: false);
        } catch (_) {
          return;
        }
        for (final e in kids) {
          if (out.length >= limit) return;
          final name = p.basename(e.path);
          if (!showHidden && name.startsWith('.')) continue;
          final isDir = e is Directory;
          final matchesName = q.isEmpty || name.toLowerCase().contains(q);
          final matchesKind =
              kind == null ||
              (!isDir && kindForExtension(p.extension(name).replaceFirst('.', '').toLowerCase()) == kind);
          if (matchesName && matchesKind) {
            try {
              final st = e.statSync();
              out.add((
                path: e.path,
                isDir: isDir,
                size: isDir ? 0 : st.size,
                modifiedMs: st.modified.millisecondsSinceEpoch,
                children: null,
              ));
            } catch (_) {}
          }
          if (isDir && !_skipDir(e.path)) walk(e.path);
        }
      }

      for (final r in roots) {
        walk(r);
      }
      return out;
    });
    return raw.map(FileItem.fromRaw).toList();
  }

  static bool _skipDir(String path) {
    final norm = path.replaceAll('\\', '/');
    return norm.endsWith('/Android/data') || norm.endsWith('/Android/obb');
  }

  /// Walks [roots] once and buckets every file by [FileKind].
  static Future<Map<FileKind, List<FileItem>>> scanCategories(List<String> roots) async {
    final raw = await Isolate.run(() {
      final out = <FileKind, List<RawEntry>>{};
      void walk(String dir) {
        List<FileSystemEntity> kids;
        try {
          kids = Directory(dir).listSync(followLinks: false);
        } catch (_) {
          return;
        }
        for (final e in kids) {
          final name = p.basename(e.path);
          if (name.startsWith('.')) continue;
          if (e is Directory) {
            if (!_skipDir(e.path)) walk(e.path);
          } else if (e is File) {
            final k = kindForExtension(p.extension(name).replaceFirst('.', '').toLowerCase());
            try {
              final st = e.statSync();
              (out[k] ??= []).add((
                path: e.path,
                isDir: false,
                size: st.size,
                modifiedMs: st.modified.millisecondsSinceEpoch,
                children: null,
              ));
            } catch (_) {}
          }
        }
      }

      for (final r in roots) {
        walk(r);
      }
      return out;
    });
    return raw.map((k, v) => MapEntry(k, v.map(FileItem.fromRaw).toList()));
  }
}

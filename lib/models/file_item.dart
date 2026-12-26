import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../theme/clay_theme.dart';
import '../l10n/strings.dart';

enum FileKind { folder, image, video, audio, document, archive, apk, code, text, other }

/// Raw entry as transferred from background isolates.
typedef RawEntry = ({String path, bool isDir, int size, int modifiedMs, int? children});

class FileItem {
  FileItem({required this.path, required this.isDir, required this.size, required this.modified, this.childCount})
    : name = p.basename(path),
      ext = isDir ? '' : p.extension(path).replaceFirst('.', '').toLowerCase();

  factory FileItem.fromRaw(RawEntry r) => FileItem(
    path: r.path,
    isDir: r.isDir,
    size: r.size,
    modified: DateTime.fromMillisecondsSinceEpoch(r.modifiedMs),
    childCount: r.children,
  );

  final String path;
  final String name;
  final String ext;
  final bool isDir;
  final int size;
  final DateTime modified;
  final int? childCount;

  bool get isHidden => name.startsWith('.');
  FileKind get kind => isDir ? FileKind.folder : kindForExtension(ext);
  String get parent => p.dirname(path);

  @override
  bool operator ==(Object other) => other is FileItem && other.path == path;

  @override
  int get hashCode => path.hashCode;
}

const _image = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic', 'heif', 'svg', 'ico', 'tiff'};
const _video = {'mp4', 'mkv', 'avi', 'mov', 'webm', '3gp', 'flv', 'wmv', 'm4v', 'ts'};
const _audio = {'mp3', 'wav', 'aac', 'flac', 'ogg', 'm4a', 'opus', 'wma', 'amr', 'mid'};
const _document = {'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'odt', 'ods', 'odp', 'rtf', 'epub', 'csv'};
const _archive = {'zip', 'rar', '7z', 'tar', 'gz', 'tgz', 'bz2', 'xz', 'jar'};
const _code = {
  'dart',
  'java',
  'kt',
  'kts',
  'py',
  'js',
  'ts',
  'jsx',
  'tsx',
  'c',
  'cpp',
  'h',
  'hpp',
  'cs',
  'go',
  'rs',
  'swift',
  'php',
  'rb',
  'sh',
  'bat',
  'ps1',
  'html',
  'htm',
  'css',
  'scss',
  'json',
  'xml',
  'yaml',
  'yml',
  'gradle',
  'sql',
  'toml',
};
const _text = {'txt', 'md', 'log', 'ini', 'conf', 'cfg', 'properties', 'srt', 'nfo', 'env'};

FileKind kindForExtension(String ext) {
  if (_image.contains(ext)) return FileKind.image;
  if (_video.contains(ext)) return FileKind.video;
  if (_audio.contains(ext)) return FileKind.audio;
  if (ext == 'apk' || ext == 'apks' || ext == 'xapk') return FileKind.apk;
  if (_archive.contains(ext)) return FileKind.archive;
  if (_code.contains(ext)) return FileKind.code;
  if (_text.contains(ext)) return FileKind.text;
  if (_document.contains(ext)) return FileKind.document;
  return FileKind.other;
}

/// Files the built-in editor can open.
bool isTextLike(FileItem f) => f.kind == FileKind.text || f.kind == FileKind.code || f.ext == 'csv';

bool isZip(FileItem f) => f.ext == 'zip' || f.ext == 'jar';

/// Archives the built-in extractor understands.
bool isExtractable(FileItem f) => const {'zip', 'jar', 'tar', 'gz', 'tgz', 'bz2', 'xz'}.contains(f.ext);

class KindVisual {
  const KindVisual(this.icon, this.color, this._label);
  final IconData icon;
  final Color color;
  final String _label;
  String get label => tr(_label);
}

KindVisual visualFor(FileKind kind) {
  switch (kind) {
    case FileKind.folder:
      return const KindVisual(Icons.folder_rounded, ClayColors.primary, 'Folders');
    case FileKind.image:
      return const KindVisual(Icons.image_rounded, ClayColors.pink, 'Images');
    case FileKind.video:
      return const KindVisual(Icons.movie_rounded, ClayColors.orange, 'Videos');
    case FileKind.audio:
      return const KindVisual(Icons.music_note_rounded, ClayColors.teal, 'Audio');
    case FileKind.document:
      return const KindVisual(Icons.description_rounded, ClayColors.blue, 'Documents');
    case FileKind.archive:
      return const KindVisual(Icons.folder_zip_rounded, ClayColors.amber, 'Archives');
    case FileKind.apk:
      return const KindVisual(Icons.android_rounded, ClayColors.green, 'APKs');
    case FileKind.code:
      return const KindVisual(Icons.code_rounded, ClayColors.primaryLight, 'Code');
    case FileKind.text:
      return const KindVisual(Icons.article_rounded, ClayColors.slate, 'Text');
    case FileKind.other:
      return const KindVisual(Icons.insert_drive_file_rounded, ClayColors.textMuted, 'Other');
  }
}

enum SortBy { name, size, date, type }

void sortItems(List<FileItem> items, SortBy by, {bool ascending = true, bool foldersFirst = true}) {
  int cmp(FileItem a, FileItem b) {
    if (foldersFirst && a.isDir != b.isDir) return a.isDir ? -1 : 1;
    int r;
    switch (by) {
      case SortBy.name:
        r = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      case SortBy.size:
        r = (a.isDir && b.isDir) ? (a.childCount ?? 0).compareTo(b.childCount ?? 0) : a.size.compareTo(b.size);
      case SortBy.date:
        r = a.modified.compareTo(b.modified);
      case SortBy.type:
        r = a.ext.compareTo(b.ext);
        if (r == 0) r = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    }
    return ascending ? r : -r;
  }

  items.sort(cmp);
}

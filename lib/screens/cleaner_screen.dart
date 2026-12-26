import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../models/file_item.dart';
import '../state/app_state.dart';
import '../theme/clay_theme.dart';
import '../utils/format.dart';
import '../widgets/clay.dart';
import '../widgets/file_actions.dart';
import '../widgets/file_tile.dart';
import '../l10n/strings.dart';

/// "Clean up storage": biggest files and exact duplicates, so the user can
/// decide what to remove.
class CleanerScreen extends StatefulWidget {
  const CleanerScreen({super.key});

  @override
  State<CleanerScreen> createState() => _CleanerScreenState();
}

typedef _Scan = ({List<RawEntry> large, List<List<RawEntry>> dupes});

class _CleanerScreenState extends State<CleanerScreen> {
  int _tab = 0; // 0 = large files, 1 = duplicates
  _Scan? _scan;
  String? _error;
  final Set<String> _picked = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    setState(() {
      _scan = null;
      _error = null;
      _picked.clear();
    });
    final roots = AppScope.read(context).volumeRoots;
    try {
      final r = await _scanInBackground(List<String>.of(roots));
      if (!mounted) return;
      setState(() {
        _scan = r;
        // Pre-tick every copy except the first in each duplicate group.
        for (final g in r.dupes) {
          for (final e in g.skip(1)) {
            _picked.add(e.path);
          }
        }
        if (_tab == 0) _picked.clear();
      });
    } catch (e) {
      debugPrint('Cleaner scan failed: $e');
      if (mounted) setState(() => _error = 'Couldn\'t scan storage');
    }
  }

  void _switchTab(int t) {
    setState(() {
      _tab = t;
      _picked.clear();
      final s = _scan;
      if (t == 1 && s != null) {
        for (final g in s.dupes) {
          for (final e in g.skip(1)) {
            _picked.add(e.path);
          }
        }
      }
    });
  }

  int _sizeOf(Iterable<String> paths) {
    final s = _scan;
    if (s == null) return 0;
    final all = {
      for (final e in [...s.large, ...s.dupes.expand((g) => g)]) e.path: e.size,
    };
    return paths.fold(0, (a, x) => a + (all[x] ?? 0));
  }

  Future<void> _deletePicked() async {
    final paths = _picked.toList();
    final ok = await FileActions.delete(context, paths);
    if (ok && mounted) _run();
  }

  @override
  Widget build(BuildContext context) {
    final s = _scan;
    final dupeWaste = s == null ? 0 : s.dupes.fold<int>(0, (a, g) => a + g.skip(1).fold<int>(0, (b, e) => b + e.size));
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  ClayIconButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: tr('Back'),
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('Clean up storage'), style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
                        Text(
                          tr('You choose what to remove'),
                          style: TextStyle(color: ClayColors.textMuted, fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                  ClayIconButton(icon: Icons.refresh_rounded, tooltip: tr('Scan again'), onTap: _run),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: _TabCard(
                      selected: _tab == 0,
                      icon: Icons.insert_drive_file_rounded,
                      color: ClayColors.orange,
                      title: tr('Large files'),
                      value: s == null ? '…' : formatBytes(s.large.fold<int>(0, (a, e) => a + e.size)),
                      onTap: () => _switchTab(0),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _TabCard(
                      selected: _tab == 1,
                      icon: Icons.copy_all_rounded,
                      color: ClayColors.teal,
                      title: tr('Duplicates'),
                      value: s == null ? '…' : '${formatBytes(dupeWaste)} extra',
                      onTap: () => _switchTab(1),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Expanded(child: _body()),
          ],
        ),
      ),
      bottomNavigationBar: _picked.isEmpty
          ? null
          : SafeArea(
              child: ClayContainer(
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                radius: 24,
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('${_picked.length} selected · ${formatBytes(_sizeOf(_picked))}'),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    ClayPrimaryButton(
                      label: tr('Delete'),
                      icon: Icons.delete_rounded,
                      color: ClayColors.danger,
                      onTap: _deletePicked,
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _body() {
    if (_error != null) return EmptyState(icon: Icons.error_outline_rounded, title: _error!);
    final s = _scan;
    if (s == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text(tr('Looking through your files…'), style: TextStyle(color: ClayColors.textSecondary)),
            SizedBox(height: 4),
            Text(tr('This can take a minute'), style: TextStyle(color: ClayColors.textMuted, fontSize: 12.5)),
          ],
        ),
      );
    }
    if (_tab == 0) {
      if (s.large.isEmpty) {
        return EmptyState(icon: Icons.celebration_rounded, title: tr('No files over 50 MB'));
      }
      return ListView.builder(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 120),
        itemCount: s.large.length,
        itemBuilder: (_, i) => _tile(FileItem.fromRaw(s.large[i]), showFolder: true),
      );
    }
    if (s.dupes.isEmpty) {
      return EmptyState(icon: Icons.celebration_rounded, title: tr('No duplicate files found'));
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 120),
      itemCount: s.dupes.length,
      itemBuilder: (_, i) {
        final g = s.dupes[i];
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: ClayContainer(
            radius: 22,
            depth: 0.5,
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    tr('${g.length} identical copies · ${formatBytes(g.first.size)} each'),
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: ClayColors.textSecondary,
                      fontSize: 12.5,
                    ),
                  ),
                ),
                for (final e in g) _tile(FileItem.fromRaw(e), showFolder: true),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _tile(FileItem f, {bool showFolder = false}) {
    final picked = _picked.contains(f.path);
    final root = AppScope.read(context).primaryRoot;
    final where = p.isWithin(root, f.parent) ? p.relative(f.parent, from: root) : f.parent;
    void toggle() => setState(() => picked ? _picked.remove(f.path) : _picked.add(f.path));
    return FileListTile(
      item: f,
      selected: picked,
      selectionMode: true,
      subtitle: tr('${formatBytes(f.size)} · ${showFolder ? where : formatDate(f.modified)}'),
      onTap: () => FileActions.open(context, f),
      onLongPress: toggle,
      onSelect: toggle,
    );
  }
}

class _TabCard extends StatelessWidget {
  const _TabCard({
    required this.selected,
    required this.icon,
    required this.color,
    required this.title,
    required this.value,
    required this.onTap,
  });

  final bool selected;
  final IconData icon;
  final Color color;
  final String title;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ClayButton(
      onTap: onTap,
      radius: 22,
      depth: selected ? 1 : 0.4,
      color: selected ? ClayColors.surface : ClayColors.background,
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          ClayIconBadge(icon: icon, color: color, size: 40),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: selected ? ClayColors.textPrimary : ClayColors.textSecondary,
                  ),
                ),
                Text(value, style: const TextStyle(color: ClayColors.textMuted, fontSize: 12)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- scanning (isolate)

_Scan _scanStorage(List<String> roots) {
  const largeMin = 50 * 1024 * 1024;
  const dupeMin = 512 * 1024;
  final files = <RawEntry>[];

  void walk(String dir, int depth) {
    if (depth > 40) return;
    List<FileSystemEntity> kids;
    try {
      kids = Directory(dir).listSync(followLinks: false);
    } catch (_) {
      return;
    }
    for (final e in kids) {
      final name = p.basename(e.path);
      if (e is Directory) {
        final norm = e.path.replaceAll('\\', '/');
        if (name.startsWith('.') || norm.endsWith('/Android/data') || norm.endsWith('/Android/obb')) continue;
        walk(e.path, depth + 1);
      } else if (e is File) {
        try {
          final st = e.statSync();
          if (st.size >= dupeMin) {
            files.add((
              path: e.path,
              isDir: false,
              size: st.size,
              modifiedMs: st.modified.millisecondsSinceEpoch,
              children: null,
            ));
          }
        } catch (_) {}
      }
    }
  }

  for (final r in roots) {
    walk(r, 0);
  }

  final large = files.where((f) => f.size >= largeMin).toList()..sort((a, b) => b.size.compareTo(a.size));

  // Duplicates: same size → same sampled bytes → identical full content.
  final bySize = <int, List<RawEntry>>{};
  for (final f in files) {
    bySize.putIfAbsent(f.size, () => []).add(f);
  }
  final dupes = <List<RawEntry>>[];
  for (final group in bySize.values.where((g) => g.length > 1)) {
    final bySample = <String, List<RawEntry>>{};
    for (final f in group) {
      final s = _sample(f.path, f.size);
      if (s != null) bySample.putIfAbsent(s, () => []).add(f);
    }
    for (final cand in bySample.values.where((g) => g.length > 1)) {
      // Confirm byte by byte against the first file.
      final first = cand.first;
      final same = <RawEntry>[first];
      for (final other in cand.skip(1)) {
        if (_identical(first.path, other.path)) same.add(other);
      }
      if (same.length > 1) {
        // Keep the oldest first: it's usually the original.
        same.sort((a, b) => a.modifiedMs.compareTo(b.modifiedMs));
        dupes.add(same);
      }
    }
  }
  dupes.sort((a, b) => (b.first.size * (b.length - 1)).compareTo(a.first.size * (a.length - 1)));
  return (large: large.take(300).toList(), dupes: dupes);
}

/// Cheap fingerprint: 4 KB from the start, middle and end.
String? _sample(String path, int size) {
  RandomAccessFile? raf;
  try {
    raf = File(path).openSync();
    final parts = <int>[];
    for (final at in [0, size ~/ 2, (size - 4096).clamp(0, size)]) {
      raf.setPositionSync(at);
      parts.addAll(raf.readSync(4096));
    }
    var h = 0xcbf29ce484222325;
    for (final b in parts) {
      h ^= b;
      h = h * 0x100000001b3; // wraps at 64 bits
    }
    return h.toRadixString(16);
  } catch (_) {
    return null;
  } finally {
    raf?.closeSync();
  }
}

bool _identical(String a, String b) {
  RandomAccessFile? fa, fb;
  try {
    fa = File(a).openSync();
    fb = File(b).openSync();
    final ba = Uint8List(1 << 20), bb = Uint8List(1 << 20);
    while (true) {
      final na = fa.readIntoSync(ba), nb = fb.readIntoSync(bb);
      if (na != nb) return false;
      if (na == 0) return true;
      for (var i = 0; i < na; i++) {
        if (ba[i] != bb[i]) return false;
      }
    }
  } catch (_) {
    return false;
  } finally {
    fa?.closeSync();
    fb?.closeSync();
  }
}

// Top-level so the closure sent to the isolate captures only [roots].
Future<_Scan> _scanInBackground(List<String> roots) => Isolate.run(() => _scanStorage(roots));

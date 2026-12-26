import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../models/file_item.dart';
import '../services/file_service.dart';
import '../services/storage_service.dart';
import '../state/app_state.dart';
import '../theme/clay_theme.dart';
import '../widgets/clay.dart';
import '../widgets/dialogs.dart';
import '../widgets/file_actions.dart';
import '../widgets/file_tile.dart';
import '../widgets/selection_bar.dart';
import 'home_screen.dart' show volumeIcon;
import 'search_screen.dart';
import '../l10n/strings.dart';

/// Folder browser tab.
class BrowserScreen extends StatefulWidget {
  const BrowserScreen({super.key});

  @override
  State<BrowserScreen> createState() => BrowserScreenState();
}

class BrowserScreenState extends State<BrowserScreen> {
  String? _path;
  int _lastRequested = 0;
  int _lastFsVersion = -1;
  bool _lastShowHidden = false;

  List<FileItem> _items = [];
  bool _loading = false;
  String? _error;
  final Set<String> _selected = {};
  final _scroll = ScrollController();
  final Map<String, double> _offsets = {};
  String _filter = '';
  bool _filtering = false;

  AppState get _state => AppScope.read(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    // Defer: setState is not allowed while dependencies are being resolved.
    if (state.browserPath != null && state.browserRequest != _lastRequested) {
      _lastRequested = state.browserRequest;
      final target = state.browserPath!;
      Future.microtask(() => mounted ? _navigate(target) : null);
    } else if (_path == null && state.volumes.isNotEmpty) {
      final target = state.primaryRoot;
      Future.microtask(() => mounted && _path == null ? _navigate(target) : null);
    } else if (_path != null &&
        state.volumes.isNotEmpty &&
        !state.volumes.any((v) => FileService.isInside(_path!, v.path))) {
      // The drive we were browsing was unplugged.
      final target = state.primaryRoot;
      Future.microtask(() {
        if (!mounted) return;
        _navigate(target);
        showToast(context, tr('The drive was disconnected'));
      });
    } else if (state.fsVersion != _lastFsVersion || state.showHidden != _lastShowHidden) {
      _lastFsVersion = state.fsVersion;
      _lastShowHidden = state.showHidden;
      if (_path != null) Future.microtask(() => mounted ? _load() : null);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- navigation

  StorageVolume? get _volume {
    final path = _path;
    if (path == null) return null;
    StorageVolume? best;
    for (final v in _state.volumes) {
      if (FileService.isInside(path, v.path) && (best == null || v.path.length > best.path.length)) {
        best = v;
      }
    }
    return best;
  }

  bool get _atRoot {
    final v = _volume;
    if (_path == null) return true;
    if (v != null) return p.equals(_path!, v.path);
    return p.dirname(_path!) == _path;
  }

  void _navigate(String path) {
    _state.currentFolder = path;
    if (_path != null && _scroll.hasClients) _offsets[_path!] = _scroll.offset;
    setState(() {
      _path = path;
      _selected.clear();
      _filter = '';
      _filtering = false;
    });
    _load(restoreOffset: true);
  }

  /// Handles the system back button. Returns true if it was consumed.
  bool handleBack() {
    if (_selected.isNotEmpty) {
      setState(_selected.clear);
      return true;
    }
    if (_filtering) {
      setState(() {
        _filtering = false;
        _filter = '';
      });
      return true;
    }
    if (!_atRoot && _path != null) {
      _navigate(p.dirname(_path!));
      return true;
    }
    return false;
  }

  Future<void> _load({bool restoreOffset = false}) async {
    final path = _path;
    if (path == null) return;
    final state = _state;
    _lastFsVersion = state.fsVersion;
    _lastShowHidden = state.showHidden;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await FileService.list(path, showHidden: state.showHidden);
      if (!mounted || path != _path) return;
      setState(() {
        _items = items;
        _loading = false;
        _selected.removeWhere((s) => !items.any((i) => i.path == s));
      });
      if (restoreOffset) {
        final off = _offsets[path] ?? 0;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) {
            _scroll.jumpTo(off.clamp(0, _scroll.position.maxScrollExtent));
          }
        });
      }
    } catch (e) {
      if (!mounted || path != _path) return;
      setState(() {
        _items = [];
        _loading = false;
        _error = describeError(e);
      });
    }
  }

  List<FileItem> get _visible {
    final state = _state;
    final list = _filter.isEmpty
        ? List.of(_items)
        : _items.where((i) => i.name.toLowerCase().contains(_filter.toLowerCase())).toList();
    sortItems(list, state.sortBy, ascending: state.sortAscending, foldersFirst: state.foldersFirst);
    return list;
  }

  // ---------------------------------------------------------------- interactions

  void _onTap(FileItem item, List<FileItem> visible) {
    if (_selected.isNotEmpty) {
      _toggle(item);
      return;
    }
    if (item.isDir) {
      _navigate(item.path);
    } else {
      FileActions.open(context, item, siblings: visible);
    }
  }

  void _toggle(FileItem item) {
    setState(() {
      if (!_selected.remove(item.path)) _selected.add(item.path);
    });
  }

  Future<void> _showSortSheet() {
    final state = _state;
    return showClaySheet<void>(
      context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheet) {
            Widget option(SortBy by, String label, IconData icon) {
              final active = state.sortBy == by;
              return ClaySheetAction(
                icon: icon,
                label: label,
                subtitle: active ? (state.sortAscending ? 'Ascending' : 'Descending') : null,
                color: active ? ClayColors.primary : ClayColors.textMuted,
                onTap: () {
                  state.setSort(by, active ? !state.sortAscending : true);
                  setSheet(() {});
                },
              );
            }

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(tr('Sort by'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                ),
                option(SortBy.name, 'Name', Icons.sort_by_alpha_rounded),
                option(SortBy.date, 'Date modified', Icons.schedule_rounded),
                option(SortBy.size, 'Size', Icons.data_usage_rounded),
                option(SortBy.type, 'Type', Icons.category_rounded),
                SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  title: Text(tr('Folders first'), style: TextStyle(fontWeight: FontWeight.w700)),
                  value: state.foldersFirst,
                  onChanged: (v) {
                    state.setFoldersFirst(v);
                    setSheet(() {});
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _showNewSheet() {
    final path = _path!;
    return showClaySheet<void>(
      context,
      builder: (ctx) {
        void run(VoidCallback f) {
          Navigator.pop(ctx);
          f();
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClaySheetAction(
              icon: Icons.create_new_folder_rounded,
              label: tr('Folder'),
              subtitle: tr('Empty folder'),
              onTap: () => run(() => FileActions.createFolder(context, path)),
            ),
            ClaySheetAction(
              icon: Icons.note_add_rounded,
              label: tr('Text file'),
              subtitle: tr('Text file'),
              color: ClayColors.teal,
              onTap: () => run(() => FileActions.createFile(context, path)),
            ),
          ],
        );
      },
    );
  }

  /// The "⋮" menu: view, sort, filter and folder options.
  Future<void> _showOptionsSheet() {
    final state = _state;
    final path = _path!;
    return showClaySheet<void>(
      context,
      builder: (ctx) {
        void run(VoidCallback f) {
          Navigator.pop(ctx);
          f();
        }

        const sortNames = {SortBy.name: 'name', SortBy.date: 'date', SortBy.size: 'size', SortBy.type: 'type'};
        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClaySheetAction(
                icon: state.gridView ? Icons.view_list_rounded : Icons.grid_view_rounded,
                label: state.gridView ? tr('Show as list') : tr('Show as grid'),
                color: ClayColors.blue,
                onTap: () => run(() => state.setGridView(!state.gridView)),
              ),
              ClaySheetAction(
                icon: Icons.sort_rounded,
                label: tr('Sort'),
                subtitle: tr('By ${sortNames[state.sortBy]}, ${state.sortAscending ? "ascending" : "descending"}'),
                color: ClayColors.primary,
                onTap: () => run(_showSortSheet),
              ),
              ClaySheetAction(
                icon: Icons.filter_list_rounded,
                label: tr('Filter this folder'),
                subtitle: tr('Filter by name'),
                color: ClayColors.teal,
                onTap: () => run(() => setState(() => _filtering = true)),
              ),
              ClaySheetAction(
                icon: Icons.select_all_rounded,
                label: tr('Select all'),
                color: ClayColors.primaryLight,
                onTap: () => run(() => setState(() => _selected.addAll(_visible.map((e) => e.path)))),
              ),
              ClaySheetAction(
                icon: state.showHidden ? Icons.visibility_off_rounded : Icons.visibility_rounded,
                label: state.showHidden ? tr('Hide hidden files') : tr('Show hidden files'),
                color: ClayColors.slate,
                onTap: () => run(() => state.setShowHidden(!state.showHidden)),
              ),
              ClaySheetAction(
                icon: state.isFavorite(path) ? Icons.star_rounded : Icons.star_outline_rounded,
                label: state.isFavorite(path) ? tr('Remove folder from favourites') : tr('Add folder to favourites'),
                color: ClayColors.warning,
                onTap: () => run(() => state.toggleFavorite(path)),
              ),
              if (state.volumes.length > 1)
                ClaySheetAction(
                  icon: Icons.sd_storage_rounded,
                  label: tr('Switch storage'),
                  color: ClayColors.blue,
                  onTap: () => run(_showVolumes),
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showVolumes() {
    final state = _state;
    return showClaySheet<void>(
      context,
      builder: (ctx) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final v in state.volumes)
              ClaySheetAction(
                icon: volumeIcon(v),
                label: v.name,
                subtitle: v.path,
                onTap: () {
                  Navigator.pop(ctx);
                  _navigate(v.path);
                },
              ),
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final path = _path;
    if (path == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final visible = _visible;
    final selectedItems = visible.where((i) => _selected.contains(i.path)).toList();
    final selecting = _selected.isNotEmpty;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildHeader(state, selecting, visible),
            _PathBar(
              path: path,
              volume: _volume,
              onTap: _navigate,
              onRootTap: state.volumes.length > 1 ? _showVolumes : null,
            ),
            if (_filtering)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                child: ClayContainer(
                  emboss: true,
                  depth: 0.6,
                  radius: 18,
                  color: ClayColors.background,
                  child: TextField(
                    autofocus: true,
                    onChanged: (v) => setState(() => _filter = v),
                    decoration: InputDecoration(
                      hintText: tr('Filter this folder'),
                      prefixIcon: const Icon(Icons.filter_list_rounded),
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => setState(() {
                          _filtering = false;
                          _filter = '';
                        }),
                      ),
                    ),
                  ),
                ),
              ),
            Expanded(child: _buildBody(state, visible)),
          ],
        ),
      ),
      floatingActionButton: selecting || state.clipboard != null
          ? null
          : Padding(
              padding: const EdgeInsets.only(bottom: 90),
              child: ClayPrimaryButton(label: tr('New'), icon: Icons.add_rounded, onTap: _showNewSheet),
            ),
      bottomNavigationBar: selecting
          ? Padding(
              padding: const EdgeInsets.only(bottom: 86),
              child: SelectionActionBar(
                selected: selectedItems,
                compressTarget: path,
                onDone: () => setState(_selected.clear),
              ),
            )
          : state.clipboard != null
          ? Padding(
              padding: const EdgeInsets.only(bottom: 86),
              child: _PasteBar(
                clipboard: state.clipboard!,
                onPaste: () => FileActions.paste(context, path),
                onCancel: state.clearClipboard,
              ),
            )
          : null,
    );
  }

  Widget _buildHeader(AppState state, bool selecting, List<FileItem> visible) {
    if (selecting) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
        child: Row(
          children: [
            ClayIconButton(icon: Icons.close_rounded, onTap: () => setState(_selected.clear)),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                tr('${_selected.length} selected'),
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
            ),
            ClayIconButton(
              icon: Icons.select_all_rounded,
              tooltip: tr('Select all'),
              onTap: () => setState(() {
                if (_selected.length == visible.length) {
                  _selected.clear();
                } else {
                  _selected.addAll(visible.map((e) => e.path));
                }
              }),
            ),
            if (_selected.length == 1) ...[
              const SizedBox(width: 10),
              ClayIconButton(
                icon: Icons.more_horiz_rounded,
                tooltip: tr('More'),
                onTap: () {
                  final item = visible.firstWhere((i) => _selected.contains(i.path));
                  setState(_selected.clear);
                  FileActions.showItemMenu(context, item);
                },
              ),
            ],
          ],
        ),
      );
    }
    final title = _atRoot ? (_volume?.name ?? p.basename(_path!)) : p.basename(_path!);
    final folders = _items.where((i) => i.isDir).length;
    final files = _items.length - folders;
    final summary = _loading && _items.isEmpty
        ? 'Loading…'
        : [
            if (folders > 0) '$folders folder${folders == 1 ? "" : "s"}',
            if (files > 0) '$files file${files == 1 ? "" : "s"}',
          ].join(' · ');
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 10, 14, 6),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF8160F2), Color(0xFF5D3BD7), Color(0xFF4A2DBE)],
        ),
        boxShadow: [
          BoxShadow(color: ClayColors.primary.withValues(alpha: 0.3), blurRadius: 18, offset: const Offset(0, 8)),
        ],
      ),
      child: Row(
        children: [
          if (!_atRoot) ...[
            _GlassButton(icon: Icons.arrow_back_rounded, tooltip: tr('Up one folder'), onTap: handleBack),
            const SizedBox(width: 12),
          ] else ...[
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(Icons.folder_copy_rounded, color: Colors.white, size: 22),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
                if (summary.isNotEmpty)
                  Text(tr(summary), style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 12.5)),
              ],
            ),
          ),
          _GlassButton(
            icon: Icons.search_rounded,
            tooltip: tr('Search'),
            onTap: () =>
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => SearchScreen(initialRoot: _path))),
          ),
          const SizedBox(width: 8),
          _GlassButton(icon: Icons.more_vert_rounded, tooltip: tr('View and folder options'), onTap: _showOptionsSheet),
        ],
      ),
    );
  }

  Widget _buildBody(AppState state, List<FileItem> visible) {
    if (_loading && _items.isEmpty) {
      return const SkeletonList();
    }
    if (_error != null) {
      return EmptyState(icon: Icons.lock_rounded, title: tr('Can\'t open this folder'), message: _error);
    }
    if (visible.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          children: [
            SizedBox(
              height: 420,
              child: EmptyState(
                icon: _filter.isEmpty ? Icons.folder_open_rounded : Icons.search_off_rounded,
                title: _filter.isEmpty ? tr('This folder is empty') : tr('No matches'),
                message: _filter.isEmpty ? 'Tap + to create a folder or file' : null,
              ),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      color: ClayColors.primary,
      child: FileCollection(
        controller: _scroll,
        items: visible,
        grid: state.gridView,
        selected: _selected,
        onTap: (i) => _onTap(i, visible),
        onLongPress: (i) =>
            _selected.isEmpty ? FileActions.showQuickMenu(context, i, onSelect: () => _toggle(i)) : _toggle(i),
        onMore: (i) => FileActions.showItemMenu(context, i),
        onSwipeDelete: (i) => FileActions.delete(context, [i.path]),
        onSwipeSelect: _toggle,
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 200),
      ),
    );
  }
}

class _PathBar extends StatefulWidget {
  const _PathBar({required this.path, required this.volume, required this.onTap, this.onRootTap});

  final String path;
  final StorageVolume? volume;
  final void Function(String) onTap;
  final VoidCallback? onRootTap;

  @override
  State<_PathBar> createState() => _PathBarState();
}

class _PathBarState extends State<_PathBar> {
  final _controller = ScrollController();

  @override
  void didUpdateWidget(covariant _PathBar old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_controller.hasClients) {
          _controller.animateTo(
            _controller.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final crumbs = <(String label, String path)>[];
    final v = widget.volume;
    if (v != null) {
      crumbs.add((v.name, v.path));
      final rel = p.relative(widget.path, from: v.path);
      if (rel != '.') {
        var acc = v.path;
        for (final part in p.split(rel)) {
          acc = p.join(acc, part);
          crumbs.add((part, acc));
        }
      }
    } else {
      var acc = '';
      for (final part in p.split(widget.path)) {
        acc = acc.isEmpty ? part : p.join(acc, part);
        crumbs.add((part, acc));
      }
    }

    return SizedBox(
      height: 44,
      child: ListView.separated(
        controller: _controller,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
        itemCount: crumbs.length,
        separatorBuilder: (_, _) => const Icon(Icons.chevron_right_rounded, size: 18, color: ClayColors.textMuted),
        itemBuilder: (_, i) {
          final last = i == crumbs.length - 1;
          final (label, path) = crumbs[i];
          return Material(
            color: last ? ClayColors.primarySoft : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () {
                if (i == 0 && widget.onRootTap != null && last) {
                  widget.onRootTap!();
                } else if (!last) {
                  widget.onTap(path);
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (i == 0) ...[
                      Icon(
                        v == null ? Icons.folder_rounded : volumeIcon(v),
                        size: 15,
                        color: last ? ClayColors.primary : ClayColors.textSecondary,
                      ),
                      const SizedBox(width: 5),
                    ],
                    Text(
                      label,
                      style: TextStyle(
                        fontWeight: last ? FontWeight.w700 : FontWeight.w500,
                        fontSize: 13,
                        color: last ? ClayColors.primary : ClayColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PasteBar extends StatelessWidget {
  const _PasteBar({required this.clipboard, required this.onPaste, required this.onCancel});

  final FileClipboard clipboard;
  final VoidCallback onPaste;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final n = clipboard.paths.length;
    final first = p.basename(clipboard.paths.first);
    return ClayContainer(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      radius: 26,
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
      child: Row(
        children: [
          ClayIconBadge(
            icon: clipboard.move ? Icons.content_cut_rounded : Icons.copy_rounded,
            color: clipboard.move ? ClayColors.primaryLight : ClayColors.primary,
            size: 40,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  clipboard.move ? tr('Ready to move') : tr('Ready to copy'),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                Text(
                  n == 1 ? first : '$first and ${n - 1} more',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: ClayColors.textSecondary, fontSize: 12),
                ),
              ],
            ),
          ),
          IconButton(onPressed: onCancel, icon: const Icon(Icons.close_rounded)),
          ClayPrimaryButton(label: tr('Paste'), icon: Icons.content_paste_rounded, onTap: onPaste),
        ],
      ),
    );
  }
}

/// Lightweight existence check used by other screens.
bool pathExists(String path) => FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;

/// Round translucent button for the coloured header.
class _GlassButton extends StatelessWidget {
  const _GlassButton({required this.icon, required this.onTap, this.tooltip});
  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip ?? '',
      child: Semantics(
        button: true,
        label: tooltip,
        child: Material(
          color: Colors.white.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: SizedBox(width: 42, height: 42, child: Icon(icon, color: Colors.white, size: 22)),
          ),
        ),
      ),
    );
  }
}

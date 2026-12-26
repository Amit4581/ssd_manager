import 'package:material_ui/material_ui.dart';

import '../models/file_item.dart';
import '../state/app_state.dart';
import '../theme/clay_theme.dart';
import '../utils/format.dart';
import '../widgets/clay.dart';
import '../widgets/file_actions.dart';
import '../widgets/file_tile.dart';
import '../widgets/selection_bar.dart';
import '../l10n/strings.dart';

/// Every file of one [FileKind] across all storage, or recent files when
/// [kind] is null.
class CategoryScreen extends StatefulWidget {
  const CategoryScreen({super.key, required this.kind});

  final FileKind? kind;

  @override
  State<CategoryScreen> createState() => _CategoryScreenState();
}

class _CategoryScreenState extends State<CategoryScreen> {
  final Set<String> _selected = {};
  SortBy _sort = SortBy.date;
  bool _asc = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppScope.read(context).scanCategories();
    });
  }

  List<FileItem> _items(AppState state) {
    final cats = state.categories;
    if (cats == null) return [];
    List<FileItem> list;
    if (widget.kind == null) {
      final cutoff = DateTime.now().subtract(const Duration(days: 30));
      list = [
        for (final l in cats.values)
          for (final f in l)
            if (f.modified.isAfter(cutoff)) f,
      ];
      list.sort((a, b) => b.modified.compareTo(a.modified));
      if (list.length > 500) list = list.sublist(0, 500);
      if (_sort != SortBy.date || _asc) sortItems(list, _sort, ascending: _asc);
      return list;
    }
    list = List.of(cats[widget.kind] ?? const <FileItem>[]);
    sortItems(list, _sort, ascending: _asc, foldersFirst: false);
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.categories == null && !state.scanning) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) state.scanCategories();
      });
    }
    final v = widget.kind == null
        ? const KindVisual(Icons.history_rounded, ClayColors.primaryLight, 'Recent')
        : visualFor(widget.kind!);
    final items = _items(state);
    final selectedItems = items.where((i) => _selected.contains(i.path)).toList();
    final totalBytes = items.fold<int>(0, (a, f) => a + f.size);

    return PopScope(
      canPop: _selected.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(_selected.clear);
      },
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
                child: Row(
                  children: [
                    ClayIconButton(
                      icon: _selected.isEmpty ? Icons.arrow_back_rounded : Icons.close_rounded,
                      onTap: () => _selected.isEmpty ? Navigator.of(context).maybePop() : setState(_selected.clear),
                    ),
                    const SizedBox(width: 14),
                    ClayIconBadge(icon: v.icon, color: v.color, size: 44),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _selected.isEmpty ? v.label : '${_selected.length} selected',
                            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
                          ),
                          Text(
                            state.categories == null
                                ? 'Scanning storage…'
                                : '${items.length} files · ${formatBytes(totalBytes)}',
                            style: const TextStyle(color: ClayColors.textSecondary, fontSize: 12.5),
                          ),
                        ],
                      ),
                    ),
                    if (_selected.isEmpty) ...[
                      ClayIconButton(
                        icon: state.gridView ? Icons.view_list_rounded : Icons.grid_view_rounded,
                        onTap: () => state.setGridView(!state.gridView),
                      ),
                      const SizedBox(width: 10),
                      ClayIconButton(icon: Icons.sort_rounded, onTap: _sortSheet),
                    ] else
                      ClayIconButton(
                        icon: Icons.select_all_rounded,
                        onTap: () => setState(() => _selected.addAll(items.map((e) => e.path))),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: state.categories == null
                    ? const SkeletonList()
                    : items.isEmpty
                    ? EmptyState(icon: v.icon, title: tr('No ${v.label.toLowerCase()} found'))
                    : RefreshIndicator(
                        onRefresh: () => state.scanCategories(force: true),
                        child: FileCollection(
                          items: items,
                          grid: state.gridView,
                          selected: _selected,
                          subtitleBuilder: (f) => '${formatBytes(f.size)} · ${f.parent.split('/').last}',
                          onTap: (f) {
                            if (_selected.isNotEmpty) {
                              _toggle(f);
                            } else {
                              FileActions.open(context, f, siblings: items);
                            }
                          },
                          onSwipeDelete: (f) => FileActions.delete(context, [f.path]),
                          onSwipeSelect: _toggle,
                          onLongPress: (f) => _selected.isEmpty
                              ? FileActions.showQuickMenu(context, f, onSelect: () => _toggle(f))
                              : _toggle(f),
                          onMore: (f) => FileActions.showItemMenu(context, f),
                        ),
                      ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: _selected.isEmpty
            ? null
            : SafeArea(
                child: SelectionActionBar(
                  selected: selectedItems,
                  compressTarget: selectedItems.isEmpty ? state.primaryRoot : selectedItems.first.parent,
                  onDone: () => setState(_selected.clear),
                ),
              ),
      ),
    );
  }

  void _toggle(FileItem f) {
    setState(() {
      if (!_selected.remove(f.path)) _selected.add(f.path);
    });
  }

  Future<void> _sortSheet() {
    return showClaySheet<void>(
      context,
      builder: (ctx) {
        Widget option(SortBy by, String label, IconData icon) {
          final active = _sort == by;
          return ClaySheetAction(
            icon: icon,
            label: label,
            subtitle: active ? (_asc ? 'Ascending' : 'Descending') : null,
            color: active ? ClayColors.primary : ClayColors.textMuted,
            onTap: () {
              setState(() {
                if (active) {
                  _asc = !_asc;
                } else {
                  _sort = by;
                  _asc = by == SortBy.name;
                }
              });
              Navigator.pop(ctx);
            },
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            option(SortBy.date, 'Date modified', Icons.schedule_rounded),
            option(SortBy.name, 'Name', Icons.sort_by_alpha_rounded),
            option(SortBy.size, 'Size', Icons.data_usage_rounded),
            option(SortBy.type, 'Type', Icons.category_rounded),
          ],
        );
      },
    );
  }
}

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../models/file_item.dart';
import '../services/file_service.dart';
import '../state/app_state.dart';
import '../theme/clay_theme.dart';
import '../widgets/clay.dart';
import '../widgets/file_actions.dart';
import '../widgets/file_tile.dart';
import '../l10n/strings.dart';

/// Recursive name search across all storage or inside one folder.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.initialRoot});

  /// When set, the user can limit the search to this folder.
  final String? initialRoot;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;
  bool _inFolder = false;
  FileKind? _kind;
  bool _searching = false;
  List<FileItem> _results = [];
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _inFolder = widget.initialRoot != null;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), _run);
  }

  Future<void> _run() async {
    final q = _controller.text.trim();
    if (q.isEmpty && _kind == null) {
      setState(() {
        _results = [];
        _searching = false;
      });
      return;
    }
    final state = AppScope.read(context);
    final roots = _inFolder && widget.initialRoot != null ? [widget.initialRoot!] : state.volumeRoots;
    final token = ++_token;
    setState(() => _searching = true);
    final results = await FileService.search(roots, q, showHidden: state.showHidden, kind: _kind);
    if (!mounted || token != _token) return;
    results.sort((a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    setState(() {
      _results = results;
      _searching = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
              child: Row(
                children: [
                  ClayIconButton(icon: Icons.arrow_back_rounded, onTap: () => Navigator.of(context).maybePop()),
                  const SizedBox(width: 14),
                  Expanded(
                    child: ClayContainer(
                      emboss: true,
                      depth: 0.7,
                      radius: 20,
                      color: ClayColors.background,
                      child: TextField(
                        controller: _controller,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        onChanged: (_) => _schedule(),
                        onSubmitted: (_) => _run(),
                        decoration: InputDecoration(
                          hintText: tr('Search files and folders'),
                          prefixIcon: const Icon(Icons.search_rounded, color: ClayColors.primary),
                          suffixIcon: _controller.text.isEmpty
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.close_rounded),
                                  onPressed: () {
                                    _controller.clear();
                                    _run();
                                  },
                                ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 56,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(18, 2, 18, 12),
                children: [
                  if (widget.initialRoot != null) ...[
                    _chip(
                      label: _inFolder ? tr('In "${p.basename(widget.initialRoot!)}"') : tr('All storage'),
                      icon: _inFolder ? Icons.folder_rounded : Icons.public_rounded,
                      selected: true,
                      onTap: () {
                        setState(() => _inFolder = !_inFolder);
                        _run();
                      },
                    ),
                    const SizedBox(width: 10),
                  ],
                  for (final k in const [
                    FileKind.image,
                    FileKind.video,
                    FileKind.audio,
                    FileKind.document,
                    FileKind.archive,
                    FileKind.apk,
                  ]) ...[
                    _chip(
                      label: visualFor(k).label,
                      icon: visualFor(k).icon,
                      selected: _kind == k,
                      color: visualFor(k).color,
                      onTap: () {
                        setState(() => _kind = _kind == k ? null : k);
                        _run();
                      },
                    ),
                    const SizedBox(width: 10),
                  ],
                ],
              ),
            ),
            if (_searching)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 18),
                child: LinearProgressIndicator(minHeight: 3),
              ),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _chip({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
    Color color = ClayColors.primary,
  }) {
    return ClayButton(
      onTap: onTap,
      radius: 14,
      depth: 0.5,
      color: selected ? color : ClayColors.surface,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: selected ? Colors.white : color),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 13,
              color: selected ? Colors.white : ClayColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _body() {
    if (_controller.text.trim().isEmpty && _kind == null) {
      return EmptyState(
        icon: Icons.manage_search_rounded,
        title: tr('Find anything'),
        message: tr('Search by name or type'),
      );
    }
    if (!_searching && _results.isEmpty) {
      return EmptyState(icon: Icons.search_off_rounded, title: tr('No results'));
    }
    return FileCollection(
      items: _results,
      grid: false,
      selected: const {},
      subtitleBuilder: (f) => f.parent,
      onTap: (f) {
        if (f.isDir) {
          AppScope.read(context).openInBrowser(f.path);
          Navigator.of(context).popUntil((r) => r.isFirst);
        } else {
          FileActions.open(context, f, siblings: _results);
        }
      },
      onLongPress: (f) => FileActions.showQuickMenu(context, f),
      onMore: (f) => FileActions.showItemMenu(context, f),
      onSwipeDelete: (f) => FileActions.delete(context, [f.path]),
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 40),
    );
  }
}

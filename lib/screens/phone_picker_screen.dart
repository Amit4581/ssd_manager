import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../models/file_item.dart';
import '../services/file_service.dart';
import '../state/app_state.dart';
import '../theme/clay_theme.dart';
import '../utils/format.dart';
import '../widgets/clay.dart';
import '../widgets/dialogs.dart';
import '../widgets/file_tile.dart';
import '../l10n/strings.dart';

/// Lets the user tick files and folders on the phone. Pops with the chosen
/// paths, or null if they back out.
///
/// With [chooseFolder], the user instead opens the folder they want and taps
/// the button: the screen pops with a one-item list holding that folder.
class PhonePickerScreen extends StatefulWidget {
  const PhonePickerScreen({super.key, required this.actionLabel, required this.title, this.chooseFolder = false});

  final bool chooseFolder;

  /// Text of the confirm button, e.g. "Copy to NVMESSD".
  final String actionLabel;
  final String title;

  @override
  State<PhonePickerScreen> createState() => _PhonePickerScreenState();
}

class _PhonePickerScreenState extends State<PhonePickerScreen> {
  late String _root;
  late String _dir;
  List<FileItem> _items = [];
  bool _loading = true;
  String? _error;

  /// Selected paths, kept across folders.
  final Map<String, FileItem> _picked = {};
  bool _started = false;

  // Search: matches anywhere below the open folder.
  final _searchCtl = TextEditingController();
  Timer? _debounce;
  String _query = '';
  List<FileItem>? _results;
  bool _searching = false;
  int _searchToken = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtl.dispose();
    super.dispose();
  }

  void _onQuery(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => _runSearch(v.trim()));
  }

  Future<void> _runSearch(String q) async {
    final token = ++_searchToken;
    if (q.isEmpty) {
      setState(() {
        _query = '';
        _results = null;
        _searching = false;
      });
      return;
    }
    setState(() {
      _query = q;
      _searching = true;
    });
    final showHidden = AppScope.read(context).showHidden;
    final found = await FileService.search([_dir], q, showHidden: showHidden, limit: 400);
    if (!mounted || token != _searchToken) return;
    found.sort((a, b) {
      // Names that start with the query first, then folders, then A–Z.
      final ql = q.toLowerCase();
      final sa = a.name.toLowerCase().startsWith(ql), sb = b.name.toLowerCase().startsWith(ql);
      if (sa != sb) return sa ? -1 : 1;
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    setState(() {
      _results = found;
      _searching = false;
    });
  }

  void _clearSearch() {
    _searchCtl.clear();
    _runSearch('');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      final state = AppScope.read(context);
      _root = state.primaryRoot;
      _dir = _root;
      _load();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final showHidden = AppScope.read(context).showHidden;
      final list = await FileService.list(_dir, showHidden: showHidden);
      list.sort((a, b) {
        if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      if (!mounted) return;
      setState(() {
        _items = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'This folder can\'t be opened';
      });
    }
  }

  void _go(String dir) {
    _dir = dir;
    _items = [];
    if (_query.isNotEmpty) _clearSearch();
    _load();
  }

  bool get _atRoot => p.equals(_dir, _root);

  void _toggle(FileItem e) {
    setState(() {
      if (_picked.containsKey(e.path)) {
        _picked.remove(e.path);
      } else {
        _picked[e.path] = e;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final crumbs = p.split(p.relative(_dir, from: _root)).where((s) => s != '.').toList();
    final pickedBytes = _picked.values.where((e) => !e.isDir).fold<int>(0, (a, e) => a + e.size);
    final pickedFolders = _picked.values.where((e) => e.isDir).length;

    return PopScope(
      canPop: _atRoot,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _go(p.dirname(_dir));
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
                      icon: Icons.close_rounded,
                      tooltip: tr('Cancel'),
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
                          ),
                          Text(
                            widget.chooseFolder ? 'Open a folder, then tap Save' : 'Select files to copy',
                            style: const TextStyle(color: ClayColors.textMuted, fontSize: 12.5),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (state.volumes.length > 1)
                SizedBox(
                  height: 44,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      for (final v in state.volumes)
                        Padding(
                          padding: const EdgeInsets.only(right: 8, top: 4),
                          child: ChoiceChip(
                            label: Text(v.name),
                            selected: p.equals(_root, v.path),
                            onSelected: (_) {
                              _root = v.path;
                              _go(v.path);
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              // Breadcrumb path
              SizedBox(
                height: 40,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                    TextButton.icon(
                      onPressed: () => _go(_root),
                      icon: const Icon(Icons.phone_android_rounded, size: 18),
                      label: Text(
                        state.volumes.where((v) => p.equals(v.path, _root)).map((v) => v.name).firstOrNull ?? 'Phone',
                      ),
                    ),
                    for (var i = 0; i < crumbs.length; i++) ...[
                      const Icon(Icons.chevron_right_rounded, size: 18, color: ClayColors.textMuted),
                      TextButton(
                        onPressed: () => _go(p.joinAll([_root, ...crumbs.take(i + 1)])),
                        child: Text(crumbs[i]),
                      ),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                child: ClayContainer(
                  radius: 18,
                  depth: 0.5,
                  emboss: true,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: TextField(
                    controller: _searchCtl,
                    onChanged: _onQuery,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (v) => _runSearch(v.trim()),
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      filled: false,
                      icon: const Icon(Icons.search_rounded, color: ClayColors.textMuted),
                      hintText: 'Search in ${_atRoot ? 'phone' : p.basename(_dir)}',
                      suffixIcon: _searchCtl.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: tr('Clear search'),
                              icon: const Icon(Icons.close_rounded),
                              onPressed: _clearSearch,
                            ),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1, color: ClayColors.line),
              Expanded(child: _query.isEmpty ? _body() : _searchBody()),
            ],
          ),
        ),
        bottomNavigationBar: widget.chooseFolder
            ? _folderBar()
            : SafeArea(
                child: ClayContainer(
                  margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  radius: 24,
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _picked.isEmpty
                              ? 'Nothing selected'
                              : [
                                  '${_picked.length} selected',
                                  if (pickedBytes > 0) formatBytes(pickedBytes),
                                  if (pickedFolders > 0) '$pickedFolders folder${pickedFolders == 1 ? '' : 's'}',
                                ].join(' · '),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      ClayPrimaryButton(
                        label: widget.actionLabel,
                        icon: Icons.upload_rounded,
                        onTap: _picked.isEmpty ? null : () => Navigator.of(context).pop(_picked.keys.toList()),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget _folderBar() {
    final name = _atRoot
        ? (AppScope.read(context).volumes.where((v) => p.equals(v.path, _root)).map((v) => v.name).firstOrNull ??
              'Phone')
        : p.basename(_dir);
    return SafeArea(
      child: ClayContainer(
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        radius: 24,
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('Save into'), style: TextStyle(color: ClayColors.textMuted, fontSize: 12.5)),
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
            ClayIconButton(icon: Icons.create_new_folder_rounded, tooltip: tr('New folder'), onTap: _newFolder),
            const SizedBox(width: 8),
            ClayPrimaryButton(
              label: widget.actionLabel,
              icon: Icons.download_rounded,
              onTap: () => Navigator.of(context).pop([_dir]),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _newFolder() async {
    final name = await showNameDialog(
      context,
      title: tr('New folder'),
      confirmLabel: tr('Create'),
      icon: Icons.create_new_folder_rounded,
      selectBaseName: false,
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    try {
      final path = await FileService.createFolder(_dir, name.trim());
      if (mounted) _go(path);
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    }
  }

  Widget _searchBody() {
    final r = _results;
    if (_searching && r == null) return const Center(child: CircularProgressIndicator());
    if (r == null || r.isEmpty) {
      return EmptyState(
        icon: Icons.search_off_rounded,
        title: _searching ? tr('Searching…') : tr('Nothing matches "$_query"'),
        message: _searching ? null : 'Try another word',
      );
    }
    return ListView.builder(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 24),
      itemCount: r.length + 1,
      itemBuilder: (_, i) {
        if (i == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
            child: Text(
              '${r.length}${r.length >= 400 ? '+' : ''} result${r.length == 1 ? '' : 's'}${_searching ? ' · still searching' : ''}',
              style: const TextStyle(color: ClayColors.textMuted, fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          );
        }
        final e = r[i - 1];
        final picked = _picked.containsKey(e.path);
        final where = p.relative(e.parent, from: _root);
        return FileListTile(
          item: e,
          selected: picked,
          selectionMode: !widget.chooseFolder,
          subtitle: [if (!e.isDir) formatBytes(e.size), 'in ${where == '.' ? 'top folder' : where}'].join(' · '),
          onTap: widget.chooseFolder ? (e.isDir ? () => _go(e.path) : () {}) : () => _toggle(e),
          onLongPress: widget.chooseFolder ? null : () => _toggle(e),
          onSelect: widget.chooseFolder ? null : () => _toggle(e),
        );
      },
    );
  }

  Widget _body() {
    if (_loading && _items.isEmpty) return const Center(child: CircularProgressIndicator());
    if (_error != null) return EmptyState(icon: Icons.lock_rounded, title: _error!);
    if (_items.isEmpty) return EmptyState(icon: Icons.folder_open_rounded, title: tr('This folder is empty'));
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 24),
      itemCount: _items.length,
      itemBuilder: (_, i) {
        final e = _items[i];
        final picked = _picked.containsKey(e.path);
        if (widget.chooseFolder) {
          return Opacity(
            opacity: e.isDir ? 1 : 0.4,
            child: FileListTile(item: e, onTap: e.isDir ? () => _go(e.path) : () {}),
          );
        }
        return FileListTile(
          item: e,
          selected: picked,
          selectionMode: true,
          // Tapping a folder opens it; the tick box picks it.
          onTap: e.isDir ? () => _go(e.path) : () => _toggle(e),
          onLongPress: () => _toggle(e),
          onSelect: () => _toggle(e),
        );
      },
    );
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../state/app_state.dart';
import '../theme/clay_theme.dart';
import '../widgets/clay.dart';
import '../widgets/dialogs.dart';
import '../l10n/strings.dart';

/// Built-in viewer/editor for text and code files.
class TextEditorScreen extends StatefulWidget {
  const TextEditorScreen({super.key, required this.path});
  final String path;

  @override
  State<TextEditorScreen> createState() => _TextEditorScreenState();
}

class _TextEditorScreenState extends State<TextEditorScreen> {
  final _controller = TextEditingController();
  String _original = '';
  bool _loading = true;
  bool _editing = false;
  bool _wrap = true;
  double _fontSize = 14;
  String? _error;

  bool get _dirty => _controller.text != _original;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final bytes = await File(widget.path).readAsBytes();
      final text = utf8.decode(bytes, allowMalformed: true);
      if (!mounted) return;
      setState(() {
        _original = text;
        _controller.text = text;
        _loading = false;
        _editing = text.isEmpty;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = describeError(e);
          _loading = false;
        });
      }
    }
  }

  Future<bool> _save() async {
    try {
      await File(widget.path).writeAsString(_controller.text, flush: true);
      if (!mounted) return true;
      setState(() => _original = _controller.text);
      AppScope.read(context).fileSystemChanged(scanPaths: [widget.path]);
      showToast(context, tr('Saved'));
      return true;
    } catch (e) {
      if (mounted) showToast(context, tr('Save failed: ${describeError(e)}'));
      return false;
    }
  }

  Future<void> _onPop() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => ClayDialog(
        title: tr('Unsaved changes'),
        icon: Icons.save_rounded,
        actions: [
          ClayButton(
            onTap: () => Navigator.pop(ctx, 'discard'),
            radius: 18,
            depth: 0.6,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            child: Text(
              tr('Discard'),
              style: TextStyle(color: ClayColors.danger, fontWeight: FontWeight.w700),
            ),
          ),
          ClayPrimaryButton(label: tr('Save'), onTap: () => Navigator.pop(ctx, 'save')),
        ],
        child: Text(tr('Save your changes before leaving?'), style: TextStyle(color: ClayColors.textSecondary)),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'save' && !await _save()) return;
    if (mounted) {
      _original = _controller.text = choice == 'discard' ? _original : _controller.text;
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onPop();
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Row(
                  children: [
                    ClayIconButton(icon: Icons.arrow_back_rounded, onTap: () => Navigator.of(context).maybePop()),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            p.basename(widget.path),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                          ),
                          Text(
                            _dirty ? 'Edited' : (_editing ? 'Editing' : 'Read only'),
                            style: TextStyle(
                              color: _dirty ? ClayColors.warning : ClayColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    ClayIconButton(
                      icon: Icons.text_decrease_rounded,
                      size: 40,
                      iconSize: 18,
                      onTap: () => setState(() => _fontSize = (_fontSize - 1).clamp(9, 30)),
                    ),
                    const SizedBox(width: 8),
                    ClayIconButton(
                      icon: Icons.text_increase_rounded,
                      size: 40,
                      iconSize: 18,
                      onTap: () => setState(() => _fontSize = (_fontSize + 1).clamp(9, 30)),
                    ),
                    const SizedBox(width: 8),
                    ClayIconButton(
                      icon: Icons.wrap_text_rounded,
                      size: 40,
                      iconSize: 18,
                      selected: _wrap,
                      onTap: () => setState(() => _wrap = !_wrap),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: ClayContainer(
                    emboss: true,
                    depth: 0.7,
                    radius: 24,
                    color: ClayColors.surface,
                    child: _loading
                        ? const Center(child: CircularProgressIndicator())
                        : _error != null
                        ? Center(child: Text(_error!))
                        : _editorField(),
                  ),
                ),
              ),
            ],
          ),
        ),
        floatingActionButton: _loading || _error != null
            ? null
            : ClayIconButton(
                size: 60,
                iconSize: 28,
                color: ClayColors.primary,
                icon: _editing ? Icons.save_rounded : Icons.edit_rounded,
                tooltip: _editing ? tr('Save') : tr('Edit'),
                onTap: () async {
                  if (_editing) {
                    if (_dirty) await _save();
                    if (mounted) setState(() => _editing = false);
                  } else {
                    setState(() => _editing = true);
                  }
                },
              ),
      ),
    );
  }

  Widget _editorField() {
    final field = TextField(
      controller: _controller,
      readOnly: !_editing,
      maxLines: null,
      expands: _wrap,
      keyboardType: TextInputType.multiline,
      onChanged: (_) => setState(() {}),
      style: TextStyle(fontFamily: 'monospace', fontSize: _fontSize, height: 1.45, color: ClayColors.textPrimary),
      decoration: const InputDecoration(
        filled: false,
        border: InputBorder.none,
        contentPadding: EdgeInsets.fromLTRB(18, 16, 18, 90),
      ),
    );
    if (_wrap) return field;
    return SingleChildScrollView(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: IntrinsicWidth(
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: MediaQuery.of(context).size.width - 32),
            child: field,
          ),
        ),
      ),
    );
  }
}

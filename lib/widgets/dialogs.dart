import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/file_service.dart';
import '../theme/clay_theme.dart';
import 'clay.dart';
import '../l10n/strings.dart';

/// Clay-styled dialog shell.
class ClayDialog extends StatelessWidget {
  const ClayDialog({
    super.key,
    required this.title,
    required this.child,
    this.actions = const [],
    this.icon,
    this.iconColor = ClayColors.primary,
  });

  final String title;
  final Widget child;
  final List<Widget> actions;
  final IconData? icon;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ClayContainer(
        radius: 30,
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (icon != null) ...[
                  ClayIconBadge(icon: icon!, color: iconColor, size: 42),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Flexible(child: child),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  for (var i = 0; i < actions.length; i++) ...[
                    if (i > 0) const SizedBox(width: 12),
                    Flexible(child: actions[i]),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DialogTextButton extends StatelessWidget {
  const _DialogTextButton(this.label, this.onTap);
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ClayButton(
      onTap: onTap,
      radius: 18,
      depth: 0.6,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
      child: Text(
        label,
        style: const TextStyle(color: ClayColors.textSecondary, fontWeight: FontWeight.w700),
      ),
    );
  }
}

Future<String?> showNameDialog(
  BuildContext context, {
  required String title,
  String initial = '',
  String confirmLabel = 'OK',
  IconData icon = Icons.edit_rounded,
  bool selectBaseName = true,
}) {
  final controller = TextEditingController(text: initial);
  final dot = initial.lastIndexOf('.');
  controller.selection = TextSelection(baseOffset: 0, extentOffset: selectBaseName && dot > 0 ? dot : initial.length);
  String? error;
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        void submit() {
          final msg = FileService.validateName(controller.text);
          if (msg.isNotEmpty) {
            setState(() => error = msg);
            return;
          }
          Navigator.pop(ctx, controller.text.trim());
        }

        return ClayDialog(
          title: title,
          icon: icon,
          actions: [
            _DialogTextButton('Cancel', () => Navigator.pop(ctx)),
            ClayPrimaryButton(label: confirmLabel, onTap: submit),
          ],
          child: TextField(
            controller: controller,
            autofocus: true,
            onSubmitted: (_) => submit(),
            decoration: InputDecoration(hintText: tr('Name'), errorText: error),
          ),
        );
      },
    ),
  );
}

Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  IconData icon = Icons.help_rounded,
  Color color = ClayColors.primary,
}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => ClayDialog(
      title: title,
      icon: icon,
      iconColor: color,
      actions: [
        _DialogTextButton('Cancel', () => Navigator.pop(ctx, false)),
        ClayPrimaryButton(label: confirmLabel, color: color, onTap: () => Navigator.pop(ctx, true)),
      ],
      child: Text(message, style: const TextStyle(color: ClayColors.textSecondary, height: 1.4)),
    ),
  );
  return r ?? false;
}

Future<ConflictPolicy?> showConflictDialog(BuildContext context, List<String> names) {
  final preview = names.take(4).join('\n');
  final more = names.length > 4 ? '\n…and ${names.length - 4} more' : '';
  return showDialog<ConflictPolicy>(
    context: context,
    builder: (ctx) => ClayDialog(
      title: '${names.length} item${names.length == 1 ? '' : 's'} already exist',
      icon: Icons.content_copy_rounded,
      iconColor: ClayColors.warning,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('$preview$more'), style: const TextStyle(color: ClayColors.textSecondary, height: 1.4)),
          const SizedBox(height: 18),
          ClayPrimaryButton(
            label: tr('Keep both'),
            icon: Icons.copy_all_rounded,
            expand: true,
            onTap: () => Navigator.pop(ctx, ConflictPolicy.keepBoth),
          ),
          const SizedBox(height: 12),
          ClayPrimaryButton(
            label: tr('Replace'),
            icon: Icons.swap_horiz_rounded,
            color: ClayColors.danger,
            expand: true,
            onTap: () => Navigator.pop(ctx, ConflictPolicy.replace),
          ),
          const SizedBox(height: 12),
          ClayPrimaryButton(
            label: tr('Skip'),
            icon: Icons.skip_next_rounded,
            color: ClayColors.surfaceHigh,
            expand: true,
            onTap: () => Navigator.pop(ctx, ConflictPolicy.skip),
          ),
        ],
      ),
    ),
  );
}

/// Runs [task] while showing a clay progress dialog with a cancel button.
/// Returns the task result, or null if it failed / was cancelled (an error
/// snackbar is shown in that case).
Future<T?> runWithProgress<T>(
  BuildContext context, {
  required String title,
  required Future<T> Function(OpProgress progress) task,
  bool cancellable = true,
  void Function(Object error)? onError,
}) async {
  final progress = OpProgress();
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  var open = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      child: ClayDialog(
        title: title,
        icon: Icons.hourglass_top_rounded,
        actions: [
          if (cancellable)
            ClayButton(
              onTap: () => progress.cancelled = true,
              radius: 18,
              depth: 0.6,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
              child: Text(
                tr('Cancel'),
                style: TextStyle(color: ClayColors.danger, fontWeight: FontWeight.w700),
              ),
            ),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ValueListenableBuilder<double?>(
              valueListenable: progress.fraction,
              builder: (_, v, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (v == null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: const LinearProgressIndicator(minHeight: 12),
                    )
                  else
                    ClayProgressBar(value: v),
                  const SizedBox(height: 10),
                  Text(
                    v == null ? tr('Working…') : tr('${(v * 100).toStringAsFixed(0)}%'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            ValueListenableBuilder<String>(
              valueListenable: progress.label,
              builder: (_, v, _) => Text(
                v,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: ClayColors.textSecondary, fontSize: 12.5),
              ),
            ),
          ],
        ),
      ),
    ),
  ).whenComplete(() => open = false);

  try {
    return await task(progress);
  } on OperationCancelled {
    messenger.showSnackBar(SnackBar(content: Text(tr('Cancelled'))));
    return null;
  } catch (e) {
    if (onError != null) {
      if (open) {
        open = false;
        navigator.pop();
      }
      onError(e);
    } else {
      messenger.showSnackBar(SnackBar(content: Text(describeError(e))));
    }
    return null;
  } finally {
    if (open) navigator.pop();
    progress.dispose();
  }
}

String describeError(Object e) {
  if (e is OperationCancelled) return 'Cancelled';
  if (e is PlatformException) return e.message ?? e.code;
  if (e is Exception && e.toString().startsWith('FileSystemException')) {
    final s = e.toString();
    if (s.contains('Permission denied') || s.contains('errno = 13')) {
      return 'Permission denied';
    }
    final m = RegExp(r'FileSystemException: ([^,]+)').firstMatch(s);
    return m?.group(1) ?? s;
  }
  return e.toString();
}

void showToast(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// A message with an Undo button (shown for 5 seconds).
void showUndoToast(BuildContext context, String message, Future<void> Function() undo) {
  final messenger = ScaffoldMessenger.of(context);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 5),
        action: SnackBarAction(
          label: tr('Undo'),
          textColor: ClayColors.primaryLight,
          onPressed: () async {
            try {
              await undo();
            } catch (e) {
              messenger.showSnackBar(SnackBar(content: Text(describeError(e))));
            }
          },
        ),
      ),
    );
}

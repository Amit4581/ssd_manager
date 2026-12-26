import 'package:material_ui/material_ui.dart';

import '../models/file_item.dart';
import '../state/app_state.dart';
import '../theme/clay_theme.dart';
import 'clay.dart';
import 'file_actions.dart';

/// Floating clay action bar shown while items are selected.
class SelectionActionBar extends StatelessWidget {
  const SelectionActionBar({super.key, required this.selected, required this.onDone, required this.compressTarget});

  /// Selected items (full objects so single-item actions work).
  final List<FileItem> selected;

  /// Called after an action so the caller can clear the selection.
  final VoidCallback onDone;

  /// Folder where a ZIP of the selection is created.
  final String compressTarget;

  @override
  Widget build(BuildContext context) {
    final paths = selected.map((e) => e.path).toList();
    final single = selected.length == 1 ? selected.first : null;

    Widget action(IconData icon, String label, VoidCallback onTap, {Color color = ClayColors.primary}) {
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: color, size: 24),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return ClayContainer(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      radius: 26,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      child: Row(
        children: [
          action(Icons.copy_rounded, 'Copy', () {
            FileActions.copy(context, paths);
            onDone();
          }),
          action(Icons.content_cut_rounded, 'Move', () {
            FileActions.cut(context, paths);
            onDone();
          }),
          if (AppScope.of(context).hasDirectUsbDrive)
            action(Icons.usb_rounded, 'To SSD', () async {
              await FileActions.sendToUsbDrive(context, paths);
              onDone();
            }, color: ClayColors.teal)
          else if (AppScope.of(context).volumes.length > 1)
            action(Icons.send_to_mobile_rounded, 'Send', () async {
              await FileActions.sendTo(context, paths);
              onDone();
            }, color: ClayColors.success),
          action(Icons.share_rounded, 'Share', () => FileActions.share(context, paths), color: ClayColors.pink),
          action(Icons.folder_zip_rounded, 'Zip', () async {
            await FileActions.compress(context, paths, compressTarget);
            onDone();
          }, color: ClayColors.warning),
          if (single != null)
            action(Icons.drive_file_rename_outline_rounded, 'Rename', () async {
              await FileActions.rename(context, single);
              onDone();
            }, color: ClayColors.teal),
          action(Icons.delete_rounded, 'Delete', () async {
            final ok = await FileActions.delete(context, paths);
            if (ok) onDone();
          }, color: ClayColors.danger),
        ],
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../state/app_state.dart';
import '../theme/clay_theme.dart';
import '../widgets/clay.dart';
import '../widgets/dialogs.dart';
import 'about_screen.dart';
import 'trash_screen.dart';
import '../l10n/strings.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 130),
          children: [
            Text(tr('Settings'), style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700, letterSpacing: -0.6)),
            ClaySectionTitle(tr('Browsing')),
            _Group(
              children: [
                _ActionRow(
                  icon: Icons.translate_rounded,
                  color: ClayColors.teal,
                  title: tr('Language'),
                  subtitle: Lang.options[state.language] ?? 'English',
                  onTap: () => _pickLanguage(context, state),
                ),
                _SwitchRow(
                  icon: Icons.visibility_rounded,
                  color: ClayColors.slate,
                  title: tr('Show hidden files'),
                  subtitle: tr('Names starting with a dot'),
                  value: state.showHidden,
                  onChanged: state.setShowHidden,
                ),
                _SwitchRow(
                  icon: Icons.grid_view_rounded,
                  color: ClayColors.blue,
                  title: tr('Grid view'),
                  subtitle: tr('Tiles instead of a list'),
                  value: state.gridView,
                  onChanged: state.setGridView,
                ),
                _SwitchRow(
                  icon: Icons.folder_rounded,
                  color: ClayColors.primary,
                  title: tr('Folders first'),
                  subtitle: tr('Folders above files'),
                  value: state.foldersFirst,
                  onChanged: state.setFoldersFirst,
                ),
              ],
            ),
            ClaySectionTitle(tr('Delete options')),
            _Group(
              children: [
                _SwitchRow(
                  icon: Icons.recycling_rounded,
                  color: ClayColors.success,
                  title: tr('Use recycle bin'),
                  subtitle: tr('Restore deleted items later'),
                  value: state.useTrash,
                  onChanged: state.setUseTrash,
                ),
                _ActionRow(
                  icon: Icons.delete_outline_rounded,
                  color: ClayColors.red,
                  title: tr('Open recycle bin'),
                  subtitle: tr('Deleted items'),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TrashScreen())),
                ),
                _SwitchRow(
                  icon: Icons.verified_user_rounded,
                  color: ClayColors.warning,
                  title: tr('Confirm before deleting'),
                  subtitle: tr('Ask before deleting'),
                  value: state.confirmDelete,
                  onChanged: state.setConfirmDelete,
                ),
              ],
            ),
            ClaySectionTitle(tr('Privacy & access')),
            _Group(
              children: [
                _ActionRow(
                  icon: Icons.history_toggle_off_rounded,
                  color: ClayColors.pink,
                  title: tr('Clear recent files'),
                  onTap: () {
                    state.clearRecents();
                    showToast(context, tr('Recent files cleared'));
                  },
                ),
                _ActionRow(
                  icon: Icons.admin_panel_settings_rounded,
                  color: ClayColors.teal,
                  title: tr('Storage permission'),
                  subtitle: tr('System app settings'),
                  onTap: openAppSettings,
                ),
              ],
            ),
            ClaySectionTitle(tr('About')),
            _Group(
              children: [
                _ActionRow(
                  icon: Icons.privacy_tip_rounded,
                  color: ClayColors.blue,
                  title: tr('Privacy policy'),
                  subtitle: tr('No data collected'),
                  onTap: () =>
                      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PrivacyPolicyScreen())),
                ),
                _ActionRow(
                  icon: Icons.code_rounded,
                  color: ClayColors.slate,
                  title: tr('Open-source licences'),
                  subtitle: tr('Licences and source code'),
                  onTap: () => showOpenSourceLicences(context),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ClayContainer(
              radius: 26,
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  GradientBadge(icon: Icons.folder_special_rounded, color: ClayColors.primary, size: 52),
                  SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('SSD Manager', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
                        Text(
                          tr('Version 1.0.1'),
                          style: TextStyle(color: ClayColors.textSecondary, fontSize: 12.5),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          tr('by $kCompanyName'),
                          style: TextStyle(color: ClayColors.primary, fontWeight: FontWeight.w700, fontSize: 13.5),
                        ),
                        Text(
                          tr('Developed by $kDeveloperName'),
                          style: TextStyle(color: ClayColors.textSecondary, fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return ClayContainer(
      radius: 26,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: ClayColors.primarySoft),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          GradientBadge(icon: icon, color: color, size: 40),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                if (subtitle != null)
                  Text(subtitle!, style: const TextStyle(color: ClayColors.textSecondary, fontSize: 12)),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({required this.icon, required this.color, required this.title, required this.onTap, this.subtitle});

  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            GradientBadge(icon: icon, color: color, size: 40),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  if (subtitle != null)
                    Text(subtitle!, style: const TextStyle(color: ClayColors.textSecondary, fontSize: 12)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: ClayColors.textMuted),
          ],
        ),
      ),
    );
  }
}

void _pickLanguage(BuildContext context, AppState state) {
  showClaySheet<void>(
    context,
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final e in Lang.options.entries)
          ClaySheetAction(
            icon: state.language == e.key ? Icons.check_circle_rounded : Icons.circle_outlined,
            label: e.value,
            color: ClayColors.teal,
            onTap: () {
              Navigator.pop(ctx);
              state.setLanguage(e.key);
              rebuildAllText(context);
            },
          ),
      ],
    ),
  );
}

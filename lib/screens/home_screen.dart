import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../models/file_item.dart';
import '../services/storage_service.dart';
import '../state/app_state.dart';
import '../theme/clay_theme.dart';
import '../utils/format.dart';
import '../widgets/clay.dart';
import '../widgets/file_actions.dart';
import '../widgets/file_tile.dart';
import 'category_screen.dart';
import 'cleaner_screen.dart';
import 'search_screen.dart';
import 'share_server_screen.dart';
import 'trash_screen.dart';
import 'usb_drive_screen.dart';
import '../l10n/strings.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppScope.read(context).scanCategories();
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.categories == null && !state.scanning) {
      // Cache was invalidated by a file change: rescan in the background.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) state.scanCategories();
      });
    }
    final primary = state.volumes.isEmpty ? null : state.volumes.first;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: ClayColors.primary,
          onRefresh: () async {
            await state.refreshVolumes();
            await state.scanCategories(force: true);
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 130),
            children: [
              _HeroCard(
                state: state,
                primary: primary,
                onSearch: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SearchScreen())),
              ),
              const SizedBox(height: 16),
              for (final v in state.volumes.skip(primary == null ? 0 : 1)) ...[
                _StorageCard(volume: v, onTap: () => state.openInBrowser(v.path)),
                const SizedBox(height: 12),
              ],
              for (final v in state.unavailableVolumes) ...[
                _UnavailableDriveCard(volume: v),
                const SizedBox(height: 12),
              ],
              if (state.unavailableVolumes.isEmpty &&
                  state.usbDevices.isNotEmpty &&
                  !state.volumes.any((v) => v.usb)) ...[
                _RawUsbCard(name: state.directUsbName),
                const SizedBox(height: 12),
              ],
              _SectionLabel(tr('Quick actions')),
              _Shortcuts(state: state),
              _SectionLabel(
                tr('Browse by type'),
                trailing: state.scanning
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : null,
              ),
              _CategoryGrid(state: state),
              if (state.favorites.isNotEmpty) ...[_SectionLabel(tr('Favourite folders')), _Favorites(state: state)],
              if (state.categories != null) ...[
                _SectionLabel(tr('What\'s using space')),
                _StorageAnalysis(categories: state.categories!),
              ],
              _Recents(state: state),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text, {this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 26, 2, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: ClayColors.textPrimary),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class _StorageCard extends StatelessWidget {
  const _StorageCard({required this.volume, required this.onTap});

  final StorageVolume volume;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final known = volume.total > 0;
    final pct = volume.usedFraction;
    final ringColor = pct > 0.9 ? ClayColors.danger : ClayColors.primary;
    return ClayButton(
      onTap: onTap,
      radius: 24,
      depth: 0.7,
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          SizedBox(
            width: 64,
            height: 64,
            child: known
                ? CustomPaint(
                    painter: _RingPainter(pct, ringColor),
                    child: Center(
                      child: Text(
                        tr('${(pct * 100).round()}%'),
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: ringColor),
                      ),
                    ),
                  )
                : ClayIconBadge(icon: volumeIcon(volume), color: ClayColors.primary, size: 56),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(volumeIcon(volume), size: 17, color: ClayColors.textSecondary),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        volume.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  known ? '${formatBytes(volume.used)} of ${formatBytes(volume.total)} used' : volume.path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: ClayColors.textSecondary, fontSize: 13),
                ),
                if (known && pct > 0.9) ...[
                  const SizedBox(height: 6),
                  Text(
                    tr('Almost full · ${formatBytes(volume.free)} left'),
                    style: const TextStyle(color: ClayColors.danger, fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                  if (!volume.removable)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Material(
                        color: ClayColors.primarySoft,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () =>
                              Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CleanerScreen())),
                          child: Padding(
                            padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.cleaning_services_rounded, size: 16, color: ClayColors.primary),
                                SizedBox(width: 6),
                                Text(
                                  tr('Free up space'),
                                  style: TextStyle(
                                    color: ClayColors.primary,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, color: ClayColors.textMuted),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.value, this.color);
  final double value;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 7.0;
    final rect = Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke, size.height - stroke);
    final track = Paint()
      ..color = ClayColors.line
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    final arc = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = stroke;
    canvas.drawArc(rect, 0, math.pi * 2, false, track);
    canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * value.clamp(0.0, 1.0), false, arc);
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) => old.value != value || old.color != color;
}

/// Everyday destinations, each with a plain label.
class _Shortcuts extends StatelessWidget {
  const _Shortcuts({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final downloads = p.join(state.primaryRoot, 'Download');
    Widget item(IconData icon, String label, Color color, VoidCallback onTap) {
      return Expanded(
        child: Semantics(
          button: true,
          label: tr(label),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                children: [
                  GradientBadge(icon: icon, color: color, size: 54),
                  const SizedBox(height: 8),
                  Text(
                    tr(label),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.zero,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          item(Icons.download_rounded, 'Downloads', ClayColors.blue, () {
            state.openInBrowser(Directory(downloads).existsSync() ? downloads : state.primaryRoot);
          }),
          item(Icons.history_rounded, 'Recent', ClayColors.primary, () {
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CategoryScreen(kind: null)));
          }),
          item(Icons.wifi_tethering_rounded, 'Share to PC', ClayColors.teal, () {
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ShareServerScreen()));
          }),
          item(Icons.cleaning_services_rounded, 'Clean up', ClayColors.orange, () {
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CleanerScreen()));
          }),
          item(Icons.delete_outline_rounded, 'Recycle bin', ClayColors.red, () {
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TrashScreen()));
          }),
        ],
      ),
    );
  }
}

class _CategoryGrid extends StatelessWidget {
  const _CategoryGrid({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    const kinds = [FileKind.image, FileKind.video, FileKind.audio, FileKind.document, FileKind.archive, FileKind.apk];
    final cats = state.categories;
    return GridView.count(
      padding: EdgeInsets.zero,
      crossAxisCount: 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      childAspectRatio: 1.05,
      children: [
        for (final k in kinds)
          () {
            final v = visualFor(k);
            final list = cats?[k];
            final bytes = list?.fold<int>(0, (a, f) => a + f.size) ?? 0;
            final light = Color.lerp(v.color, Colors.white, 0.18)!;
            final dark = Color.lerp(v.color, Colors.black, 0.12)!;
            return _PressScale(
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CategoryScreen(kind: k))),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [light, dark]),
                  boxShadow: [
                    BoxShadow(color: v.color.withValues(alpha: 0.32), blurRadius: 16, offset: const Offset(0, 8)),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: Stack(
                    children: [
                      Positioned(
                        right: -14,
                        bottom: -14,
                        child: Icon(v.icon, size: 78, color: Colors.white.withValues(alpha: 0.16)),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 10, 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.24),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(v.icon, color: Colors.white, size: 21),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  v.label,
                                  maxLines: 1,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14.5,
                                  ),
                                ),
                                Text(
                                  list == null ? tr('Counting…') : '${list.length} · ${formatBytes(bytes)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.85),
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }(),
      ],
    );
  }
}

IconData volumeIcon(StorageVolume v) {
  if (v.usb) return Icons.usb_rounded;
  if (v.removable) return Icons.sd_card_rounded;
  return Icons.phone_android_rounded;
}

/// A drive Android detected but could not mount (wrong filesystem, still
/// being checked, or ejected).
class _UnavailableDriveCard extends StatelessWidget {
  const _UnavailableDriveCard({required this.volume});
  final StorageVolume volume;

  @override
  Widget build(BuildContext context) {
    final String title;
    final String message;
    if (volume.checking) {
      title = '${volume.name} is being checked';
      message = 'Preparing…';
    } else if (volume.unmountable) {
      title = volume.looksNtfs ? '${volume.name} (NTFS)' : '${volume.name} can\'t be mounted';
      message = volume.looksNtfs ? 'NTFS · Tap to open' : 'Unsupported format · Tap for help';
    } else {
      title = '${volume.name} is not mounted';
      message = 'Reconnect the drive';
    }
    final canRead = volume.unmountable;
    if (canRead && volume.looksNtfs) {
      return _DriveHeroCard(
        total: AppScope.of(context).usbTotal,
        free: AppScope.of(context).usbFree,
        name: volume.name,
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const UsbDriveScreen())),
        onHelp: () => _showHelp(context),
      );
    }
    return ClayButton(
      onTap: canRead
          ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const UsbDriveScreen()))
          : () => _showHelp(context),
      onLongPress: () => _showHelp(context),
      color: ClayColors.surface,
      radius: 28,
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          GradientBadge(
            icon: volume.checking ? Icons.hourglass_top_rounded : Icons.usb_rounded,
            color: volume.checking ? ClayColors.warning : ClayColors.teal,
            size: 50,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 4),
                Text(message, style: const TextStyle(color: ClayColors.textSecondary, fontSize: 12.5, height: 1.35)),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, color: ClayColors.textMuted),
        ],
      ),
    );
  }

  void _showHelp(BuildContext context) {
    Widget step(String n, String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClayContainer(
            width: 28,
            height: 28,
            radius: 10,
            depth: 0.4,
            color: ClayColors.primary,
            child: Center(
              child: Text(
                n,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: const TextStyle(height: 1.4))),
        ],
      ),
    );

    showClaySheet<void>(
      context,
      builder: (ctx) => SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const ClayIconBadge(icon: Icons.usb_rounded, color: ClayColors.primary, size: 46),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(volume.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              'Android found the drive${volume.uuid == null ? '' : ' (ID ${volume.uuid})'} but reports it as '
              '"${volume.state}". Apps can only see drives that Android itself mounts, and Android '
              'supports FAT32 and exFAT — not NTFS.',
              style: const TextStyle(color: ClayColors.textSecondary, height: 1.45),
            ),
            const SizedBox(height: 14),
            Text(tr('What happens next'), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            const SizedBox(height: 6),
            step('1', 'No formatting needed. Your files are safe.'),
            step('2', 'Tap the drive card on Home to open it.'),
            step('3', 'Copy, move, rename and add files both ways.'),
            const SizedBox(height: 12),
            Text(
              tr('Other apps can\'t use the drive while it\'s open here.'),
              style: TextStyle(color: ClayColors.textSecondary, fontSize: 12.5),
            ),
          ],
        ),
      ),
    );
  }
}

class _RawUsbCard extends StatelessWidget {
  const _RawUsbCard({required this.name});
  final String name;

  @override
  Widget build(BuildContext context) {
    return _DriveHeroCard(
      total: AppScope.of(context).usbTotal,
      free: AppScope.of(context).usbFree,
      name: name,
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const UsbDriveScreen())),
    );
    // ignore: dead_code
    return ClayButton(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const UsbDriveScreen())),
      radius: 24,
      depth: 0.7,
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          const ClayIconBadge(icon: Icons.usb_rounded, color: ClayColors.teal, size: 50),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 4),
                Text(tr('Tap to open'), style: TextStyle(color: ClayColors.textSecondary, fontSize: 12.5)),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, color: ClayColors.textMuted),
        ],
      ),
    );
  }
}

class _Favorites extends StatelessWidget {
  const _Favorites({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 64,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        itemCount: state.favorites.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, i) {
          final path = state.favorites[i];
          return ClayButton(
            onTap: () => state.openInBrowser(path),
            onLongPress: () => state.toggleFavorite(path),
            radius: 20,
            depth: 0.7,
            padding: const EdgeInsets.fromLTRB(10, 8, 16, 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const KindIcon(kind: FileKind.folder, size: 38),
                const SizedBox(width: 10),
                Text(p.basename(path), style: const TextStyle(fontWeight: FontWeight.w700)),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _StorageAnalysis extends StatelessWidget {
  const _StorageAnalysis({required this.categories});
  final Map<FileKind, List<FileItem>> categories;

  @override
  Widget build(BuildContext context) {
    final rows = <(FileKind, int, int)>[];
    var total = 0;
    for (final e in categories.entries) {
      final bytes = e.value.fold<int>(0, (a, f) => a + f.size);
      total += bytes;
      rows.add((e.key, bytes, e.value.length));
    }
    rows.sort((a, b) => b.$2.compareTo(a.$2));
    return ClayContainer(
      radius: 28,
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          // Stacked bar of all categories.
          ClayContainer(
            height: 18,
            radius: 9,
            emboss: true,
            depth: 0.5,
            color: ClayColors.background,
            child: Row(
              children: [
                for (final r in rows)
                  if (total > 0 && r.$2 > 0)
                    Expanded(
                      flex: (r.$2 * 1000 ~/ total).clamp(1, 1000),
                      child: Container(color: visualFor(r.$1).color),
                    ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          for (final r in rows.take(6))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(color: visualFor(r.$1).color, borderRadius: BorderRadius.circular(4)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(visualFor(r.$1).label, style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                  Text(tr('${r.$3} files'), style: const TextStyle(color: ClayColors.textSecondary, fontSize: 12.5)),
                  const SizedBox(width: 14),
                  SizedBox(
                    width: 72,
                    child: Text(
                      formatBytes(r.$2),
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Recents extends StatelessWidget {
  const _Recents({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final items = <FileItem>[];
    for (final path in state.recents) {
      if (items.length >= 6) break;
      final f = File(path);
      if (!f.existsSync()) continue;
      final st = f.statSync();
      items.add(FileItem(path: path, isDir: false, size: st.size, modified: st.modified));
    }
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionLabel(
          tr('Recently opened'),
          trailing: TextButton(onPressed: state.clearRecents, child: Text(tr('Clear'))),
        ),
        for (final it in items)
          FileListTile(
            item: it,
            subtitle: it.parent,
            onTap: () => FileActions.open(context, it),
            onMore: () => FileActions.showItemMenu(context, it),
          ),
      ],
    );
  }
}

String _greeting() {
  final h = DateTime.now().hour;
  if (h < 5) return tr('Good night');
  if (h < 12) return tr('Good morning');
  if (h < 17) return tr('Good afternoon');
  return tr('Good evening');
}

/// The colourful card at the top of Home: greeting, search, and how full
/// the phone is (ring plus a bar of what is using the space).
class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.state, required this.primary, required this.onSearch});
  final AppState state;
  final StorageVolume? primary;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final v = primary;
    final known = v != null && v.total > 0;
    final pct = known ? v.usedFraction : 0.0;
    final cats = state.categories;
    return ClipRRect(
      borderRadius: BorderRadius.circular(30),
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF8160F2), Color(0xFF5D3BD7), Color(0xFF4327AE)],
          ),
        ),
        child: Stack(
          children: [
            // Soft decorative bubbles.
            Positioned(right: -40, top: -50, child: _bubble(170, 0.10)),
            Positioned(right: 60, top: 70, child: _bubble(46, 0.08)),
            Positioned(left: -30, bottom: -60, child: _bubble(150, 0.07)),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _greeting(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    tr('All your files'),
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.78), fontSize: 14),
                  ),
                  const SizedBox(height: 16),
                  Semantics(
                    button: true,
                    label: tr('Search files'),
                    child: Material(
                      color: Colors.white.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(18),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: onSearch,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                          child: Row(
                            children: [
                              const Icon(Icons.search_rounded, color: Colors.white),
                              const SizedBox(width: 12),
                              Text(
                                tr('Search files and folders'),
                                style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 15),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (v != null) ...[
                    const SizedBox(height: 18),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => state.openInBrowser(v.path),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 96,
                            height: 96,
                            child: TweenAnimationBuilder<double>(
                              tween: Tween(begin: 0, end: pct),
                              duration: const Duration(milliseconds: 900),
                              curve: Curves.easeOutCubic,
                              builder: (_, t, _) => CustomPaint(
                                painter: _HeroRingPainter(t, pct > 0.9),
                                child: Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        known ? tr('${(t * 100).round()}%') : '–',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w800,
                                          fontSize: 22,
                                        ),
                                      ),
                                      Text(
                                        tr('used'),
                                        style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 11.5),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 18),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(volumeIcon(v), size: 15, color: Colors.white.withValues(alpha: 0.8)),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        tr(v.name),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 13),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  known ? tr('${formatBytes(v.free)} free') : tr('Phone storage'),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 24,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.4,
                                  ),
                                ),
                                if (known)
                                  Text(
                                    tr('${formatBytes(v.used)} of ${formatBytes(v.total)} used'),
                                    style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 13),
                                  ),
                                if (known && pct > 0.85) ...[
                                  const SizedBox(height: 10),
                                  Material(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(14),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(14),
                                      onTap: () =>
                                          Navigator.of(context)
                                              .push(MaterialPageRoute(builder: (_) => const CleanerScreen())),
                                      child: Padding(
                                        padding: EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.auto_awesome_rounded, size: 16, color: ClayColors.primary),
                                            SizedBox(width: 6),
                                            Text(
                                              tr('Free up space'),
                                              style: TextStyle(
                                                color: ClayColors.primary,
                                                fontWeight: FontWeight.w800,
                                                fontSize: 13,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (cats != null && known) ...[
                    const SizedBox(height: 18),
                    _SpaceBar(categories: cats, total: v.total, used: v.used),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bubble(double size, double alpha) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: Colors.white.withValues(alpha: alpha),
    ),
  );
}

class _HeroRingPainter extends CustomPainter {
  _HeroRingPainter(this.value, this.warn);
  final double value;
  final bool warn;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 10.0;
    final rect = Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke, size.height - stroke);
    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.18)
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );
    canvas.drawArc(
      rect,
      -math.pi / 2,
      math.pi * 2 * value.clamp(0.0, 1.0),
      false,
      Paint()
        ..shader = SweepGradient(
          startAngle: -math.pi / 2,
          endAngle: math.pi * 1.5,
          colors: warn ? const [Color(0xFFFFD27A), Color(0xFFFF8FA3)] : const [Colors.white, Color(0xFFD9CCFF)],
          transform: const GradientRotation(-math.pi / 2),
        ).createShader(rect)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = stroke,
    );
  }

  @override
  bool shouldRepaint(_HeroRingPainter old) => old.value != value || old.warn != warn;
}

/// A slim bar showing how much space each kind of file takes.
class _SpaceBar extends StatelessWidget {
  const _SpaceBar({required this.categories, required this.total, required this.used});
  final Map<FileKind, List<FileItem>> categories;
  final int total;
  final int used;

  @override
  Widget build(BuildContext context) {
    const kinds = [FileKind.video, FileKind.image, FileKind.audio, FileKind.document, FileKind.apk, FileKind.archive];
    final sizes = {for (final k in kinds) k: (categories[k] ?? const <FileItem>[]).fold<int>(0, (a, f) => a + f.size)};
    final known = sizes.values.fold<int>(0, (a, b) => a + b);
    if (known == 0 || total <= 0) return const SizedBox.shrink();
    final shown = kinds.where((k) => sizes[k]! > 0).toList()..sort((a, b) => sizes[b]!.compareTo(sizes[a]!));
    // Space Android reports as used that is not in the file types above
    // (apps, system, other files). Without it the bar looks emptier than the ring.
    final usedNow = used.clamp(known, total);
    final other = usedNow - known;
    final free = total - usedNow;
    int flex(int bytes) => (bytes * 10000 / total).round().clamp(1, 10000);
    const otherColor = Color(0xFFB9AEE8);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Container(
            height: 10,
            color: Colors.white.withValues(alpha: 0.16),
            child: Row(
              children: [
                for (final k in shown)
                  Expanded(
                    flex: flex(sizes[k]!),
                    child: Container(color: Color.lerp(visualFor(k).color, Colors.white, 0.25)),
                  ),
                if (other > 0)
                  Expanded(
                    flex: flex(other),
                    child: Container(color: otherColor),
                  ),
                if (free > 0) Expanded(flex: flex(free), child: const SizedBox.expand()),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 14,
          runSpacing: 6,
          children: [
            for (final k in shown.take(3))
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: Color.lerp(visualFor(k).color, Colors.white, 0.25),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    tr('${visualFor(k).label} ${formatBytes(sizes[k]!)}'),
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            if (other > 0)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: const BoxDecoration(color: otherColor, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    tr('Apps & other ${formatBytes(other)}'),
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

/// Teal card for a USB drive the app opens itself (e.g. an NTFS SSD).
class _DriveHeroCard extends StatelessWidget {
  const _DriveHeroCard({required this.name, required this.onTap, this.onHelp, this.total, this.free});
  final String name;
  final int? total;
  final int? free;
  final VoidCallback onTap;
  final VoidCallback? onHelp;

  @override
  Widget build(BuildContext context) {
    final t = total, f = free;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(26),
        onTap: onTap,
        onLongPress: onHelp,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF35B8A6), Color(0xFF1F8A8F)],
            ),
            boxShadow: [
              BoxShadow(color: ClayColors.teal.withValues(alpha: 0.3), blurRadius: 18, offset: const Offset(0, 8)),
            ],
          ),
          padding: const EdgeInsets.fromLTRB(16, 16, 14, 16),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(Icons.usb_rounded, color: Colors.white, size: 28),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 17),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      t != null && t > 0 && f != null
                          ? 'NTFS · ${tr('${formatBytes(f)} free')}'
                          : tr('NTFS · Tap to open'),
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 12.5),
                    ),
                    if (t != null && t > 0 && f != null) ...[
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: ((t - f) / t).clamp(0.0, 1.0)),
                          duration: const Duration(milliseconds: 900),
                          curve: Curves.easeOutCubic,
                          builder: (_, v, _) => LinearProgressIndicator(
                            value: v,
                            minHeight: 5,
                            backgroundColor: Colors.white.withValues(alpha: 0.22),
                            valueColor: const AlwaysStoppedAnimation(Colors.white),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        tr('${formatBytes(t - f)} of ${formatBytes(t)} used'),
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 11),
                      ),
                    ],
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
                child: Text(
                  tr('Open'),
                  style: TextStyle(color: Color(0xFF1F8A8F), fontWeight: FontWeight.w800, fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shrinks a little while pressed, with a light tap feel.
class _PressScale extends StatefulWidget {
  const _PressScale({required this.child, required this.onTap});
  final Widget child;
  final VoidCallback onTap;

  @override
  State<_PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<_PressScale> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: () {
        HapticFeedback.selectionClick();
        widget.onTap();
      },
      child: AnimatedScale(
        scale: _down ? 0.95 : 1,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

import 'package:flutter/services.dart';

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../models/file_item.dart';
import '../theme/clay_theme.dart';
import '../utils/format.dart';
import 'clay.dart';

/// Icon badge, or a rounded thumbnail for images.
class FileThumb extends StatelessWidget {
  const FileThumb({super.key, required this.item, this.size = 48, this.preview = true});

  final FileItem item;
  final double size;

  /// Load an image thumbnail from disk. Off for remote (network) items.
  final bool preview;

  @override
  Widget build(BuildContext context) {
    if (preview && item.kind == FileKind.image && item.ext != 'svg') {
      return ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.3),
        child: Image.file(
          File(item.path),
          width: size,
          height: size,
          fit: BoxFit.cover,
          cacheWidth: (size * 2.5).round(),
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => KindIcon(kind: item.kind, size: size),
        ),
      );
    }
    return KindIcon(kind: item.kind, size: size, ext: item.isDir ? null : item.ext);
  }
}

String subtitleFor(FileItem item) {
  if (item.isDir) {
    final c = item.childCount;
    final count = c == null ? '' : '$c item${c == 1 ? '' : 's'} · ';
    return '$count${formatRelative(item.modified)}';
  }
  return '${formatBytes(item.size)} · ${formatRelative(item.modified)}';
}

class FileListTile extends StatelessWidget {
  const FileListTile({
    super.key,
    required this.item,
    required this.onTap,
    this.onLongPress,
    this.onMore,
    this.selected = false,
    this.selectionMode = false,
    this.subtitle,
    this.preview = true,
    this.onSelect,
  });

  /// In selection mode, tapping the round tick calls this (so a folder row
  /// can open on tap and still be ticked).
  final VoidCallback? onSelect;
  final bool preview;
  final FileItem item;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMore;
  final bool selected;
  final bool selectionMode;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? ClayColors.primarySoft : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 9, 2, 9),
            child: Row(
              children: [
                FileThumb(item: item, size: 44, preview: preview),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                          color: item.isHidden ? ClayColors.textSecondary : ClayColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle ?? subtitleFor(item),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: ClayColors.textMuted, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
                if (selectionMode)
                  InkResponse(
                    onTap: onSelect == null
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            onSelect!();
                          },
                    radius: 24,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: _SelectDot(selected: selected),
                    ),
                  )
                else if (onMore != null)
                  IconButton(
                    onPressed: onMore,
                    tooltip: "More options",
                    icon: const Icon(Icons.more_vert_rounded, color: ClayColors.textMuted),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class FileGridTile extends StatelessWidget {
  const FileGridTile({
    super.key,
    required this.item,
    required this.onTap,
    this.onLongPress,
    this.selected = false,
    this.selectionMode = false,
  });

  final FileItem item;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final bool selectionMode;

  @override
  Widget build(BuildContext context) {
    final c = item.childCount;
    final meta = item.isDir
        ? (c == null
              ? 'Folder'
              : c == 0
              ? 'Empty'
              : '$c item${c == 1 ? '' : 's'}')
        : formatBytes(item.size);
    final isPhoto = item.kind == FileKind.image && item.ext != 'svg';
    return ClayButton(
      onTap: onTap,
      onLongPress: onLongPress,
      radius: 22,
      depth: 0.4,
      color: selected ? ClayColors.primarySoft : ClayColors.surface,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    if (isPhoto) {
                      return ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Image.file(
                          File(item.path),
                          fit: BoxFit.cover,
                          cacheWidth: (box.maxWidth * 2.5).round(),
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => Center(child: KindIcon(kind: item.kind, size: 56)),
                        ),
                      );
                    }
                    final side = (box.biggest.shortestSide * 0.86).clamp(40.0, 84.0);
                    return Center(
                      child: KindIcon(kind: item.kind, size: side, ext: item.isDir ? null : item.ext, showExt: true),
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 34,
                child: Text(
                  item.name,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5, height: 1.25),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                meta,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: ClayColors.textMuted, fontSize: 11),
              ),
            ],
          ),
          if (selectionMode) Positioned(top: 2, right: 2, child: _SelectDot(selected: selected)),
        ],
      ),
    );
  }
}

class _SelectDot extends StatelessWidget {
  const _SelectDot({required this.selected});
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? ClayColors.primary : ClayColors.background,
        border: Border.all(color: selected ? ClayColors.primary : ClayColors.textMuted, width: 2),
      ),
      child: selected ? const Icon(Icons.check_rounded, size: 16, color: Colors.white) : null,
    );
  }
}

/// List or grid of files with selection support.
class FileCollection extends StatelessWidget {
  const FileCollection({
    super.key,
    required this.items,
    required this.grid,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    this.onMore,
    this.padding = const EdgeInsets.fromLTRB(10, 4, 10, 120),
    this.subtitleBuilder,
    this.controller,
    this.onSwipeDelete,
    this.onSwipeSelect,
  });

  /// Swipe a row left to delete it, right to select it (list view only).
  final void Function(FileItem)? onSwipeDelete;
  final void Function(FileItem)? onSwipeSelect;
  final List<FileItem> items;
  final bool grid;
  final Set<String> selected;
  final void Function(FileItem) onTap;
  final void Function(FileItem) onLongPress;
  final void Function(FileItem)? onMore;
  final EdgeInsets padding;
  final String Function(FileItem)? subtitleBuilder;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final selectionMode = selected.isNotEmpty;
    if (grid) {
      return GridView.builder(
        controller: controller,
        padding: padding,
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 128,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 0.8,
        ),
        itemCount: items.length,
        itemBuilder: (_, i) {
          final it = items[i];
          return FileGridTile(
            key: ValueKey(it.path),
            item: it,
            selected: selected.contains(it.path),
            selectionMode: selectionMode,
            onTap: () => onTap(it),
            onLongPress: () => onLongPress(it),
          );
        },
      );
    }
    return ListView.builder(
      controller: controller,
      padding: padding,
      itemCount: items.length,
      itemBuilder: (_, i) {
        final it = items[i];
        final tile = FileListTile(
          item: it,
          selected: selected.contains(it.path),
          selectionMode: selectionMode,
          subtitle: subtitleBuilder?.call(it),
          onTap: () => onTap(it),
          onLongPress: () => onLongPress(it),
          onMore: onMore == null ? null : () => onMore!(it),
        );
        if (onSwipeDelete == null && onSwipeSelect == null) {
          return KeyedSubtree(key: ValueKey(it.path), child: tile);
        }
        return SwipeActionRow(
          key: ValueKey(it.path),
          onSwipeLeft: onSwipeDelete == null ? null : () => onSwipeDelete!(it),
          onSwipeRight: onSwipeSelect == null ? null : () => onSwipeSelect!(it),
          rightLabel: selected.contains(it.path) ? 'Unselect' : 'Select',
          child: tile,
        );
      },
    );
  }
}

/// Friendly placeholder for empty folders / no results.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.message, this.action});

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClayIconBadge(icon: icon, color: ClayColors.primary, size: 96, iconSize: 44),
            const SizedBox(height: 22),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            if (message != null) ...[
              const SizedBox(height: 6),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: ClayColors.textSecondary),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 20), action!],
          ],
        ),
      ),
    );
  }
}

/// A row that can be swiped sideways: left for [onSwipeLeft] (delete),
/// right for [onSwipeRight] (select). Past the trigger point the phone
/// gives a small buzz; letting go there runs the action and the row springs back.
class SwipeActionRow extends StatefulWidget {
  const SwipeActionRow({
    super.key,
    required this.child,
    this.onSwipeLeft,
    this.onSwipeRight,
    this.leftLabel = 'Delete',
    this.rightLabel = 'Select',
  });

  final Widget child;
  final VoidCallback? onSwipeLeft;
  final VoidCallback? onSwipeRight;
  final String leftLabel;
  final String rightLabel;

  @override
  State<SwipeActionRow> createState() => _SwipeActionRowState();
}

class _SwipeActionRowState extends State<SwipeActionRow> with SingleTickerProviderStateMixin {
  double _dx = 0;
  double _from = 0;
  bool _armed = false;
  double _width = 360;
  late final AnimationController _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 260))
    ..addListener(() {
      setState(() => _dx = _from * (1 - Curves.easeOutBack.transform(_back.value).clamp(0.0, 1.08)));
    });

  double get _trigger => _width * 0.26;

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  void _update(DragUpdateDetails d) {
    _back.stop();
    var next = _dx + d.delta.dx;
    if (widget.onSwipeLeft == null && next < 0) next = 0;
    if (widget.onSwipeRight == null && next > 0) next = 0;
    // Resist more the further it goes.
    final limit = _width * 0.55;
    next = next.clamp(-limit, limit);
    final armed = next.abs() >= _trigger;
    if (armed != _armed) {
      _armed = armed;
      HapticFeedback.mediumImpact();
    }
    setState(() => _dx = next);
  }

  void _end(DragEndDetails d) {
    final fling = d.primaryVelocity ?? 0;
    final goLeft = _dx <= -_trigger || (fling < -1400 && _dx < -24);
    final goRight = _dx >= _trigger || (fling > 1400 && _dx > 24);
    _from = _dx;
    _armed = false;
    _back.forward(from: 0);
    if (goLeft && widget.onSwipeLeft != null) {
      widget.onSwipeLeft!();
    } else if (goRight && widget.onSwipeRight != null) {
      widget.onSwipeRight!();
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        _width = c.maxWidth;
        final progress = (_dx.abs() / _trigger).clamp(0.0, 1.0);
        final left = _dx < 0;
        final color = left ? ClayColors.danger : ClayColors.teal;
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragUpdate: _update,
          onHorizontalDragEnd: _end,
          onHorizontalDragCancel: () {
            _from = _dx;
            _armed = false;
            _back.forward(from: 0);
          },
          child: Stack(
            children: [
              if (_dx != 0)
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Color.lerp(color.withValues(alpha: 0.12), color, progress >= 1 ? 1 : progress * 0.35),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Align(
                        alignment: left ? Alignment.centerRight : Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 22),
                          child: Transform.scale(
                            scale: 0.8 + 0.25 * progress,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  left ? Icons.delete_rounded : Icons.check_circle_rounded,
                                  color: progress >= 1 ? Colors.white : color,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  left ? widget.leftLabel : widget.rightLabel,
                                  style: TextStyle(
                                    color: progress >= 1 ? Colors.white : color,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              Transform.translate(offset: Offset(_dx, 0), child: widget.child),
            ],
          ),
        );
      },
    );
  }
}

/// Shimmering placeholder rows shown while a folder loads.
class SkeletonList extends StatefulWidget {
  const SkeletonList({super.key, this.rows = 9});
  final int rows;

  @override
  State<SkeletonList> createState() => _SkeletonListState();
}

class _SkeletonListState extends State<SkeletonList> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300))
    ..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget bar(double w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(color: ClayColors.line, borderRadius: BorderRadius.circular(8)),
    );
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) => ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (r) => LinearGradient(
          begin: Alignment(-1.6 + 3.2 * _c.value, -0.2),
          end: Alignment(-0.6 + 3.2 * _c.value, 0.2),
          colors: const [ClayColors.line, Color(0xFFF7F5FB), ClayColors.line],
        ).createShader(r),
        child: child,
      ),
      child: ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
        itemCount: widget.rows,
        itemBuilder: (_, i) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: ClayColors.line, borderRadius: BorderRadius.circular(14)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [bar(i.isEven ? 180 : 130, 13), const SizedBox(height: 8), bar(i % 3 == 0 ? 90 : 120, 10)],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Colourful icon for a kind of file: a drawn two-tone folder for folders,
/// a gradient tile with a white glyph (and the extension, when there is
/// room) for everything else.
class KindIcon extends StatelessWidget {
  const KindIcon({super.key, required this.kind, this.size = 44, this.ext, this.showExt = false});

  final FileKind kind;
  final double size;
  final String? ext;

  /// Show the extension under the glyph (big icons only).
  final bool showExt;

  @override
  Widget build(BuildContext context) {
    final v = visualFor(kind);
    if (kind == FileKind.folder) {
      return SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: _FolderPainter(v.color)),
      );
    }
    final light = Color.lerp(v.color, Colors.white, 0.28)!;
    final dark = Color.lerp(v.color, Colors.black, 0.12)!;
    final label = (ext ?? '').toUpperCase();
    final withLabel = showExt && label.isNotEmpty && label.length <= 5 && size >= 54;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.3),
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [light, dark]),
        boxShadow: [
          BoxShadow(color: v.color.withValues(alpha: 0.28), blurRadius: size * 0.22, offset: Offset(0, size * 0.08)),
        ],
      ),
      child: Stack(
        children: [
          // Soft gloss on the top-left (big icons only).
          if (size >= 54)
            Positioned(
              left: size * 0.08,
              top: size * 0.06,
              child: Container(
                width: size * 0.5,
                height: size * 0.22,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(size),
                ),
              ),
            ),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(v.icon, color: Colors.white, size: size * (withLabel ? 0.42 : 0.5)),
                if (withLabel) ...[
                  SizedBox(height: size * 0.04),
                  Container(
                    padding: EdgeInsets.symmetric(horizontal: size * 0.08, vertical: size * 0.015),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.24),
                      borderRadius: BorderRadius.circular(size),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: size * 0.13,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FolderPainter extends CustomPainter {
  _FolderPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    final back = Color.lerp(color, Colors.black, 0.18)!;
    final front1 = Color.lerp(color, Colors.white, 0.32)!;
    final front2 = color;
    final r = w * 0.1;

    // Shadow
    final shadow = Paint()
      ..color = color.withValues(alpha: 0.3)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, w * 0.06);
    canvas.drawRRect(RRect.fromLTRBR(w * 0.1, h * 0.3, w * 0.9, h * 0.92, Radius.circular(r)), shadow);

    // Back panel with the tab.
    final backPath = Path()
      ..moveTo(w * 0.06 + r, h * 0.16)
      ..lineTo(w * 0.38, h * 0.16)
      ..quadraticBezierTo(w * 0.43, h * 0.16, w * 0.46, h * 0.21)
      ..lineTo(w * 0.5, h * 0.26)
      ..lineTo(w * 0.94 - r, h * 0.26)
      ..quadraticBezierTo(w * 0.94, h * 0.26, w * 0.94, h * 0.26 + r)
      ..lineTo(w * 0.94, h * 0.8)
      ..lineTo(w * 0.06, h * 0.8)
      ..lineTo(w * 0.06, h * 0.16 + r)
      ..quadraticBezierTo(w * 0.06, h * 0.16, w * 0.06 + r, h * 0.16)
      ..close();
    canvas.drawPath(backPath, Paint()..color = back);

    // A sheet of paper peeking out.
    canvas.drawRRect(
      RRect.fromLTRBR(w * 0.14, h * 0.3, w * 0.86, h * 0.7, Radius.circular(r * 0.6)),
      Paint()..color = Colors.white.withValues(alpha: 0.92),
    );

    // Front panel.
    final front = RRect.fromLTRBR(w * 0.06, h * 0.38, w * 0.94, h * 0.86, Radius.circular(r));
    canvas.drawRRect(
      front,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [front1, front2],
        ).createShader(front.outerRect),
    );
    // Highlight line on the front lip.
    canvas.drawRRect(
      RRect.fromLTRBR(w * 0.06, h * 0.38, w * 0.94, h * 0.43, Radius.circular(r)),
      Paint()..color = Colors.white.withValues(alpha: 0.22),
    );
  }

  @override
  bool shouldRepaint(_FolderPainter old) => old.color != color;
}

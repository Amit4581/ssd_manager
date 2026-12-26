import 'package:material_ui/material_ui.dart';

import '../theme/clay_theme.dart';

/// A soft, puffy "clay" surface: an outer drop shadow plus two inset
/// shadows (light highlight top-left, tinted shade bottom-right).
class ClayContainer extends StatelessWidget {
  const ClayContainer({
    super.key,
    this.child,
    this.color = ClayColors.surface,
    this.radius = 26,
    this.depth = 1.0,
    this.emboss = false,
    this.padding,
    this.margin,
    this.width,
    this.height,
    this.borderRadius,
  });

  final Widget? child;
  final Color color;
  final double radius;

  /// 0 = flat, 1 = default puffiness.
  final double depth;

  /// When true the surface looks pressed in (no drop shadow, stronger inset).
  final bool emboss;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double? width;
  final double? height;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    final br = borderRadius ?? BorderRadius.circular(radius);
    final d = depth.clamp(0.0, 2.0);
    final isLightSurface = color.computeLuminance() > 0.5;
    final shade = Color.lerp(color, const Color(0xFF1E0F66), isLightSurface ? 0.18 : 0.35)!;
    final highlight = Color.lerp(color, Colors.white, isLightSurface ? 0.9 : 0.35)!;

    final outer = emboss
        ? <BoxShadow>[]
        : <BoxShadow>[
            BoxShadow(
              color: ClayColors.shadowFor(color).withValues(alpha: (isLightSurface ? 0.13 : 0.34) * d),
              offset: Offset(3 * d, 8 * d),
              blurRadius: 18 * d,
              spreadRadius: -2,
            ),
            BoxShadow(
              color: Colors.white.withValues(alpha: 0.75 * d),
              offset: Offset(-5 * d, -5 * d),
              blurRadius: 14 * d,
              spreadRadius: -2,
            ),
          ];

    final inner = <_InsetShadow>[
      _InsetShadow(
        color: highlight.withValues(alpha: emboss ? 0.30 : 0.65),
        offset: emboss ? Offset(-4 * d, -4 * d) : Offset(5 * d, 5 * d),
        blur: 8 * d + 1,
      ),
      _InsetShadow(
        color: shade.withValues(alpha: emboss ? 0.40 : 0.16),
        offset: emboss ? Offset(5 * d, 5 * d) : Offset(-6 * d, -6 * d),
        blur: 10 * d + 1,
      ),
    ];

    return Container(
      width: width,
      height: height,
      margin: margin,
      decoration: BoxDecoration(color: color, borderRadius: br, boxShadow: outer),
      child: CustomPaint(
        foregroundPainter: d == 0 ? null : _InsetShadowPainter(br, inner),
        child: ClipRRect(
          borderRadius: br,
          child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
        ),
      ),
    );
  }
}

class _InsetShadow {
  const _InsetShadow({required this.color, required this.offset, required this.blur});
  final Color color;
  final Offset offset;
  final double blur;
}

class _InsetShadowPainter extends CustomPainter {
  _InsetShadowPainter(this.radius, this.shadows);

  final BorderRadius radius;
  final List<_InsetShadow> shadows;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = radius.toRRect(rect);
    canvas.save();
    canvas.clipRRect(rrect);
    for (final s in shadows) {
      final paint = Paint()
        ..color = s.color
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, s.blur * 0.57735 + 0.5);
      // Paint everything outside the (shifted) shape; the clip keeps only
      // the blurred rim that falls inside the real shape.
      final path = Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(rect.inflate(s.blur * 3 + s.offset.distance))
        ..addRRect(rrect.shift(s.offset));
      canvas.drawPath(path, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _InsetShadowPainter old) =>
      old.radius != radius || old.shadows.length != shadows.length || !_sameShadows(old.shadows, shadows);

  static bool _sameShadows(List<_InsetShadow> a, List<_InsetShadow> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i].color != b[i].color || a[i].offset != b[i].offset || a[i].blur != b[i].blur) {
        return false;
      }
    }
    return true;
  }
}

/// A clay surface that squishes in when pressed.
class ClayButton extends StatefulWidget {
  const ClayButton({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.color = ClayColors.surface,
    this.radius = 22,
    this.depth = 1.0,
    this.padding = const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    this.margin,
    this.width,
    this.height,
    this.selected = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color color;
  final double radius;
  final double depth;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final double? width;
  final double? height;

  /// Renders as pressed-in permanently (e.g. a selected toggle).
  final bool selected;

  @override
  State<ClayButton> createState() => _ClayButtonState();
}

class _ClayButtonState extends State<ClayButton> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    final pressed = _down || widget.selected;
    return Padding(
      padding: widget.margin ?? EdgeInsets.zero,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => _set(true) : null,
        onTapUp: enabled ? (_) => _set(false) : null,
        onTapCancel: enabled ? () => _set(false) : null,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress == null
            ? null
            : () {
                _set(false);
                widget.onLongPress!();
              },
        child: AnimatedScale(
          scale: _down ? 0.965 : 1,
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOut,
          child: Opacity(
            opacity: enabled ? 1 : 0.55,
            child: ClayContainer(
              color: widget.color,
              radius: widget.radius,
              depth: widget.depth,
              emboss: pressed,
              width: widget.width,
              height: widget.height,
              padding: widget.padding,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Round/rounded clay icon button.
class ClayIconButton extends StatelessWidget {
  const ClayIconButton({
    super.key,
    required this.icon,
    this.onTap,
    this.color = ClayColors.surface,
    this.iconColor,
    this.size = 46,
    this.iconSize = 22,
    this.tooltip,
    this.selected = false,
    this.radius,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final Color color;
  final Color? iconColor;
  final double size;
  final double iconSize;
  final String? tooltip;
  final bool selected;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final fg = iconColor ?? (color.computeLuminance() > 0.5 ? ClayColors.primary : Colors.white);
    final button = ClayButton(
      onTap: onTap,
      color: color,
      radius: radius ?? size * 0.36,
      depth: 0.75,
      width: size,
      height: size,
      padding: EdgeInsets.zero,
      selected: selected,
      child: Center(
        child: Icon(icon, color: fg, size: iconSize),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

/// Primary call-to-action button in the brand colour.
class ClayPrimaryButton extends StatelessWidget {
  const ClayPrimaryButton({
    super.key,
    required this.label,
    this.icon,
    this.onTap,
    this.color = ClayColors.primary,
    this.expand = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final Color color;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final fg = color.computeLuminance() > 0.5 ? ClayColors.primary : Colors.white;
    return ClayButton(
      onTap: onTap,
      color: color,
      radius: 20,
      width: expand ? double.infinity : null,
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 15),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null) ...[Icon(icon, color: fg, size: 20), const SizedBox(width: 10)],
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 15),
            ),
          ),
        ],
      ),
    );
  }
}

/// Rounded square holding an icon. Tinted (soft background, coloured
/// glyph) by default; [solid] gives a filled clay blob for emphasis.
class ClayIconBadge extends StatelessWidget {
  const ClayIconBadge({
    super.key,
    required this.icon,
    required this.color,
    this.size = 46,
    this.iconSize,
    this.solid = false,
  });

  final IconData icon;
  final Color color;
  final double size;
  final double? iconSize;
  final bool solid;

  @override
  Widget build(BuildContext context) {
    final glyph = Icon(icon, color: solid ? Colors.white : color, size: iconSize ?? size * 0.5);
    if (solid) {
      return ClayContainer(
        color: color,
        width: size,
        height: size,
        radius: size * 0.32,
        depth: 0.5,
        child: Center(child: glyph),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(size * 0.3)),
      child: Center(child: glyph),
    );
  }
}

/// Soft clay progress bar.
class ClayProgressBar extends StatelessWidget {
  const ClayProgressBar({
    super.key,
    required this.value,
    this.height = 14,
    this.color = ClayColors.primary,
    this.trackColor = ClayColors.background,
  });

  final double value;
  final double height;
  final Color color;
  final Color trackColor;

  @override
  Widget build(BuildContext context) {
    return ClayContainer(
      height: height,
      radius: height / 2,
      color: trackColor,
      emboss: true,
      depth: 0.6,
      child: LayoutBuilder(
        builder: (context, c) {
          final w = (c.maxWidth * value.clamp(0.0, 1.0));
          return Align(
            alignment: Alignment.centerLeft,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 500),
              curve: Curves.easeOutCubic,
              width: w < height && w > 0 ? height : w,
              height: height,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(height / 2),
                gradient: LinearGradient(colors: [Color.lerp(color, Colors.white, 0.25)!, color]),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Section title used across screens.
class ClaySectionTitle extends StatelessWidget {
  const ClaySectionTitle(this.title, {super.key, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 26, 2, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: ClayColors.textPrimary),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Bottom sheet wrapper with a clay surface.
Future<T?> showClaySheet<T>(BuildContext context, {required WidgetBuilder builder}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: ClayContainer(
        margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
        radius: 30,
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 44,
              height: 5,
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(color: ClayColors.primarySoft, borderRadius: BorderRadius.circular(3)),
            ),
            Flexible(child: builder(ctx)),
          ],
        ),
      ),
    ),
  );
}

/// One row inside a clay bottom-sheet menu.
class ClaySheetAction extends StatelessWidget {
  const ClaySheetAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color = ClayColors.primary,
    this.subtitle,
  });

  final IconData icon;
  final String label;
  final String? subtitle;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Row(
          children: [
            ClayIconBadge(icon: icon, color: color, size: 40),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                  if (subtitle != null)
                    Text(subtitle!, style: const TextStyle(color: ClayColors.textSecondary, fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Gradient rounded-square icon with a white glyph (the app's colourful icon style).
class GradientBadge extends StatelessWidget {
  const GradientBadge({super.key, required this.icon, required this.color, this.size = 48});

  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.32),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.lerp(color, Colors.white, 0.28)!, Color.lerp(color, Colors.black, 0.1)!],
        ),
        boxShadow: [
          BoxShadow(color: color.withValues(alpha: 0.3), blurRadius: size * 0.24, offset: Offset(0, size * 0.1)),
        ],
      ),
      child: Icon(icon, color: Colors.white, size: size * 0.48),
    );
  }
}

/// Soft coloured glows behind the main tabs, so pages don't look flat.
class GlowBackground extends StatelessWidget {
  const GlowBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    Widget glow(Color c, double size, double alpha) => IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              c.withValues(alpha: alpha),
              c.withValues(alpha: 0),
            ],
          ),
        ),
      ),
    );
    return Stack(
      children: [
        const Positioned.fill(child: ColoredBox(color: ClayColors.background)),
        Positioned(left: -140, top: -120, child: glow(ClayColors.primary, 420, 0.16)),
        Positioned(right: -160, top: 260, child: glow(ClayColors.pink, 380, 0.12)),
        Positioned(left: -120, bottom: 120, child: glow(ClayColors.teal, 360, 0.10)),
        Positioned(right: -100, bottom: -80, child: glow(ClayColors.blue, 300, 0.10)),
        Positioned.fill(child: child),
      ],
    );
  }
}

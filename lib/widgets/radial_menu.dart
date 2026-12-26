import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';

import '../theme/clay_theme.dart';

/// Remembers where the last finger went down, so a long-press menu can open
/// right under it. Fed by a [Listener] around the whole app.
class PointerTracker {
  PointerTracker._();
  static Offset last = Offset.zero;

  static Widget wrap(Widget child) =>
      Listener(behavior: HitTestBehavior.translucent, onPointerDown: (e) => last = e.position, child: child);
}

class RadialAction {
  const RadialAction({required this.icon, required this.label, required this.onTap, this.color = ClayColors.primary});

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
}

/// Shows round action buttons fanned out in a half circle around [anchor]
/// (defaults to the last touch point). The centre shows [center], usually
/// the item's thumbnail; [title] is written above or below the fan.
Future<void> showRadialMenu(
  BuildContext context, {
  required List<RadialAction> actions,
  Widget? center,
  String? title,
  Offset? anchor,
}) {
  HapticFeedback.mediumImpact();
  final at = anchor ?? PointerTracker.last;
  return Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 320),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (ctx, anim, _) => Material(
        type: MaterialType.transparency,
        child: _RadialMenu(anim: anim, anchor: at, actions: actions, center: center, title: title),
      ),
    ),
  );
}

class _RadialMenu extends StatelessWidget {
  const _RadialMenu({required this.anim, required this.anchor, required this.actions, this.center, this.title});

  final Animation<double> anim;
  final Offset anchor;
  final List<RadialAction> actions;
  final Widget? center;
  final String? title;

  static const double _button = 56;
  static const double _labelW = 84;
  // Labels sit outside the ring, this far beyond the button centres.
  static const double _labelGap = 50;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final size = mq.size;
    final n = actions.length;
    // Radius grows with the number of actions so labels never collide.
    final want = (92 + n * 8).clamp(108, 150).toDouble();
    final radius = math.min(want, size.width / 2 - _labelGap - _labelW / 2 - 4);
    final edge = radius + _labelGap + _labelW / 2 + 4;

    // Keep the whole fan (labels included) on screen.
    final cx = edge * 2 >= size.width ? size.width / 2 : anchor.dx.clamp(edge, size.width - edge).toDouble();
    final openUp = anchor.dy > size.height * 0.42;
    final minY = mq.padding.top + (openUp ? radius + _labelGap + 24 : 80);
    final maxY = size.height - mq.padding.bottom - (openUp ? 100 : radius + _labelGap + 30);
    final cy = anchor.dy.clamp(minY, math.max(minY, maxY)).toDouble();

    // Angles: a 180° arc above (or below) the centre, with a little margin.
    const span = math.pi * 0.94;
    final start = openUp ? math.pi + (math.pi - span) / 2 : (math.pi - span) / 2;

    final curve = CurvedAnimation(parent: anim, curve: Curves.easeOutBack, reverseCurve: Curves.easeIn);
    final fade = CurvedAnimation(parent: anim, curve: Curves.easeOut);

    return Stack(
      children: [
        // Soft blurred backdrop; tap anywhere to close.
        Positioned.fill(
          child: GestureDetector(
            onTap: () => Navigator.of(context).pop(),
            child: FadeTransition(
              opacity: fade,
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                child: Container(color: const Color(0x40201A33)),
              ),
            ),
          ),
        ),
        // Faint arc behind the buttons, which makes the half circle readable.
        Positioned(
          left: cx - radius - 40,
          top: cy - radius - 40,
          width: (radius + 40) * 2,
          height: (radius + 40) * 2,
          child: IgnorePointer(
            child: FadeTransition(
              opacity: fade,
              child: ScaleTransition(
                scale: Tween(begin: 0.6, end: 1.0).animate(curve),
                child: CustomPaint(painter: _ArcPainter(openUp: openUp)),
              ),
            ),
          ),
        ),
        if (title != null)
          Positioned(
            left: 24,
            right: 24,
            top: openUp ? cy + 46 : cy - 82,
            child: FadeTransition(
              opacity: fade,
              child: Text(
                title!,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                  shadows: [Shadow(color: Color(0x66000000), blurRadius: 8)],
                ),
              ),
            ),
          ),
        // Centre: the item itself.
        Positioned(
          left: cx - 30,
          top: cy - 30,
          width: 60,
          height: 60,
          child: ScaleTransition(
            scale: curve,
            child: Container(
              decoration: BoxDecoration(
                color: ClayColors.surface,
                shape: BoxShape.circle,
                boxShadow: const [BoxShadow(color: Color(0x33201A33), blurRadius: 18, offset: Offset(0, 8))],
                border: Border.all(color: Colors.white, width: 3),
              ),
              clipBehavior: Clip.antiAlias,
              child: Center(child: center ?? const Icon(Icons.more_horiz_rounded)),
            ),
          ),
        ),
        for (var i = 0; i < n; i++) _positioned(context, i, n, cx, cy, radius, start, span, openUp),
      ],
    );
  }

  Widget _positioned(
    BuildContext context,
    int i,
    int n,
    double cx,
    double cy,
    double radius,
    double start,
    double span,
    bool openUp,
  ) {
    final t = n == 1 ? 0.5 : i / (n - 1);
    final angle = start + span * t;
    final dx = math.cos(angle) * radius;
    final dy = math.sin(angle) * radius;
    // Stagger: each button starts a little after the previous one.
    final begin = (i / n) * 0.35;
    final a = CurvedAnimation(
      parent: anim,
      curve: Interval(begin, (begin + 0.65).clamp(0, 1), curve: Curves.easeOutBack),
      reverseCurve: Curves.easeIn,
    );
    final action = actions[i];
    final cos = math.cos(angle), sin = math.sin(angle);
    void tap() {
      Navigator.of(context).pop();
      action.onTap();
    }

    return AnimatedBuilder(
      animation: a,
      builder: (_, _) {
        final v = a.value;
        return Stack(
          children: [
            Positioned(
              left: cx + dx * v - _button / 2,
              top: cy + dy * v - _button / 2,
              width: _button,
              height: _button,
              child: Opacity(
                opacity: v.clamp(0, 1),
                child: _RadialButton(action: action, onTap: tap),
              ),
            ),
            Positioned(
              left: cx + cos * (radius + _labelGap) * v - _labelW / 2,
              top: cy + sin * (radius + _labelGap) * v - 12,
              width: _labelW,
              child: Opacity(
                opacity: (v * 1.4 - 0.4).clamp(0, 1),
                child: GestureDetector(onTap: tap, child: _RadialLabel(tr(action.label))),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RadialButton extends StatelessWidget {
  const _RadialButton({required this.action, required this.onTap});
  final RadialAction action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tr(action.label),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color.lerp(action.color, Colors.white, 0.18)!, action.color],
            ),
            border: Border.all(color: Colors.white.withValues(alpha: 0.7), width: 2),
            boxShadow: [
              BoxShadow(color: action.color.withValues(alpha: 0.45), blurRadius: 16, offset: const Offset(0, 7)),
            ],
          ),
          child: Icon(action.icon, color: Colors.white, size: 25),
        ),
      ),
    );
  }
}

class _RadialLabel extends StatelessWidget {
  const _RadialLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(
            color: ClayColors.surface,
            borderRadius: BorderRadius.circular(10),
            boxShadow: const [BoxShadow(color: Color(0x22201A33), blurRadius: 8, offset: Offset(0, 3))],
          ),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ClayColors.textPrimary),
          ),
        ),
      ),
    );
  }
}

class _ArcPainter extends CustomPainter {
  _ArcPainter({required this.openUp});
  final bool openUp;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [Colors.white.withValues(alpha: 0.0), Colors.white.withValues(alpha: 0.55)],
        stops: const [0.45, 1],
      ).createShader(rect);
    canvas.drawArc(rect, openUp ? math.pi : 0, math.pi, true, paint);
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.openUp != openUp;
}

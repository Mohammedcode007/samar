import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/theme.dart';
import 'widgets.dart';

/// Chat bubbles from the store that are drawn, not just colored: a shape (cloud, ticket, leaf,
/// speech tail, royal, pill), a gradient, an edge, and a moving pattern (stars, hearts, stripes,
/// bubbles, waves, shine). The words stay white on them, so their colors are always dark enough.
const bubbleShapes = ['cloud', 'ticket', 'leaf', 'tail', 'royal', 'pill'];

class FancyBubble extends StatefulWidget {
  const FancyBubble({
    super.key,
    required this.render,
    required this.mine,
    required this.child,
  });
  final Json render;

  /// Which side the bubble stands on: the tail and the sharp corner follow it.
  final bool mine;
  final Widget child;

  static bool fits(Json? render) =>
      render != null && bubbleShapes.contains(render['shape']);

  @override
  State<FancyBubble> createState() => _FancyBubbleState();
}

class _FancyBubbleState extends State<FancyBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _t = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  );

  bool get _moves =>
      (widget.render['pattern'] as String? ?? '').isNotEmpty ||
      widget.render['neon'] == true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_moves && !context.still) {
      if (!_t.isAnimating) _t.repeat();
    } else {
      _t.stop();
    }
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shape = widget.render['shape'] as String;
    // Room for the scallops, the notches and the tail, so the words never touch them.
    final pad = switch (shape) {
      'cloud' => const EdgeInsets.fromLTRB(8, 8, 8, 8),
      'ticket' => const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      'tail' => const EdgeInsets.only(bottom: 9),
      'royal' => const EdgeInsets.all(5),
      'pill' => const EdgeInsets.symmetric(horizontal: 6),
      _ => EdgeInsets.zero,
    };
    return RepaintBoundary(
      child: CustomPaint(
        painter: _BubblePainter(
          render: widget.render,
          mine: widget.mine,
          rtl: Directionality.of(context) == TextDirection.rtl,
          t: _t,
        ),
        child: Padding(padding: pad, child: widget.child),
      ),
    );
  }
}

class _BubblePainter extends CustomPainter {
  _BubblePainter({
    required this.render,
    required this.mine,
    required this.rtl,
    required this.t,
  }) : super(repaint: t);
  final Json render;
  final bool mine, rtl;
  final Animation<double> t;

  /// The tail points to the side the bubble stands on.
  bool get _right => mine != rtl;

  Path _shape(Size size) {
    final w = size.width, h = size.height;
    switch (render['shape']) {
      case 'cloud':
        final body = RRect.fromRectAndRadius(
          Rect.fromLTWH(4, 4, w - 8, h - 8),
          const Radius.circular(18),
        );
        var p = Path()..addRRect(body);
        // Scallops along every edge, joined into one outline.
        const r = 7.0;
        final bumps = Path();
        for (var x = 14.0; x < w - 12; x += 15) {
          bumps.addOval(Rect.fromCircle(center: Offset(x, 5), radius: r));
          bumps.addOval(Rect.fromCircle(center: Offset(x, h - 5), radius: r));
        }
        for (var y = 16.0; y < h - 14; y += 15) {
          bumps.addOval(Rect.fromCircle(center: Offset(5, y), radius: r));
          bumps.addOval(Rect.fromCircle(center: Offset(w - 5, y), radius: r));
        }
        p = Path.combine(PathOperation.union, p, bumps);
        return p;
      case 'ticket':
        final rect = Path()
          ..addRRect(
            RRect.fromRectAndRadius(
              Offset.zero & size,
              const Radius.circular(10),
            ),
          );
        final notches = Path();
        const n = 8.0;
        for (final c in [
          Offset.zero,
          Offset(w, 0),
          Offset(0, h),
          Offset(w, h),
          Offset(0, h / 2),
          Offset(w, h / 2),
        ]) {
          notches.addOval(Rect.fromCircle(center: c, radius: n));
        }
        return Path.combine(PathOperation.difference, rect, notches);
      case 'leaf':
        const big = Radius.circular(22), small = Radius.circular(4);
        return Path()..addRRect(
          RRect.fromRectAndCorners(
            Offset.zero & size,
            topLeft: _right ? big : small,
            bottomRight: _right ? big : small,
            topRight: _right ? small : big,
            bottomLeft: _right ? small : big,
          ),
        );
      case 'tail':
        final body = RRect.fromRectAndRadius(
          Rect.fromLTWH(0, 0, w, h - 8),
          const Radius.circular(18),
        );
        final p = Path()..addRRect(body);
        final x = _right ? w - 22 : 22.0;
        final dir = _right ? 1.0 : -1.0;
        final tail = Path()
          ..moveTo(x - 9 * dir, h - 12)
          ..quadraticBezierTo(x + 4 * dir, h - 2, x + 16 * dir, h)
          ..quadraticBezierTo(x + 8 * dir, h - 6, x + 9 * dir, h - 12)
          ..close();
        return Path.combine(PathOperation.union, p, tail);
      case 'royal':
        final cut = math.min(12.0, h / 3);
        return Path()
          ..moveTo(cut, 0)
          ..lineTo(w - cut, 0)
          ..lineTo(w, cut)
          ..lineTo(w, h - cut)
          ..lineTo(w - cut, h)
          ..lineTo(cut, h)
          ..lineTo(0, h - cut)
          ..lineTo(0, cut)
          ..close();
      default: // pill
        return Path()..addRRect(
          RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(h / 2)),
        );
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final colors = colorsOf(render['colors']);
    final fill = colors.isEmpty
        ? [const Color(0xFF2B2F3A), const Color(0xFF1B1E26)]
        : colors.length == 1
        ? [colors.first, colors.first]
        : colors;
    final edge = colorsOf([render['border']]).firstOrNull;
    final path = _shape(size);
    final bounds = Offset.zero & size;
    final v = t.value;

    // Neon: a glow that breathes around the shape.
    if (render['neon'] == true && edge != null) {
      final glow = 6 + 4 * math.sin(v * math.pi * 2);
      canvas.drawPath(
        path,
        Paint()
          ..color = edge.withValues(alpha: .55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, glow),
      );
    }

    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: fill,
        ).createShader(bounds),
    );

    canvas.save();
    canvas.clipPath(path);
    _pattern(canvas, size, v);
    // A soft light on the upper half, so flat colors look like glass.
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, size.height * .5),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: .16),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromLTWH(0, 0, size.width, size.height * .5)),
    );
    canvas.restore();

    if (edge != null) {
      canvas.drawPath(
        path,
        Paint()
          ..color = edge
          ..style = PaintingStyle.stroke
          ..strokeWidth = render['shape'] == 'royal' ? 1.8 : 1.4,
      );
    }
    if (render['shape'] == 'royal')
      _royal(canvas, size, edge ?? const Color(0xFFF3C75A));
  }

  /// A second thin gold line inside and a small diamond on every corner.
  void _royal(Canvas canvas, Size size, Color gold) {
    final w = size.width, h = size.height;
    final inner = Rect.fromLTWH(4, 4, w - 8, h - 8);
    canvas.drawRRect(
      RRect.fromRectAndRadius(inner, const Radius.circular(3)),
      Paint()
        ..color = gold.withValues(alpha: .55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = .8,
    );
    final paint = Paint()..color = gold;
    for (final c in [
      Offset(w / 2, 0),
      Offset(w / 2, h),
      Offset(0, h / 2),
      Offset(w, h / 2),
    ]) {
      final d = Path()
        ..moveTo(c.dx, c.dy - 4)
        ..lineTo(c.dx + 4, c.dy)
        ..lineTo(c.dx, c.dy + 4)
        ..lineTo(c.dx - 4, c.dy)
        ..close();
      canvas.drawPath(d, paint);
    }
  }

  void _pattern(Canvas canvas, Size size, double v) {
    final w = size.width, h = size.height;
    final ink = colorsOf([render['accent']]).firstOrNull ?? Colors.white;
    switch (render['pattern']) {
      case 'stars':
        // Twinkling dots in fixed places, each with its own rhythm.
        final rnd = math.Random(7);
        final paint = Paint();
        for (var i = 0; i < (w * h / 260).clamp(8, 60); i++) {
          final x = rnd.nextDouble() * w, y = rnd.nextDouble() * h;
          final a =
              .25 +
              .75 * (.5 + .5 * math.sin((v + rnd.nextDouble()) * math.pi * 2));
          final r = .6 + rnd.nextDouble() * 1.4;
          canvas.drawCircle(
            Offset(x, y),
            r,
            paint..color = ink.withValues(alpha: a * .9),
          );
        }
      case 'hearts':
        final rnd = math.Random(11);
        final paint = Paint();
        for (var i = 0; i < (w / 22).clamp(3, 12); i++) {
          final x = rnd.nextDouble() * w;
          final speed = .6 + rnd.nextDouble() * .6;
          final y = h + 8 - ((v * speed + rnd.nextDouble()) % 1) * (h + 16);
          final s = 3.5 + rnd.nextDouble() * 3;
          canvas.drawPath(
            _heart(Offset(x, y), s),
            paint..color = ink.withValues(alpha: .22),
          );
        }
      case 'stripes':
        final paint = Paint()
          ..color = ink.withValues(alpha: .12)
          ..strokeWidth = 7;
        const gap = 18.0;
        final shift = v * gap * 2;
        for (var x = -h - gap * 2; x < w + gap; x += gap) {
          canvas.drawLine(
            Offset(x + shift, h + 2),
            Offset(x + shift + h, -2),
            paint,
          );
        }
      case 'bubbles':
        final rnd = math.Random(3);
        final paint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1;
        for (var i = 0; i < (w / 18).clamp(3, 14); i++) {
          final x = rnd.nextDouble() * w;
          final y = h + 6 - ((v + rnd.nextDouble()) % 1) * (h + 12);
          canvas.drawCircle(
            Offset(x + 3 * math.sin((v * 2 + i) * math.pi), y),
            2 + rnd.nextDouble() * 4,
            paint..color = ink.withValues(alpha: .35),
          );
        }
      case 'waves':
        for (var k = 0; k < 2; k++) {
          final p = Path()..moveTo(0, h);
          final base = h * (.62 + k * .16);
          for (var x = 0.0; x <= w; x += 4) {
            p.lineTo(
              x,
              base + 4 * math.sin((x / 26) + (v + k * .3) * math.pi * 2),
            );
          }
          p
            ..lineTo(w, h)
            ..close();
          canvas.drawPath(
            p,
            Paint()..color = ink.withValues(alpha: .10 + k * .05),
          );
        }
      case 'shine':
        // A diagonal light that crosses now and then.
        final x = -60 + ((v * 1.6) % 1.6) * (w + 120);
        canvas.drawRect(
          Rect.fromLTWH(0, 0, w, h),
          Paint()
            ..shader = LinearGradient(
              colors: [
                Colors.white.withValues(alpha: 0),
                Colors.white.withValues(alpha: .28),
                Colors.white.withValues(alpha: 0),
              ],
              stops: const [0, .5, 1],
              transform: const GradientRotation(.5),
            ).createShader(Rect.fromLTWH(x - 30, 0, 60, h)),
        );
    }
  }

  Path _heart(Offset c, double s) => Path()
    ..moveTo(c.dx, c.dy + s * .9)
    ..cubicTo(
      c.dx - s * 1.6,
      c.dy - s * .2,
      c.dx - s * .6,
      c.dy - s * 1.3,
      c.dx,
      c.dy - s * .35,
    )
    ..cubicTo(
      c.dx + s * .6,
      c.dy - s * 1.3,
      c.dx + s * 1.6,
      c.dy - s * .2,
      c.dx,
      c.dy + s * .9,
    )
    ..close();

  @override
  bool shouldRepaint(_BubblePainter old) =>
      old.render != render || old.mine != mine || old.rtl != rtl;
}

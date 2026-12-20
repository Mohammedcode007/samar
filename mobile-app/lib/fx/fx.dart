import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../core/theme.dart';
import 'engine.dart';

/// Puts [FxCanvas] on a Flutter canvas.
class _Brush implements FxCanvas {
  _Brush(this.canvas);
  final Canvas canvas;

  static final _paths = <FxShape, Path>{};
  static final _fill = Paint();
  static final _stroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;
  static Color _color(int rgb, double alpha) => Color.fromRGBO(
    rgb >> 16 & 255,
    rgb >> 8 & 255,
    rgb & 255,
    alpha < 0 ? 0 : math.min(1, alpha),
  );

  static Path _path(FxShape s) => _paths.putIfAbsent(s, () {
    final o = outlines[s]!;
    final p = Path()..moveTo(o[0], o[1]);
    for (var i = 2; i < o.length; i += 6) {
      p.cubicTo(o[i], o[i + 1], o[i + 2], o[i + 3], o[i + 4], o[i + 5]);
    }
    return p..close();
  });

  @override
  void dot(double x, double y, double r, int rgb, double alpha) {
    if (alpha <= 0 || r <= 0) return;
    _fill
      ..shader = null
      ..color = _color(rgb, alpha);
    canvas.drawCircle(Offset(x, y), r, _fill);
  }

  @override
  void glow(double x, double y, double rx, double ry, int rgb, double alpha) {
    if (alpha <= 0 || rx <= 0 || ry <= 0) return;
    final circle = Rect.fromCircle(center: Offset.zero, radius: rx);
    canvas
      ..save()
      ..translate(x, y)
      ..scale(1, ry / rx);
    _fill
      ..color = const Color(0xFFFFFFFF)
      ..shader = RadialGradient(colors: [_color(rgb, alpha), _color(rgb, 0)])
          .createShader(circle);
    canvas
      ..drawRect(circle, _fill)
      ..restore();
  }

  @override
  void line(
    double x1,
    double y1,
    double x2,
    double y2,
    double width,
    int rgb,
    double alpha,
  ) {
    if (alpha <= 0) return;
    _stroke
      ..shader = null
      ..strokeWidth = width
      ..color = _color(rgb, alpha);
    canvas.drawLine(Offset(x1, y1), Offset(x2, y2), _stroke);
  }

  @override
  void shape(
    FxShape shape,
    double x,
    double y,
    double size,
    double angle,
    double flip,
    int rgb,
    double alpha,
  ) {
    if (alpha <= 0 || size <= 0) return;
    _fill
      ..shader = null
      ..color = _color(rgb, alpha);
    canvas
      ..save()
      ..translate(x, y)
      ..rotate(angle)
      ..scale(size * flip, size)
      ..drawPath(_path(shape), _fill)
      ..restore();
  }

  @override
  void ring(
    double x,
    double y,
    double r,
    double width,
    List<int> colors,
    double angle,
    double alpha,
  ) {
    if (alpha <= 0) return;
    final box = Rect.fromCircle(center: Offset(x, y), radius: r + width);
    _stroke
      ..color = const Color(0xFFFFFFFF)
      ..strokeWidth = width
      ..shader = SweepGradient(
        colors: [for (final c in colors) _color(c, alpha)],
        transform: GradientRotation(angle),
      ).createShader(box);
    canvas.drawCircle(Offset(x, y), r, _stroke);
  }

  @override
  void box(
    double x,
    double y,
    double w,
    double h,
    double corner,
    double angle,
    int rgb,
    double alpha,
  ) {
    if (alpha <= 0 || w <= 0 || h <= 0) return;
    _fill
      ..shader = null
      ..color = _color(rgb, alpha);
    final shape = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: w, height: h),
      Radius.circular(math.min(corner, math.min(w, h) / 2)),
    );
    canvas
      ..save()
      ..translate(x, y)
      ..rotate(angle)
      ..drawRRect(shape, _fill)
      ..restore();
  }

  @override
  void poly(List<double> points, int rgb, double alpha) {
    if (alpha <= 0) return;
    _fill
      ..shader = null
      ..color = _color(rgb, alpha);
    final p = Path()..moveTo(points[0], points[1]);
    for (var i = 2; i < points.length; i += 2) {
      p.lineTo(points[i], points[i + 1]);
    }
    canvas.drawPath(p..close(), _fill);
  }

  /// Laying out writing is slow, so a line is kept while it stays the same.
  static final _lines = <(String, int, int, int), TextPainter>{};

  @override
  void text(
    String value,
    double x,
    double y,
    double size,
    int rgb,
    double alpha, {
    bool left = false,
  }) {
    if (alpha <= 0 || value.isEmpty) return;
    if (_lines.length > 300) _lines.clear();
    final line = _lines.putIfAbsent(
      (value, size.round(), rgb, (alpha * 20).round()),
      () => TextPainter(
        text: TextSpan(
          text: value,
          style: TextStyle(
            fontSize: size.roundToDouble(),
            height: 1.2,
            fontWeight: FontWeight.w600,
            color: _color(rgb, alpha),
          ),
        ),
        maxLines: 1,
        ellipsis: '…',
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: 110),
    );
    line.paint(
      canvas,
      Offset(left ? x : x - line.width / 2, y - line.height / 2),
    );
  }
}

typedef FxPainter = void Function(FxCanvas canvas, Size size, double seconds);

/// Runs a painter on the screen's own clock. It stops by itself when its page is covered, and when the
/// person asked the phone for less movement it shows the picture at [poster] seconds.
class FxPaint extends StatefulWidget {
  const FxPaint(
    this.painter, {
    super.key,
    this.poster = 2.2,
    this.moving = true,
    this.size = Size.infinite,
    this.child,
  });
  final FxPainter painter;
  final double poster;
  final bool moving;
  final Size size;
  final Widget? child;

  @override
  State<FxPaint> createState() => _FxPaintState();
}

class _FxPaintState extends State<FxPaint> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(
    (elapsed) => _time.value = elapsed.inMicroseconds / 1e6,
  );
  late final _time = ValueNotifier<double>(widget.poster);

  void _sync() {
    final run = widget.moving && !context.still;
    if (run && !_ticker.isActive) _ticker.start();
    if (!run && _ticker.isActive) {
      _ticker.stop();
      _time.value = widget.poster;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(FxPaint old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: widget.size,
      painter: _Frame(widget.painter, _time),
      child: widget.child,
    ),
  );
}

class _Frame extends CustomPainter {
  _Frame(this.draw, this.time) : super(repaint: time);
  final FxPainter draw;
  final ValueNotifier<double> time;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    draw(_Brush(canvas), size, time.value);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Frame old) => old.draw != draw;
}

/// An effect from the store that keeps playing inside its box.
class FxLoop extends StatelessWidget {
  const FxLoop(this.effect, {super.key, this.moving = true});
  final String effect;
  final bool moving;
  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: FxPaint(
      (c, size, t) => paintFx(c, effect, size.width, size.height, t),
      moving: moving,
    ),
  );
}

/// An effect that plays once over the whole page and goes away. It never blocks a touch.
class FxOnce extends StatefulWidget {
  const FxOnce(this.effect, {super.key, this.seconds = 5, this.onDone});
  final String effect;
  final double seconds;
  final VoidCallback? onDone;
  @override
  State<FxOnce> createState() => _FxOnceState();
}

class _FxOnceState extends State<FxOnce> with SingleTickerProviderStateMixin {
  late final _run = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: (widget.seconds * 1000).round()),
  );
  bool _done = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_done || _run.isAnimating) return;
    if (context.still) {
      _done = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => widget.onDone?.call(),
      );
    } else {
      _run.forward().whenComplete(() {
        if (!mounted) return;
        setState(() => _done = true);
        widget.onDone?.call();
      });
    }
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _done
      ? const SizedBox.shrink()
      : IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(
              size: Size.infinite,
              painter: _Once(widget.effect, widget.seconds, _run),
            ),
          ),
        );
}

class _Once extends CustomPainter {
  _Once(this.effect, this.seconds, this.run) : super(repaint: run);
  final String effect;
  final double seconds;
  final Animation<double> run;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final t = run.value * seconds;
    final power = math.min(1.0, math.min(t / .35, (seconds - t) / .9));
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    paintFx(_Brush(canvas), effect, size.width, size.height, t, power: power);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Once old) => old.effect != effect;
}

/// Plays an effect over everything, for trying it before buying.
void playFx(BuildContext context, String effect, {double seconds = 5}) {
  if (context.still) return;
  final overlay = Overlay.of(context, rootOverlay: true);
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => Positioned.fill(
      child: FxOnce(effect, seconds: seconds, onDone: () => entry.remove()),
    ),
  );
  overlay.insert(entry);
}

/// Slow light and gold dust behind a page.
class Ambient extends StatelessWidget {
  const Ambient({super.key, this.child, this.tint});
  final Widget? child;
  final Color? tint;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final rgb = (tint ?? context.colors.accent).toARGB32() & 0xFFFFFF;
    return FxPaint(
      (c, size, t) => paintAmbient(
        c,
        size.width,
        size.height,
        t + 20,
        dark: dark,
        tint: rgb,
      ),
      child: child,
    );
  }
}

/// A light that passes over its child from time to time.
class Shine extends StatefulWidget {
  const Shine({super.key, required this.child, this.every = 3200});
  final Widget child;
  final int every;
  @override
  State<Shine> createState() => _ShineState();
}

class _ShineState extends State<Shine> with SingleTickerProviderStateMixin {
  late final _run = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: widget.every),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    context.still ? _run.stop() : _run.repeat();
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => context.still
      ? widget.child
      : AnimatedBuilder(
          animation: _run,
          child: widget.child,
          builder: (_, child) {
            final p =
                _run.value * 2.6 -
                .8; // the rest of the time it is out of sight
            return ShaderMask(
              blendMode: BlendMode.srcATop,
              shaderCallback: (box) => LinearGradient(
                begin: const Alignment(-1, -.3),
                end: const Alignment(1, .3),
                colors: const [
                  Color(0x00FFFFFF),
                  Color(0x8CFFFFFF),
                  Color(0x00FFFFFF),
                ],
                stops: [
                  (p - .18).clamp(0.0, 1.0),
                  p.clamp(0.0, 1.0),
                  (p + .18).clamp(0.0, 1.0),
                ],
              ).createShader(box),
              child: child,
            );
          },
        );
}

/// Rises softly into its place. Give neighbours a growing [index], so they follow each other.
class Appear extends StatelessWidget {
  const Appear({
    super.key,
    required this.child,
    this.index = 0,
    this.from = 16,
  });
  final Widget child;
  final int index;
  final double from;
  @override
  Widget build(BuildContext context) {
    if (context.still) return child;
    final wait = math.min(index, 10) * 45, total = 380 + wait;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: total),
      curve: Interval(wait / total, 1, curve: Curves.easeOutCubic),
      child: child,
      builder: (_, v, child) => Opacity(
        opacity: v,
        child: Transform.translate(
          offset: Offset(0, from * (1 - v)),
          child: child,
        ),
      ),
    );
  }
}

import 'dart:math' as math;

part 'actors.dart';

/// Every animation of the app, as pure mathematics: the picture at a moment depends only on the time.
/// Nothing here knows Flutter, so an effect can be checked anywhere, and it needs no files or downloads.
abstract class FxCanvas {
  void dot(double x, double y, double r, int rgb, double alpha);

  /// A soft light that fades to nothing at its edge.
  void glow(double x, double y, double rx, double ry, int rgb, double alpha);
  void line(
    double x1,
    double y1,
    double x2,
    double y2,
    double width,
    int rgb,
    double alpha,
  );

  /// One of [outlines], [size] wide. [flip] squeezes it sideways, so it seems to turn in the air.
  void shape(
    FxShape shape,
    double x,
    double y,
    double size,
    double angle,
    double flip,
    int rgb,
    double alpha,
  );

  /// A circle drawn as a line, with its colors going around.
  void ring(
    double x,
    double y,
    double r,
    double width,
    List<int> colors,
    double angle,
    double alpha,
  );

  /// A rectangle around its middle, with round corners, turned by [angle].
  void box(
    double x,
    double y,
    double w,
    double h,
    double corner,
    double angle,
    int rgb,
    double alpha,
  );

  /// A closed shape with straight sides: x and y of each corner.
  void poly(List<double> points, int rgb, double alpha);

  /// One short line of writing, from its middle or, with [left], from its left side.
  void text(
    String value,
    double x,
    double y,
    double size,
    int rgb,
    double alpha, {
    bool left = false,
    double angle = 0,
    bool mirror = false,
  });
}

enum FxShape {
  heart,
  petal,
  star,
  spark,
  paper,
  wing,
  feather,
  lantern,
  crown,
  gem,
  flame,
  shield,
  moon,
  bolt,
  eye,
  blade,
}

/// Outlines inside a square from -1 to 1: a start, then curves (two handles and an end each).
const outlines = <FxShape, List<double>>{
  FxShape.heart: [
    0, .85, //
    -.35, .55, -1, .15, -1, -.35, //
    -1, -.75, -.65, -.9, -.45, -.9, //
    -.2, -.9, -.05, -.72, 0, -.5, //
    .05, -.72, .2, -.9, .45, -.9, //
    .65, -.9, 1, -.75, 1, -.35, //
    1, .15, .35, .55, 0, .85, //
  ],
  FxShape.petal: [
    0, 1, //
    -.75, .5, -.8, -.45, -.18, -.95, //
    -.08, -.8, .08, -.8, .18, -.95, //
    .8, -.45, .75, .5, 0, 1, //
  ],
  FxShape.star: [
    0, -1, //
    .08, -.8, .2, -.36, .24, -.32, //
    .34, -.3, .78, -.32, .95, -.31, //
    .8, -.18, .46, .06, .39, .13, //
    .4, .24, .53, .66, .59, .81, //
    .42, .72, .08, .46, 0, .41, //
    -.08, .46, -.42, .72, -.59, .81, //
    -.53, .66, -.4, .24, -.39, .13, //
    -.46, .06, -.8, -.18, -.95, -.31, //
    -.78, -.32, -.34, -.3, -.24, -.32, //
    -.2, -.36, -.08, -.8, 0, -1, //
  ],
  FxShape.spark: [
    0, -1, //
    .06, -.2, .2, -.06, 1, 0, //
    .2, .06, .06, .2, 0, 1, //
    -.06, .2, -.2, .06, -1, 0, //
    -.2, -.06, -.06, -.2, 0, -1, //
  ],
  FxShape.paper: [
    -.55, -1, //
    -.2, -.9, .2, -1.1, .55, -1, //
    .5, -.4, .6, .4, .55, 1, //
    .2, 1.1, -.2, .9, -.55, 1, //
    -.6, .4, -.5, -.4, -.55, -1, //
  ],
  // One upper wing of a butterfly with its lower part, growing to the right from its body.
  FxShape.wing: [
    0, 0, //
    .1, -.7, .6, -1.05, .95, -.85, //
    1.1, -.6, .85, -.1, .45, .05, //
    .8, .15, .75, .7, .5, .8, //
    .25, .8, .05, .4, 0, 0, //
  ],
  FxShape.feather: [
    0, 1, //
    -.05, .7, -.26, .4, -.27, -.1, //
    -.28, -.55, -.16, -.9, .14, -1, //
    .26, -.7, .3, -.2, .22, .2, //
    .16, .5, .05, .7, 0, 1, //
  ],
  FxShape.lantern: [
    -.4, -.85, //
    -.15, -1, .15, -1, .4, -.85, //
    .8, -.45, .72, .3, .42, .8, //
    .15, .9, -.15, .9, -.42, .8, //
    -.72, .3, -.8, -.45, -.4, -.85, //
  ],
  FxShape.crown: [
    -.8, .62, //
    -.88, .2, -.96, -.2, -1, -.5, //
    -.8, -.3, -.62, -.14, -.5, -.06, //
    -.35, -.3, -.15, -.62, 0, -.85, //
    .15, -.62, .35, -.3, .5, -.06, //
    .62, -.14, .8, -.3, 1, -.5, //
    .96, -.2, .88, .2, .8, .62, //
    .4, .74, -.4, .74, -.8, .62, //
  ],
  FxShape.gem: [
    -.55, -.7, //
    -.2, -.7, .2, -.7, .55, -.7, //
    .7, -.5, .85, -.35, 1, -.15, //
    .7, .25, .35, .6, 0, .95, //
    -.35, .6, -.7, .25, -1, -.15, //
    -.85, -.35, -.7, -.5, -.55, -.7, //
  ],
  FxShape.shield: [
    0, -1, //
    .25, -.8, .55, -.72, .86, -.7, //
    .9, 0, .7, .65, 0, 1, //
    -.7, .65, -.9, 0, -.86, -.7, //
    -.55, -.72, -.25, -.8, 0, -1, //
  ],
  FxShape.moon: [
    .25, -.95, //
    -.45, -.95, -.95, -.5, -.95, .05, //
    -.95, .6, -.45, 1, .1, .95, //
    .45, .92, .75, .7, .88, .42, //
    .1, .65, -.4, .2, -.38, -.25, //
    -.36, -.6, -.1, -.85, .25, -.95, //
  ],
  FxShape.bolt: [
    .2, -1, //
    0, -.6, -.35, -.1, -.55, .15, //
    -.4, .16, -.2, .14, -.05, .14, //
    -.12, .45, -.25, .75, -.35, 1, //
    0, .65, .4, .2, .6, -.15, //
    .45, -.14, .25, -.13, .1, -.13, //
    .2, -.4, .3, -.7, .2, -1, //
  ],
  FxShape.eye: [
    -1, 0, //
    -.6, -.5, -.3, -.62, 0, -.62, //
    .3, -.62, .6, -.5, 1, 0, //
    .6, .5, .3, .62, 0, .62, //
    -.3, .62, -.6, .5, -1, 0, //
  ],
  FxShape.blade: [
    0, -1, //
    .06, -.9, .11, -.8, .12, -.7, //
    .12, -.3, .12, .1, .12, .42, //
    .2, .42, .3, .42, .36, .44, //
    .36, .5, .36, .52, .36, .56, //
    .25, .58, .15, .58, .08, .58, //
    .08, .7, .08, .8, .1, .92, //
    .05, 1, -.05, 1, -.1, .92, //
    -.08, .8, -.08, .7, -.08, .58, //
    -.15, .58, -.25, .58, -.36, .56, //
    -.36, .52, -.36, .5, -.36, .44, //
    -.3, .42, -.2, .42, -.12, .42, //
    -.12, .1, -.12, -.3, -.12, -.7, //
    -.11, -.8, -.06, -.9, 0, -1, //
  ],
  FxShape.flame: [
    0, 1, //
    -.7, .95, -.8, .3, -.5, -.1, //
    -.35, -.35, -.2, -.6, -.1, -1, //
    .3, -.7, .35, -.4, .3, -.15, //
    .5, -.25, .5, -.4, .5, -.45, //
    .95, .2, .7, .95, 0, 1, //
  ],
};

const _tau = math.pi * 2;

/// The same random number for the same particle, every frame.
double _rnd(int i, int salt) {
  final v = math.sin(i * 12.9898 + salt * 78.233) * 43758.5453;
  return v - v.floorToDouble();
}

/// Even places across the width: plain chance leaves holes and crowds.
double _place(int i) => _fract(i * .6180339887 + .11);

double _fract(double v) => v - v.floorToDouble();
double _clamp(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);

/// 0 → 1 → 0 over a life from 0 to 1, with soft ends.
double _life(double p, [double edge = .15]) =>
    _clamp(p / edge) * _clamp((1 - p) / edge);
T _pick<T>(List<T> from, int i) =>
    from[(_rnd(i, 99) * from.length).floor() % from.length];

const _gold = [0xF8DE9A, 0xE9B949, 0xFFF3D1, 0xC8923A];
const _party = [0xF2C75C, 0xE5588F, 0x5FB8F0, 0x6FD6A0, 0xB58BF5, 0xFF8A5C];

/// Names match `EFFECTS` on the server. An unknown name sparkles.
final fxNames = [
  'sparkle', 'hearts', 'petals', 'fireworks', 'confetti', 'stars', 'snow', //
  'gold_rain', 'butterflies', 'bubbles', 'lightning', 'aurora', 'galaxy', //
  'fire', 'feathers', 'lanterns', 'crown', 'meteor', //
  ...actors.keys,
];

/// Draws [name] at [t] seconds in an area [w] × [h]. [power] scales everything's strength, for soft ends.
void paintFx(
  FxCanvas c,
  String name,
  double w,
  double h,
  double t, {
  double power = 1,
  double? seconds,
}) {
  final u = math.min(w, h) / 400; // sizes stay in proportion on any screen
  _length = seconds;
  try {
    if (_paintActor(c, name, w, h, t, power, u)) return;
  } finally {
    _length = null;
  }
  switch (name) {
    case 'hearts':
      _rising(c, w, h, t, power, 26, (i, x, y, a) {
        final s = (9 + 15 * _rnd(i, 3)) * u;
        final beat = 1 + .08 * math.sin(t * 6 + i);
        final color = _pick(const [0xE8476F, 0xFF7C9C, 0xC92C5A, 0xFFB0C4], i);
        c.shape(
          FxShape.heart,
          x,
          y,
          s * beat,
          .35 * math.sin(t * 1.4 + i),
          1,
          color,
          a,
        );
        c.dot(x - s * .42, y - s * .42, s * .14, 0xFFFFFF, a * .5);
      });
    case 'bubbles':
      _rising(c, w, h, t, power, 24, (i, x, y, a) {
        final r = (6 + 17 * _rnd(i, 3)) * u;
        c.glow(x, y, r, r, 0x9ADCF5, a * .22);
        c.ring(
          x,
          y,
          r,
          1.4 * u,
          const [0xBDEBFF, 0xE9C9FF, 0xFFF0C9, 0xBDEBFF],
          i + t,
          a * .85,
        );
        c.dot(x - r * .38, y - r * .4, r * .17, 0xFFFFFF, a * .9);
      });
    case 'lanterns':
      c.glow(w / 2, h, w * .9, h * .5, 0xE08A2E, .16 * power);
      _rising(c, w, h, t * .7, power, 15, (i, x, y, a) {
        final s = (11 + 14 * _rnd(i, 3)) * u;
        final flicker = .8 + .2 * math.sin(t * 7 + i * 3);
        c.glow(x, y, s * 2.6, s * 2.6, 0xFFB04A, a * .5 * flicker);
        c.shape(FxShape.lantern, x, y, s, .1 * math.sin(t + i), 1, 0xF0913A, a);
        c.glow(x, y + s * .3, s * .8, s * .9, 0xFFF2B8, a * flicker);
      });
    case 'petals':
      _falling(c, w, h, t, power, 34, .8, (i, x, y, a) {
        final s = (6 + 9 * _rnd(i, 3)) * u;
        final turn = t * (1 + _rnd(i, 4)) + i;
        c.shape(
          FxShape.petal,
          x,
          y,
          s,
          turn,
          .35 + .65 * math.cos(turn * 1.3).abs(), //
          _pick(const [0xE85D8A, 0xF9A8C2, 0xC73866, 0xFFD3DF], i),
          a,
        );
      });
    case 'feathers':
      c.glow(w / 2, h * .1, w * .7, h * .45, 0xFFF3D1, .22 * power);
      _falling(c, w, h, t * .7, power, 20, 1.6, (i, x, y, a) {
        final s = (12 + 14 * _rnd(i, 3)) * u;
        final angle = .9 * math.sin(t * 1.1 + i * 2);
        c.shape(
          FxShape.feather,
          x,
          y,
          s,
          angle,
          1,
          _pick(const [0xFFFFFF, 0xFFF3DA, 0xF3DCA8], i),
          a * .95,
        );
        c.line(
          x - math.sin(angle) * s * .95,
          y + math.cos(angle) * s * .95, //
          x + math.sin(angle) * s * .7,
          y - math.cos(angle) * s * .7, //
          1 * u,
          0xD2B377,
          a * .7,
        );
      });
    case 'confetti':
      _confetti(c, w, h, t, power, u);
    case 'snow':
      _falling(c, w, h, t * .6, power, 70, .7, (i, x, y, a) {
        final r = (1.2 + 3.2 * _rnd(i, 3)) * u;
        c.dot(x, y, r * 2.3, 0xDCEBFF, a * .18);
        c.dot(x, y, r, 0xFFFFFF, a * .95);
      });
    case 'gold_rain':
      c.glow(w / 2, 0, w * .8, h * .5, 0xE9B949, .26 * power);
      for (var i = 0; i < 70; i++) {
        final speed = .28 + .34 * _rnd(i, 2);
        final p = _fract(t * speed + _rnd(i, 1));
        final x = w * _place(i), y = h * (p * 1.2 - .1);
        final len = (16 + 38 * _rnd(i, 3)) * u * (speed * 2);
        final a = power * _life(p, .1);
        final color = _pick(_gold, i);
        c.line(x, y - len, x, y, 1.5 * u, color, a * .55);
        c.dot(x, y, 2 * u, 0xFFF6DC, a);
        if (p > .82)
          c.shape(
            FxShape.spark,
            x,
            h * .98,
            (p - .82) * 50 * u,
            0,
            1,
            color,
            a,
          );
      }
    case 'stars':
      _falling(c, w, h, t * .8, power, 30, .4, (i, x, y, a) {
        final s = (5 + 10 * _rnd(i, 3)) * u;
        final shine = .55 + .45 * math.sin(t * 5 + i * 2);
        c.glow(x, y, s * 2.2, s * 2.2, 0xF8DE9A, a * .35 * shine);
        c.shape(
          FxShape.star,
          x,
          y,
          s,
          t + i,
          1,
          _pick(const [0xF8DE9A, 0xFFFFFF, 0xE9B949, 0xA9C7FF], i),
          a * (.6 + .4 * shine),
        );
      });
    case 'butterflies':
      for (var i = 0; i < 13; i++) {
        final p = _fract(t * (.1 + .07 * _rnd(i, 2)) + _rnd(i, 1));
        final back = i.isOdd;
        final way = p * 1.3 - .15;
        final x = w * (back ? 1 - way : way);
        final y =
            h * (.15 + .7 * _rnd(i, 5)) + math.sin(t * 2 + i * 2) * 26 * u;
        final s = (11 + 13 * _rnd(i, 3)) * u;
        final flap = .2 + .8 * math.cos(t * (11 + 4 * _rnd(i, 6)) + i).abs();
        final a = power * _life(p, .1);
        final color = _pick(const [
          0x6FB7F2,
          0xF2A3C7,
          0xF2C75C,
          0xA98BF0,
          0x6FD6A0,
        ], i);
        final tilt = (back ? -.35 : .35) + .2 * math.sin(t * 2 + i);
        c.glow(x, y, s * 1.9, s * 1.9, color, a * .28);
        c.shape(FxShape.wing, x, y, s, tilt, flap, color, a);
        c.shape(FxShape.wing, x, y, s, tilt, -flap, color, a);
        c.shape(FxShape.wing, x, y, s * .6, tilt, flap, 0xFFFFFF, a * .4);
        c.shape(FxShape.wing, x, y, s * .6, tilt, -flap, 0xFFFFFF, a * .4);
        c.line(
          x - math.sin(tilt) * -s * .5,
          y - math.cos(tilt) * s * .5, //
          x + math.sin(tilt) * -s * .6,
          y + math.cos(tilt) * s * .6,
          2 * u,
          0x3A2E2A,
          a,
        );
      }
    case 'fireworks':
      _fireworks(c, w, h, t, power, u);
    case 'boost':
      paintBoost(c, w, h, t, power, u);
    case 'lightning':
      _lightning(c, w, h, t, power, u);
    case 'aurora':
      _aurora(c, w, h, t, power, u);
    case 'galaxy':
      _galaxy(c, w, h, t, power, u);
    case 'fire':
      _fire(c, w, h, t, power, u);
    case 'crown':
      _crown(c, w, h, t, power, u);
    case 'meteor':
      _dust(c, w, h, t, power * .7, 40, u);
      for (var i = 0; i < 9; i++) {
        final p = _fract(t * (.28 + .16 * _rnd(i, 2)) + _rnd(i, 1));
        if (p > .62) continue; // a pause before the next one
        final q = p / .62;
        final x = w * (1.25 - 1.35 * q) - w * .5 * _rnd(i, 5) + w * .25;
        final y = h * (-.15 + 1.1 * q * (.6 + .5 * _rnd(i, 6)));
        final len = (90 + 80 * _rnd(i, 3)) * u;
        final a = power * _life(q, .2);
        for (var k = 0; k < 6; k++) {
          final part = len * (1 - k / 6);
          c.line(
            x,
            y,
            x + part * .8,
            y - part * .6,
            (3.4 - k * .5) * u,
            k < 2 ? 0xFFB760 : 0xF7D9A0,
            a * .2,
          );
        }
        c.glow(x, y, 17 * u, 17 * u, 0xFFD58A, a * .8);
        c.dot(x, y, 3.4 * u, 0xFFFFFF, a);
      }
    default:
      c.glow(w / 2, h * .45, w * .7, h * .45, 0xE9B949, .2 * power);
      _dust(c, w, h, t, power, 90, u);
  }
}

void _rising(
  FxCanvas c,
  double w,
  double h,
  double t,
  double power,
  int n,
  void Function(int, double, double, double) draw,
) {
  for (var i = 0; i < n; i++) {
    final p = _fract(t * (.16 + .16 * _rnd(i, 2)) + _rnd(i, 1));
    draw(
      i,
      w * _place(i) + math.sin(t * 1.3 + i * 1.7) * w * .03,
      h * (1.1 - 1.2 * p),
      power * _life(p),
    );
  }
}

void _falling(
  FxCanvas c,
  double w,
  double h,
  double t,
  double power,
  int n,
  double sway,
  void Function(int, double, double, double) draw,
) {
  for (var i = 0; i < n; i++) {
    final p = _fract(t * (.12 + .13 * _rnd(i, 2)) + _rnd(i, 1));
    draw(
      i,
      w * _place(i) + math.sin(t * 1.1 + i * 2.3) * w * .06 * sway,
      h * (p * 1.2 - .1),
      power * _life(p, .12),
    );
  }
}

/// Small four-pointed lights that open and close.
void _dust(
  FxCanvas c,
  double w,
  double h,
  double t,
  double power,
  int n,
  double u,
) {
  for (var i = 0; i < n; i++) {
    final wave = math.sin(t * (1.4 + 1.6 * _rnd(i, 2)) + _rnd(i, 1) * _tau);
    if (wave <= 0) continue;
    final x = w * _place(i) + 8 * u * math.sin(t * .6 + i),
        y = h * _rnd(i, 6) - 8 * u * wave;
    final s = (3 + 11 * _rnd(i, 3)) * u * wave;
    final color = _pick(_gold, i);
    c.dot(x, y, s * .7, color, power * wave * .22);
    c.shape(FxShape.spark, x, y, s, i.toDouble() * .4, 1, color, power * wave);
  }
}

void _confetti(
  FxCanvas c,
  double w,
  double h,
  double t,
  double power,
  double u,
) {
  const every = 3.2;
  for (var side = 0; side < 2; side++) {
    for (var i = 0; i < 55; i++) {
      final id = i + side * 100;
      final age = t - _rnd(id, 8) * .35;
      if (age < 0) continue;
      final p = (age % every) / every;
      final sec = p * every;
      final angle = (side == 0 ? -1.05 : -2.09) + (_rnd(id, 1) - .5) * .9;
      final speed = h * (.75 + .6 * _rnd(id, 2));
      final drag = (1 - math.exp(-1.6 * sec)) / 1.6;
      final x =
          (side == 0 ? -.02 * w : 1.02 * w) +
          math.cos(angle) * speed * drag +
          math.sin(sec * 3 + id) * 9 * u;
      final y = h * .82 + math.sin(angle) * speed * drag + h * .13 * sec * sec;
      final turn = sec * (3 + 5 * _rnd(id, 4)) + id;
      c.shape(
        FxShape.paper,
        x,
        y,
        (4 + 4 * _rnd(id, 3)) * u,
        turn,
        math.cos(turn * 1.4),
        _pick(_party, id),
        power * _clamp((1 - p) * 5),
      );
    }
  }
}

/// A room is lifted: a rocket climbs the screen on a column of fire, bursts into a crown of light, and gold
/// arrows keep rising behind it. Five seconds; not for sale, only for a boost.
const boostSeconds = 5.2;
void paintBoost(
  FxCanvas c,
  double w,
  double h,
  double t,
  double power,
  double u,
) {
  const gold = [0xFFD36A, 0xFFF1C1, 0xF59E0B, 0xFFFFFF];
  const violet = [0x8B5CF6, 0xC084FC, 0x6366F1, 0xF0ABFC];
  final cx = w / 2;
  // The sky darkens a little and warms from below, so the light reads on any chat.
  c.glow(cx, h, w * 1.2, h * .7, 0x7C3AED, .28 * power);
  c.glow(cx, h * 1.05, w * .8, h * .35, 0xF59E0B, .3 * power);

  // Gold arrows rising the whole time, faster as the rocket passes.
  for (var i = 0; i < 18; i++) {
    final speed = .22 + .18 * _rnd(i, 7);
    final y = h * (1.15 - _fract(t * speed + _rnd(i, 2)) * 1.4);
    final x = w * (.06 + .88 * _rnd(i, 4));
    final s = (9 + 10 * _rnd(i, 5)) * u;
    final a = power * (.35 + .4 * _rnd(i, 6)) * _clamp(t / .6);
    final rgb = i.isEven ? gold[i % 3] : violet[i % 3];
    c.poly(
      [
        x - s,
        y + s * .5,
        x,
        y - s * .55,
        x + s,
        y + s * .5,
        x + s * .62,
        y + s * .78,
        x,
        y + s * .14,
        x - s * .62,
        y + s * .78,
      ],
      rgb,
      a,
    );
  }

  // The rocket: 0 → 1.35 s from below the screen to the upper third.
  const climb = 1.35;
  final top = h * .3;
  final q = _clamp(t / climb);
  final lift = 1 - math.pow(1 - q, 2.2).toDouble();
  final ry = h + 60 * u - (h + 60 * u - top) * lift;
  final shake = (1 - q) * math.sin(t * 60) * 1.6 * u;
  final rx = cx + shake;
  final r = 26 * u;
  if (t < climb + .12) {
    // A long trail of fire and smoke.
    for (var k = 0; k < 26; k++) {
      final back = k / 26;
      final yy = ry + r * 1.6 + back * (h - ry + 80 * u);
      final spread = r * (.35 + back * 1.6);
      final dx = (_rnd(k, (t * 30).floor()) - .5) * spread;
      c.glow(
        rx + dx,
        yy,
        spread * .9,
        spread * .9,
        back < .3 ? 0xFFF3C4 : (back < .6 ? 0xF97316 : 0x7C3AED),
        (1 - back) * .55 * power,
      );
    }
    c.shape(
      FxShape.flame,
      rx,
      ry + r * 1.75,
      r * (1.05 + .2 * math.sin(t * 40)),
      math.pi,
      1,
      0xF97316,
      power,
    );
    c.shape(
      FxShape.flame,
      rx,
      ry + r * 1.55,
      r * .62,
      math.pi,
      1,
      0xFFF1C1,
      power,
    );
    c.glow(rx, ry, r * 2.6, r * 2.6, 0xFFD36A, .35 * power);
    // fins, body, window, nose
    c.poly(
      [
        rx - r * .55,
        ry + r * .5,
        rx - r * 1.05,
        ry + r * 1.35,
        rx - r * .5,
        ry + r * 1.15,
      ],
      0x7C3AED,
      power,
    );
    c.poly(
      [
        rx + r * .55,
        ry + r * .5,
        rx + r * 1.05,
        ry + r * 1.35,
        rx + r * .5,
        ry + r * 1.15,
      ],
      0x7C3AED,
      power,
    );
    c.box(rx, ry + r * .25, r * 1.15, r * 2.2, r * .5, 0, 0xF8F5FF, power);
    c.box(
      rx + r * .22,
      ry + r * .25,
      r * .42,
      r * 2.1,
      r * .3,
      0,
      0xD9D2F0,
      power * .7,
    );
    c.poly(
      [rx - r * .58, ry - r * .7, rx, ry - r * 1.75, rx + r * .58, ry - r * .7],
      0xE5484D,
      power,
    );
    c.dot(rx, ry - r * .05, r * .3, 0x6366F1, power);
    c.dot(rx - r * .08, ry - r * .14, r * .11, 0xFFFFFF, power * .9);
  }

  // The burst: a flash, three rings and a crown of rays.
  final b = t - climb;
  if (b > 0) {
    final f = _clamp(b / 2.6);
    final fade = power * (1 - f * f);
    if (b < .35)
      c.glow(
        cx,
        top,
        w * (.4 + b * 2),
        w * (.4 + b * 2),
        0xFFFFFF,
        (1 - b / .35) * .8 * power,
      );
    for (var k = 0; k < 3; k++) {
      final p = _clamp((b - k * .18) / 1.3);
      if (p <= 0 || p >= 1) continue;
      c.ring(
        cx,
        top,
        w * .62 * (1 - math.pow(1 - p, 3).toDouble()),
        (7 - k * 2) * u * (1 - p),
        k.isEven ? gold : violet,
        b * 2 + k,
        (1 - p) * power,
      );
    }
    const rays = 16;
    for (var i = 0; i < rays; i++) {
      final a = i / rays * _tau + b * .5;
      final len = w * (.18 + .22 * _rnd(i, 9)) * _clamp(b / .4);
      c.line(
        cx + math.cos(a) * len * .25,
        top + math.sin(a) * len * .25,
        cx + math.cos(a) * len,
        top + math.sin(a) * len,
        3 * u,
        i.isEven ? 0xFFE9A8 : 0xD8B4FE,
        fade * .7,
      );
    }
    for (var i = 0; i < 46; i++) {
      final a = i / 46 * _tau + _rnd(i, 3);
      final d =
          w *
          (.12 + .45 * _rnd(i, 4)) *
          (1 - math.pow(1 - _clamp(b / 1.6), 3).toDouble());
      final drop = 70 * u * f * f;
      c.shape(
        i % 3 == 0 ? FxShape.star : FxShape.spark,
        cx + math.cos(a) * d,
        top + math.sin(a) * d + drop,
        (5 + 7 * _rnd(i, 6)) * u * (1 - f * .6),
        b * 3 + i,
        1,
        i.isEven ? gold[i % 4] : violet[i % 4],
        fade,
      );
    }
    // A crown hangs in the light for a moment.
    final cs = 46 * u * (1 + .06 * math.sin(b * 6)) * _clamp(b / .35);
    c.glow(cx, top, cs * 2.2, cs * 2.2, 0xFFD36A, fade * .5);
    c.shape(FxShape.crown, cx, top + 2 * u, cs, 0, 1, 0x8A5A12, fade);
    c.shape(FxShape.crown, cx, top, cs * .96, 0, 1, 0xFFD36A, fade);
    c.shape(FxShape.gem, cx, top - cs * .1, cs * .28, 0, 1, 0xE879F9, fade);
  }
}

void _fireworks(
  FxCanvas c,
  double w,
  double h,
  double t,
  double power,
  double u,
) {
  const slots = 5;
  for (var s = 0; s < slots; s++) {
    final period = 2.1 + .5 * _rnd(s, 1);
    final clock = t / period + s / slots;
    final round = clock.floor(), id = s * 31 + round * 7;
    final p = clock - round;
    final x = w * (.14 + .72 * _rnd(id, 2)),
        top = h * (.14 + .36 * _rnd(id, 3));
    if (p < .28) {
      final q = p / .28, y = h - (h - top) * (1 - (1 - q) * (1 - q));
      c.line(x, y, x, y + 34 * u * (1 - q), 2.2 * u, 0xFFE3A3, power * .8);
      c.dot(x, y, 2.4 * u, 0xFFFFFF, power);
      continue;
    }
    final q = (p - .28) / .72, out = 1 - math.pow(1 - q, 3).toDouble();
    final radius = (78 + 62 * _rnd(id, 4)) * u, fade = power * (1 - q * q);
    final color = _pick(_party, id), second = _pick(_gold, id + 3);
    if (q < .25)
      c.glow(
        x,
        top,
        radius * 1.3,
        radius * 1.3,
        color,
        (1 - q * 4) * .65 * power,
      );
    const rays = 30;
    for (var i = 0; i < rays; i++) {
      final angle = i / rays * _tau + id,
          far = radius * out * (i.isEven ? 1 : .66);
      final dx = math.cos(angle), dy = math.sin(angle), drop = 46 * u * q * q;
      final px = x + dx * far, py = top + dy * far + drop;
      final tail = radius * .24 * (1 - q);
      c.line(
        px - dx * tail,
        py - dy * tail,
        px,
        py,
        2 * u,
        i.isEven ? color : second,
        fade * .75,
      );
      c.dot(
        px,
        py,
        (i.isEven ? 2.5 : 1.8) * u,
        0xFFFFFF,
        fade * (q > .5 ? .5 + .5 * math.sin(t * 30 + i) : 1),
      );
    }
  }
}

void _lightning(
  FxCanvas c,
  double w,
  double h,
  double t,
  double power,
  double u,
) {
  c.glow(w / 2, -h * .05, w * .9, h * .42, 0x5B6BC9, .34 * power);
  for (var s = 0; s < 3; s++) {
    final clock = t / 1.25 + s / 3;
    final id = clock.floor() * 13 + s * 5, p = clock - clock.floor();
    if (p > .36) continue;
    final a =
        power *
        (p < .05 ? p / .05 : 1 - (p - .05) / .31) *
        (math.sin(p * 120) > -.5 ? 1 : .45);
    void bolt(double x, double y, double to, int seed, double width) {
      const steps = 11;
      var px = x, py = y;
      for (var i = 1; i <= steps; i++) {
        final nx = px + (_rnd(seed + i, 3) - .5) * w * .17,
            ny = y + (to - y) * i / steps;
        c.line(px, py, nx, ny, width * 5, 0x7C8CFF, a * .16);
        c.line(px, py, nx, ny, width * 2.2, 0xB9C6FF, a * .5);
        c.line(px, py, nx, ny, width, 0xFFFFFF, a);
        if (width > 2 * u && (i == 4 || i == 7))
          bolt(nx, ny, ny + (to - ny) * .55, seed + i * 17, width * .5);
        (px, py) = (nx, ny);
      }
      if (width > 2 * u) c.glow(px, py, 62 * u, 22 * u, 0xC9D3FF, a * .7);
    }

    bolt(
      w * (.2 + .6 * _rnd(id, 2)),
      0,
      h * (.75 + .2 * _rnd(id, 4)),
      id,
      2.6 * u,
    );
    c.glow(w / 2, h * .3, w, h * .7, 0xAFC0FF, a * .16);
  }
}

void _aurora(FxCanvas c, double w, double h, double t, double power, double u) {
  const colors = [0x3FE0B0, 0x4DB8F0, 0x8F6BF0, 0xD86BC9];
  for (var band = 0; band < 3; band++) {
    for (var i = 0; i < 15; i++) {
      final q = i / 14;
      final wave =
          math.sin(q * 5 + t * .7 + band * 1.9) +
          .6 * math.sin(q * 9 - t * .45 + band);
      final y = h * (.2 + band * .12) + wave * h * .07;
      final a = .2 + .16 * math.sin(t * 1.1 + i * .9 + band * 2);
      c.glow(
        w * q,
        y,
        w * .085,
        h * (.21 + .05 * math.sin(t + i)),
        colors[(band + i ~/ 6) % 4],
        a * power,
      );
    }
  }
  _dust(c, w, h * .9, t, power * .8, 34, u);
}

void _galaxy(FxCanvas c, double w, double h, double t, double power, double u) {
  final cx = w / 2, cy = h * .42, far = math.min(w, h) * .56;
  c.glow(cx, cy, far * 1.25, far * .85, 0x6B4FD0, .38 * power);
  c.glow(cx, cy, far * .5, far * .34, 0xFFD9A0, .85 * power);
  for (var i = 0; i < 260; i++) {
    final q = math.sqrt(_rnd(i, 1)), arm = i % 3;
    final angle =
        arm * _tau / 3 +
        q * 4.4 +
        (_rnd(i, 2) - .5) * (.9 - q * .4) +
        t * (.75 - .45 * q);
    final x = cx + math.cos(angle) * far * q,
        y = cy + math.sin(angle) * far * q * .62;
    final shine = .55 + .45 * math.sin(t * 3 + i);
    final color = q < .35
        ? 0xFFE7BE
        : _pick(const [0xB79BFF, 0x8FC0FF, 0xFFFFFF, 0xF0A3D6], i);
    c.dot(x, y, (.8 + 1.7 * _rnd(i, 3)) * u, color, power * shine);
  }
  _dust(c, w, h, t, power * .55, 22, u);
}

void _fire(FxCanvas c, double w, double h, double t, double power, double u) {
  c.glow(w / 2, h * 1.02, w * .85, h * .4, 0xF0532D, .55 * power);
  for (var layer = 0; layer < 3; layer++) {
    const n = 10;
    for (var i = 0; i < n; i++) {
      final id = i + layer * 20;
      final x = w * ((i + .5) / n + .04 * math.sin(t * 2 + id)),
          tall = 1 + .3 * math.sin(t * (5 + 3 * _rnd(id, 1)) + id * 2);
      final s = (86 - layer * 24) * u * (.8 + .4 * _rnd(id, 2)) * tall;
      c.shape(
        FxShape.flame,
        x,
        h - s * .62,
        s,
        .1 * math.sin(t * 3 + id),
        .62,
        const [0xE8452A, 0xFF8A2E, 0xFFD66B][layer],
        power * const [.6, .7, .85][layer],
      );
    }
  }
  for (var i = 0; i < 46; i++) {
    final p = _fract(t * (.3 + .35 * _rnd(i, 2)) + _rnd(i, 1));
    final x = w * _place(i) + math.sin(t * 2 + i) * 14 * u * p * 3;
    final a = power * _life(p, .12);
    c.dot(x, h * (1 - .95 * p), 4.4 * u, 0xFF7A2E, a * .25);
    c.dot(x, h * (1 - .95 * p), (1 + 1.6 * _rnd(i, 3)) * u, 0xFFD88A, a);
  }
}

void _crown(FxCanvas c, double w, double h, double t, double power, double u) {
  final cx = w / 2,
      down = _clamp(t / 1.1),
      fall = 1 - math.pow(1 - down, 3).toDouble();
  final cy = h * (-.15 + .45 * fall) + 5 * u * math.sin(t * 2), s = 62 * u;
  for (var i = 0; i < 14; i++) {
    final a = i / 14 * _tau + t * .25;
    c.line(
      cx + math.cos(a) * s * 1.35,
      cy + math.sin(a) * s * 1.35,
      cx + math.cos(a) * s * 3,
      cy + math.sin(a) * s * 3,
      (i.isEven ? 9 : 4) * u,
      0xF8DE9A,
      .16 * power * fall,
    );
  }
  c.glow(cx, cy, s * 2.7, s * 2.7, 0xE9B949, .5 * power);
  paintCrown(c, cx, cy, s, 0, power, t);
  _falling(c, w, h, t, power * .9, 34, .3, (i, x, y, a) {
    final turn = t * 4 + i;
    c.shape(
      FxShape.gem,
      x,
      y,
      (3 + 4 * _rnd(i, 3)) * u,
      turn * .3,
      math.cos(turn),
      _pick(_gold, i),
      a,
    );
  });
}

void paintCrown(
  FxCanvas c,
  double x,
  double y,
  double s,
  double angle,
  double alpha,
  double t,
) {
  c.shape(FxShape.crown, x, y + s * .05, s, angle, 1, 0xA8741F, alpha);
  c.shape(FxShape.crown, x, y, s, angle, 1, 0xF0C75E, alpha);
  c.shape(
    FxShape.crown,
    x,
    y + s * .14,
    s * .66,
    angle,
    1,
    0xFFE9B0,
    alpha * .55,
  );
  final (cos, sin) = (math.cos(angle), math.sin(angle));
  void gem(double dx, double dy, double r, int rgb) {
    final px = x + dx * cos - dy * sin, py = y + dx * sin + dy * cos;
    c.dot(px, py, r * 1.25, 0xFFF6DC, alpha);
    c.dot(px, py, r, rgb, alpha);
    c.dot(px - r * .3, py - r * .3, r * .3, 0xFFFFFF, alpha * .9);
  }

  gem(0, -s * .88, s * .1, 0xD8365F);
  gem(-s, -s * .54, s * .08, 0x3F8FE0);
  gem(s, -s * .54, s * .08, 0x3F8FE0);
  gem(0, s * .46, s * .12, 0xD8365F);
  gem(-s * .45, s * .46, s * .085, 0x2FA97A);
  gem(s * .45, s * .46, s * .085, 0x2FA97A);
  final blink = math.sin(t * 2.2);
  if (blink > 0)
    c.shape(
      FxShape.spark,
      x + s * .5,
      y - s * .1,
      s * .36 * blink,
      0,
      1,
      0xFFFFFF,
      alpha * blink,
    );
}

/// The frame around a picture whose radius is [r]. It may draw up to 1.45 r from the center.
void paintFrame(
  FxCanvas c,
  String style,
  List<int> colors,
  double x,
  double y,
  double r,
  double t, {
  bool spin = false,
}) {
  final first = colors.first, last = colors.last, around = [...colors, first];
  final width = math.max(1.8, r * .11), rr = r + width * .5;
  switch (style) {
    case 'neon':
      final pulse = .65 + .35 * math.sin(t * 3);
      c.ring(x, y, rr, width * 2.6, around, t * 1.2, .18 * pulse);
      c.ring(x, y, rr, width * 1.5, around, t * 1.2, .4 * pulse);
      c.ring(x, y, rr, width * .62, around, t * 1.2, 1);
      c.ring(x, y, rr, width * .2, const [0xFFFFFF, 0xFFFFFF], 0, .8);
    case 'flame':
      for (var i = 0; i < 18; i++) {
        final a = i / 18 * _tau,
            s = r * (.25 + .07 * math.sin(t * 7 + i * 2.4));
        final px = x + math.cos(a) * (r + s * .62),
            py = y + math.sin(a) * (r + s * .62);
        c.shape(FxShape.flame, px, py, s, a + math.pi / 2, .8, last, .95);
        c.shape(
          FxShape.flame,
          px - math.cos(a) * s * .25,
          py - math.sin(a) * s * .25,
          s * .6,
          a + math.pi / 2,
          .8,
          first,
          .95,
        );
      }
      c.ring(x, y, rr, width, around, t * .8, 1);
    case 'stars':
      c.ring(x, y, rr, width * .7, around, t * .5, 1);
      for (var i = 0; i < 8; i++) {
        final a = i / 8 * _tau + t * .5, big = i.isEven;
        final s = r * (big ? .19 : .11) * (1 + .15 * math.sin(t * 4 + i));
        c.shape(
          FxShape.star,
          x + math.cos(a) * r * 1.16,
          y + math.sin(a) * r * 1.16,
          s,
          a,
          1,
          big ? first : last,
          1,
        );
      }
    case 'petals':
      c.ring(x, y, rr, width * .6, around, 0, 1);
      for (var i = 0; i < 14; i++) {
        final a = i / 14 * _tau + t * .22, s = r * (i.isEven ? .21 : .16);
        c.shape(
          FxShape.petal,
          x + math.cos(a) * r * 1.17,
          y + math.sin(a) * r * 1.17,
          s,
          a - math.pi / 2 + .25 * math.sin(t * 2 + i),
          .8,
          i.isEven ? last : first,
          1,
        );
      }
    case 'wings':
      final flap = .1 * math.sin(t * 2.4);
      for (final side in const [-1.0, 1.0]) {
        for (var i = 4; i >= 0; i--) {
          final a = side * (.95 + i * .3 + flap * (1 + i * .3));
          final s = r * (.5 - i * .05), d = r * 1.36;
          final px = x + math.sin(a) * d,
              py = y - math.cos(a) * d * .75 + r * .25;
          c.shape(
            FxShape.feather,
            px,
            py,
            s,
            a * .9,
            1,
            i.isEven ? first : last,
            1,
          );
        }
      }
      c.ring(x, y, rr, width, around, t * .6, 1);
    case 'crown':
      c.ring(x, y, rr, width, around, t * .6, 1);
      c.ring(x, y, rr + width * .9, width * .22, around, -t, .8);
      paintCrown(c, x, y - r * 1.14, r * .42, 0, 1, t);
    case 'diamond':
      c.ring(x, y, rr, width * .9, around, t * .7, 1);
      for (var i = 0; i < 12; i++) {
        final a = i / 12 * _tau, s = r * .115, shine = math.sin(t * 3 - i * .9);
        final px = x + math.cos(a) * r * 1.13, py = y + math.sin(a) * r * 1.13;
        c.shape(FxShape.gem, px, py, s, a - math.pi / 2, 1, last, 1);
        c.shape(FxShape.gem, px, py, s * .6, a - math.pi / 2, 1, 0xFFFFFF, .8);
        if (shine > .6)
          c.shape(
            FxShape.spark,
            px,
            py,
            r * .28 * (shine - .4),
            t,
            1,
            0xFFFFFF,
            1,
          );
      }
    case 'hearts':
      // Little hearts go round the picture, each beating in its turn.
      c.ring(x, y, rr, width * .7, around, t * .4, .9);
      for (var i = 0; i < 8; i++) {
        final a = i / 8 * _tau + t * .5, beat = .8 + .25 * math.sin(t * 5 - i);
        c.shape(
          FxShape.heart,
          x + math.cos(a) * r * 1.16,
          y + math.sin(a) * r * 1.16,
          r * .2 * beat,
          0,
          1,
          i.isEven ? first : last,
          .95,
        );
      }
    case 'orbit':
      // Three small moons on tilted paths around the picture.
      c.ring(x, y, rr, width * .5, around, t, .55);
      for (var i = 0; i < 3; i++) {
        final a = t * (1.3 + i * .4) + i * 2.1, tilt = .55 + .15 * i;
        final px = x + math.cos(a) * r * 1.2,
            py = y + math.sin(a) * r * 1.2 * tilt;
        c.glow(px, py, r * .22, r * .22, colors[i % colors.length], .5);
        c.dot(px, py, r * .07, 0xFFFFFF, 1);
      }
    case 'lightning':
      // A ring of light that cracks with lightning now and then.
      final flash = math.max(0.0, math.sin(t * 2.3) * math.sin(t * 7.1));
      c.ring(x, y, rr, width * 2.2, around, t * 2, .2 + .5 * flash);
      c.ring(x, y, rr, width * .8, around, t * 2, 1);
      if (flash > .3) {
        for (var i = 0; i < 4; i++) {
          final a = i / 4 * _tau + (t * 3).floorToDouble();
          c.shape(
            FxShape.bolt,
            x + math.cos(a) * r * 1.18,
            y + math.sin(a) * r * 1.18,
            r * .32,
            a + math.pi / 2,
            1,
            first,
            flash,
          );
        }
      }
    case 'aurora':
      // Soft colored curtains that move around the picture.
      for (var i = 0; i < 3; i++) {
        c.ring(
          x,
          y,
          rr + width * (i - 1) * 1.1,
          width * (1.6 - i * .4),
          around,
          t * (.4 + i * .25) * (i.isEven ? 1 : -1),
          .45 + .25 * math.sin(t * 1.3 + i),
        );
      }
    case 'snow':
      c.ring(x, y, rr, width * .8, around, 0, .9);
      for (var i = 0; i < 10; i++) {
        final a = i / 10 * _tau + .15 * math.sin(t + i),
            fall = (t * .5 + i * .37) % 1;
        c.shape(
          FxShape.star,
          x + math.cos(a) * r * (1.08 + .12 * fall),
          y + math.sin(a) * r * (1.08 + .12 * fall),
          r * .13,
          t + i,
          1,
          0xFFFFFF,
          1 - fall * .7,
        );
      }
    case 'galaxy':
      // A turning galaxy of tiny stars, deep and bright.
      c.ring(x, y, rr, width * 2.4, around, t * .3, .35);
      c.ring(x, y, rr, width * .6, around, t * .3, 1);
      for (var i = 0; i < 26; i++) {
        final a = i / 26 * _tau + t * (.25 + (i % 3) * .1),
            d = r * (1.05 + .16 * ((i * 7) % 5) / 5);
        final twinkle = .5 + .5 * math.sin(t * 4 + i * 1.7);
        c.dot(
          x + math.cos(a) * d,
          y + math.sin(a) * d,
          r * .028 * (1 + twinkle),
          i % 4 == 0 ? last : 0xFFFFFF,
          twinkle,
        );
      }
    default:
      c.ring(x, y, rr, width, around, spin ? t * 1.6 : 0, 1);
  }
}

/// The quiet living background of the welcome, profile and store screens.
void paintAmbient(
  FxCanvas c,
  double w,
  double h,
  double t, {
  required bool dark,
  int tint = 0xE9B949,
}) {
  final a = dark ? .2 : .16;
  c.glow(
    w * (.15 + .12 * math.sin(t * .23)),
    h * (.1 + .08 * math.cos(t * .19)),
    w * .8,
    h * .42,
    tint,
    a,
  );
  c.glow(
    w * (.9 + .1 * math.sin(t * .17 + 2)),
    h * (.35 + .1 * math.cos(t * .21)),
    w * .7,
    h * .4,
    dark ? 0x5566C9 : 0x9FB0E8,
    a,
  );
  c.glow(
    w * (.4 + .2 * math.cos(t * .13)),
    h * (.95 + .05 * math.sin(t * .2)),
    w * .8,
    h * .36,
    dark ? 0x7A4FA0 : 0xE8C6D8,
    a * .8,
  );
  final u = math.min(w, h) / 400;
  for (var i = 0; i < 26; i++) {
    final p = _fract(t * (.012 + .018 * _rnd(i, 2)) + _rnd(i, 1));
    final shine = .4 + .6 * math.sin(t * (.7 + _rnd(i, 4)) + i).abs();
    final x = w * _place(i) + 12 * u * math.sin(t * .4 + i),
        y = h * (1.05 - 1.1 * p);
    c.dot(
      x,
      y,
      (.8 + 1.5 * _rnd(i, 3)) * u,
      dark ? 0xF8DE9A : 0xC8923A,
      _life(p) * shine * (dark ? .7 : .5),
    );
  }
}

int _mix(int a, int b, double t) {
  int part(int shift) {
    final x = a >> shift & 255, y = b >> shift & 255;
    return (x + (y - x) * t).round().clamp(0, 255) << shift;
  }

  return part(16) | part(8) | part(0);
}

/// Names match `EMBLEMS` on the server.
const emblemNames = [
  'shield', 'crown', 'star', 'gem', 'wings', 'flame', 'heart', 'moon', //
  'bolt', 'rose', 'laurel', 'eye', 'sun', 'sword', 'planet', 'lion', //
];

/// A badge as a small jewel inside a circle of radius [r]. Its outline alone tells it apart at the size of a
/// letter; the light and the sparks come in when there is room for them.
void paintBadge(
  FxCanvas c,
  String emblem,
  List<int> colors,
  double x,
  double y,
  double r,
  double t,
) {
  final metal = colors.isEmpty ? 0xF0C75E : colors.first,
      jewel = colors.length < 2 ? 0xD8365F : colors[1];
  final dark = _mix(metal, 0x2A1A05, .55),
      light = _mix(metal, 0xFFFFFF, .6),
      deep = _mix(jewel, 0x0A0C18, .5),
      lit = _mix(jewel, 0xFFFFFF, .45);
  final pulse = .5 + .5 * math.sin(t * 2.2);
  if (r > 13) c.glow(x, y, r * 1.15, r * 1.15, metal, .28 + .2 * pulse);

  /// One shape in three steps: shade, metal, and a smaller inlay of the jewel.
  void cast(FxShape s, double size, {double inlay = .72, double dy = 0}) {
    c.shape(s, x, y + dy + r * .05, size, 0, 1, dark, 1);
    c.shape(s, x, y + dy, size, 0, 1, metal, 1);
    if (inlay > 0) {
      c.shape(s, x, y + dy, size * inlay, 0, 1, deep, 1);
      c.shape(s, x, y + dy - size * .03, size * inlay * .86, 0, 1, jewel, 1);
    }
  }

  /// A round medal to carry an emblem.
  void medal([int? ground]) {
    c.dot(x, y + r * .04, r * .92, dark, 1);
    c.ring(
      x,
      y,
      r * .8,
      r * .18,
      [light, metal, dark, metal, light, metal, dark, light],
      t * .5,
      1,
    );
    c.dot(x, y, r * .71, ground ?? deep, 1);
    c.glow(x - r * .2, y - r * .3, r * .5, r * .42, lit, .5);
  }

  void shine(double dx, double dy, double size, [double phase = 0]) {
    final v = math.sin(t * 2.4 + phase);
    if (v > 0)
      c.shape(
        FxShape.spark,
        x + dx * r,
        y + dy * r,
        size * r * v,
        t * .4,
        1,
        0xFFFFFF,
        v,
      );
  }

  switch (emblem) {
    case 'shield':
      cast(FxShape.shield, r * .96, inlay: .76);
      c.shape(FxShape.star, x, y - r * .04, r * .4, 0, 1, light, 1);
      shine(-.45, -.5, .34);
    case 'crown':
      paintCrown(c, x, y + r * .12, r * .92, 0, 1, t);
    case 'star':
      for (var i = 0; i < 2; i++) {
        c.shape(
          FxShape.star,
          x,
          y + r * .04,
          r * .99,
          math.pi * i,
          1,
          i == 0 ? dark : _mix(metal, jewel, .5),
          1,
        );
      }
      cast(FxShape.star, r * .98, inlay: .58);
      c.dot(x, y + r * .03, r * .15, 0xFFFFFF, .7 + .3 * pulse);
      shine(.35, -.42, .34);
    case 'gem':
      c.shape(
        FxShape.gem,
        x,
        y + r * .05,
        r,
        0,
        1,
        _mix(jewel, 0x0A1430, .45),
        1,
      );
      c.shape(FxShape.gem, x, y, r * .97, 0, 1, jewel, 1);
      c.shape(FxShape.gem, x, y - r * .05, r * .62, 0, 1, lit, 1);
      c.shape(FxShape.gem, x, y - r * .2, r * .34, 0, 1, 0xFFFFFF, .85);
      for (final side in const [-1.0, 1.0]) {
        c.line(
          x + side * r * .97,
          y - r * .14,
          x + side * r * .3,
          y - r * .1,
          r * .05,
          0xFFFFFF,
          .7,
        );
        c.line(
          x + side * r * .3,
          y - r * .1,
          x,
          y + r * .88,
          r * .05,
          0xFFFFFF,
          .6,
        );
        c.line(
          x + side * r * .3,
          y - r * .1,
          x + side * r * .5,
          y - r * .66,
          r * .05,
          0xFFFFFF,
          .6,
        );
      }
      shine(.55, -.5, .5);
      shine(-.5, .2, .34, 2);
    case 'wings':
      final flap = .08 * math.sin(t * 2.6);
      for (final side in const [-1.0, 1.0]) {
        for (var i = 3; i >= 0; i--) {
          final a = side * (.75 + i * .33 + flap * (1 + i * .4)),
              s = r * (.6 - i * .07);
          c.shape(
            FxShape.feather,
            x + math.sin(a) * r * .55,
            y - math.cos(a) * r * .42 + r * .12,
            s,
            a,
            1,
            i.isEven ? light : metal,
            1,
          );
        }
      }
      c.dot(x, y + r * .1, r * .36, dark, 1);
      c.dot(x, y + r * .08, r * .34, metal, 1);
      c.shape(FxShape.heart, x, y + r * .11, r * .24, 0, 1, jewel, 1);
      shine(0, -.5, .34);
    case 'flame':
      final sway = .06 * math.sin(t * 5);
      c.shape(
        FxShape.flame,
        x,
        y,
        r * .98,
        sway,
        .95,
        _mix(jewel, 0x3A0A05, .35),
        1,
      );
      c.shape(FxShape.flame, x, y + r * .08, r * .84, -sway, .92, jewel, 1);
      c.shape(
        FxShape.flame,
        x,
        y + r * .28,
        r * (.58 + .04 * pulse),
        sway * 1.5,
        .9,
        metal,
        1,
      );
      c.shape(FxShape.flame, x, y + r * .5, r * .32, -sway, .9, 0xFFFFFF, .95);
    case 'heart':
      final beat = 1 + .045 * math.sin(t * 5);
      cast(FxShape.heart, r * .96 * beat, inlay: .78);
      c.glow(x - r * .32, y - r * .36, r * .34, r * .24, 0xFFFFFF, .75);
      shine(.48, -.45, .36);
    case 'moon':
      medal(_mix(jewel, 0x060A1C, .35));
      c.shape(FxShape.moon, x - r * .04, y, r * .5, -.25, 1, light, 1);
      c.shape(
        FxShape.star,
        x + r * .28,
        y - r * .16,
        r * (.15 + .04 * pulse),
        t * .5,
        1,
        0xFFFFFF,
        1,
      );
      shine(.3, .36, .18, 1);
    case 'bolt':
      medal();
      c.shape(FxShape.bolt, x + r * .03, y + r * .04, r * .68, 0, 1, dark, 1);
      c.shape(
        FxShape.bolt,
        x,
        y,
        r * .68,
        0,
        1,
        math.sin(t * 9) > .7 ? 0xFFFFFF : light,
        1,
      );
    case 'rose':
      for (var ring = 0; ring < 3; ring++) {
        final n = const [8, 6, 3][ring],
            far = r * const [.5, .3, .12][ring],
            size = r * const [.46, .36, .26][ring];
        for (var i = 0; i < n; i++) {
          final a = i / n * _tau + ring * .5 + .05 * math.sin(t + ring);
          c.shape(
            FxShape.petal,
            x + math.cos(a) * far,
            y + math.sin(a) * far,
            size,
            a - math.pi / 2,
            1,
            _mix(jewel, metal, ring * .3 + (i.isEven ? .16 : 0)),
            1,
          );
        }
      }
      c.dot(x, y, r * .12, light, 1);
      shine(-.4, -.4, .3);
    case 'laurel':
      medal();
      for (final side in const [-1.0, 1.0]) {
        for (var i = 0; i < 5; i++) {
          final a = math.pi / 2 + side * (.35 + i * .46);
          c.shape(
            FxShape.petal,
            x + math.cos(a) * r * .52,
            y + math.sin(a) * r * .52,
            r * .2,
            a + side * .5 + (side < 0 ? math.pi : 0),
            .75,
            i.isEven ? light : metal,
            1,
          );
        }
      }
      c.shape(FxShape.star, x, y - r * .02, r * .3, 0, 1, 0xFFFFFF, .95);
    case 'eye':
      cast(FxShape.eye, r, inlay: 0);
      c.shape(FxShape.eye, x, y, r * .8, 0, 1, 0xFFF9EA, 1);
      final look = .08 * r * math.sin(t * 1.1);
      c.dot(x + look, y, r * .38, deep, 1);
      c.dot(x + look, y, r * .33, jewel, 1);
      c.dot(x + look, y, r * .17, 0x0A0C18, 1);
      c.dot(x + look - r * .12, y - r * .13, r * .08, 0xFFFFFF, 1);
      c.line(
        x - r * .35,
        y + r * .58,
        x - r * .5,
        y + r * .9,
        r * .11,
        metal,
        1,
      );
      c.line(
        x + r * .1,
        y + r * .6,
        x + r * .45,
        y + r * .88,
        r * .11,
        metal,
        1,
      );
      c.line(x - r * .9, y - r * .42, x, y - r * .86, r * .12, metal, 1);
      c.line(x, y - r * .86, x + r * .9, y - r * .42, r * .12, metal, 1);
    case 'sun':
      for (var i = 0; i < 12; i++) {
        final a = i / 12 * _tau + t * .25, far = i.isEven ? .7 : .62;
        c.shape(
          FxShape.petal,
          x + math.cos(a) * r * far,
          y + math.sin(a) * r * far,
          r * (i.isEven ? .32 : .24),
          a - math.pi / 2,
          .6,
          i.isEven ? metal : jewel,
          1,
        );
      }
      c.dot(x, y, r * .5, dark, 1);
      c.dot(x, y, r * .46, metal, 1);
      c.glow(x - r * .1, y - r * .12, r * .42, r * .42, 0xFFFFFF, .7);
    case 'sword':
      c.shape(FxShape.shield, x, y + r * .04, r * .78, 0, 1, dark, 1);
      c.shape(FxShape.shield, x, y, r * .76, 0, 1, jewel, 1);
      c.shape(FxShape.shield, x, y - r * .03, r * .56, 0, 1, deep, 1);
      for (final side in const [-1.0, 1.0]) {
        c.shape(
          FxShape.blade,
          x,
          y + r * .03,
          r * 1.02,
          side * .72,
          1.15,
          dark,
          1,
        );
        c.shape(
          FxShape.blade,
          x,
          y,
          r * .99,
          side * .72,
          1,
          side < 0 ? metal : light,
          1,
        );
      }
      shine(.6, -.68, .3);
      shine(-.6, -.68, .3, 2);
    case 'planet':
      void orbit(double from, double to) {
        for (var i = 0; i < 12; i++) {
          double at(int k) => from + (to - from) * k / 12;
          (double, double) point(double a) {
            final px = math.cos(a) * r * .97, py = math.sin(a) * r * .3;
            return (x + px * .94 - py * .34, y + px * -.34 + py * .94);
          }

          final (x1, y1) = point(at(i));
          final (x2, y2) = point(at(i + 1));
          c.line(x1, y1, x2, y2, r * .12, i.isEven ? metal : light, 1);
        }
      }

      orbit(math.pi, _tau);
      c.dot(x, y, r * .56, deep, 1);
      c.dot(x, y, r * .53, jewel, 1);
      c.glow(x - r * .18, y - r * .2, r * .4, r * .36, lit, .95);
      orbit(0, math.pi);
      final a = t * .9;
      c.dot(
        x + math.cos(a) * r * .9,
        y - r * .55 + math.sin(a) * r * .2,
        r * .08,
        0xFFFFFF,
        1,
      );
    case 'lion':
      for (var i = 0; i < 14; i++) {
        final a = i / 14 * _tau;
        c.shape(
          FxShape.petal,
          x + math.cos(a) * r * .6,
          y + r * .08 + math.sin(a) * r * .6,
          r * (.36 + .02 * math.sin(t * 2 + i)),
          a - math.pi / 2,
          .95,
          i.isEven ? jewel : _mix(jewel, metal, .35),
          1,
        );
      }
      for (final side in const [-1.0, 1.0]) {
        c.dot(x + side * r * .4, y - r * .32, r * .15, metal, 1);
      }
      c.dot(x, y + r * .1, r * .52, dark, 1);
      c.dot(x, y + r * .08, r * .5, metal, 1);
      c.dot(x, y + r * .3, r * .24, light, 1);
      for (final side in const [-1.0, 1.0]) {
        c.dot(x + side * r * .2, y + r * .02, r * .075, 0x2A1505, 1);
      }
      c.shape(FxShape.heart, x, y + r * .22, r * .12, 0, 1, 0x3A1A0A, 1);
      paintCrown(c, x, y - r * .62, r * .38, 0, 1, t);
    default:
      medal();
      c.shape(FxShape.star, x, y, r * .42, 0, 1, light, 1);
  }
}

/// The mark of a rank on a person's picture: each has its own color and its own shape.
const rankColors = {
  'owner': 0xE9B949,
  'super_admin': 0xA45CE6,
  'admin': 0x3B8BE8,
  'moderator': 0x2FA36B,
};

void paintRank(
  FxCanvas c,
  String role,
  double x,
  double y,
  double r,
  double t,
) {
  final color = rankColors[role];
  if (color == null) return;
  c.dot(x, y, r, 0xFFFFFF, 1);
  c.dot(x, y, r * .88, role == 'owner' ? 0x2A2140 : color, 1);
  switch (role) {
    case 'owner':
      c.shape(FxShape.crown, x, y + r * .02, r * .62, 0, 1, color, 1);
    case 'super_admin':
      c.shape(FxShape.gem, x, y + r * .04, r * .58, 0, 1, 0xFFFFFF, 1);
    case 'admin':
      c.shape(FxShape.shield, x, y, r * .58, 0, 1, 0xFFFFFF, 1);
    default:
      c.shape(FxShape.star, x, y, r * .62, 0, 1, 0xFFFFFF, 1);
  }
}

part of 'engine.dart';

/// How an animal or a vehicle crosses the screen.
enum Move { run, drive, fly, hover, roar, hop, dance, swim, rocket, stomp }

/// A gift that is a living thing or a vehicle: one picture (an emoji) that moves over the whole room.
class Actor {
  const Actor(
    this.emoji,
    this.move,
    this.tint, {
    this.extra = '',
    this.sound = '',
    this.seconds = 5,
    this.herd = 1,
    this.size = 1,
    this.mirror = false,
    this.turn = 0,
    this.fierce = false,
    this.dive = true,
  });
  final String emoji;
  final Move move;

  /// The color of its light and its trail.
  final int tint;

  /// Small pictures that float around it: hearts for a cute one, laughter for a funny one.
  final String extra;

  /// The sound it makes, a file in assets/sounds. The server may choose another one for a gift.
  final String sound;
  final double seconds;

  /// How many run together, one after the other.
  final int herd;
  final double size;

  /// Most emoji face left, and everything goes from right to left. A picture that faces right is turned around.
  final bool mirror;
  final double turn;
  final bool fierce;

  /// A swimmer that leaps out of the water halfway. A swan stays on it.
  final bool dive;
}

/// Where the moving picture is at one moment. A gift with a real animation puts that animation here.
class ActorPose {
  const ActorPose(this.x, this.y, this.size, this.angle, this.alpha);
  final double x, y, size, angle, alpha;
}

/// While set, the moving picture is handed over instead of drawn.
void Function(ActorPose)? _sink;

/// 1 for an emoji, which has to fake its legs by bouncing; less for a real animation,
/// whose own legs and wings move, so it only glides with a gentle sway.
double _calm = 1;

/// How long this showing lasts, when a gift is set to stay longer than its animal's own time.
double? _length;

/// The places of the moving pictures of [name] at [t]: one, or one per animal of a herd.
List<ActorPose> actorPoses(
  String name,
  double w,
  double h,
  double t, {
  bool natural = true,
  double? seconds,
}) {
  final out = <ActorPose>[];
  _sink = out.add;
  _calm = natural ? .18 : 1;
  _length = seconds;
  try {
    _paintActor(const _Nothing(), name, w, h, t, 1, math.min(w, h) / 400);
  } finally {
    _sink = null;
    _calm = 1;
    _length = null;
  }
  return out;
}

/// Paints the stage of [name] (dust, light, road, water, roar rings) without its picture,
/// for a gift whose picture is a real animation laid on top.
void paintStage(
  FxCanvas c,
  String name,
  double w,
  double h,
  double t, {
  double power = 1,
  double? seconds,
}) {
  _sink = (_) {};
  _calm = .18;
  _length = seconds;
  try {
    _paintActor(c, name, w, h, t, power, math.min(w, h) / 400);
  } finally {
    _sink = null;
    _calm = 1;
    _length = null;
  }
}

class _Nothing implements FxCanvas {
  const _Nothing();
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

/// Names match `EFFECTS` on the server.
const actors = <String, Actor>{
  // Cute
  'duck': Actor(
    '🦆',
    Move.run,
    0xF5D04A,
    extra: '💛',
    sound: 'quack',
    herd: 4,
    size: .55,
  ),
  'bunny': Actor(
    '🐇',
    Move.hop,
    0xF7B6CF,
    extra: '💗',
    sound: 'boing',
    herd: 2,
    size: .8,
  ),
  'kitty': Actor(
    '🐈',
    Move.hop,
    0xF2C79A,
    extra: '😻',
    sound: 'meow',
    size: .9,
  ),
  'puppy': Actor(
    '🐕',
    Move.run,
    0xE8B27A,
    extra: '🦴',
    sound: 'bark',
    size: .9,
  ),
  'panda': Actor(
    '🐼',
    Move.dance,
    0xCFE8D8,
    extra: '🎋',
    sound: 'giggle',
    seconds: 5.5,
  ),
  'koala': Actor(
    '🐨',
    Move.hop,
    0xB9C7D6,
    extra: '💕',
    sound: 'boing',
    size: .9,
  ),
  'penguin': Actor(
    '🐧',
    Move.run,
    0x9ADCF5,
    extra: '❄️',
    sound: 'squeak',
    herd: 3,
    size: .65,
  ),
  'unicorn': Actor(
    '🦄',
    Move.fly,
    0xE9A7F5,
    extra: '🌈',
    sound: 'chime',
    seconds: 6,
    size: 1.2,
  ),
  // Funny
  'monkey': Actor(
    '🐒',
    Move.dance,
    0xE0A55C,
    extra: '🍌',
    sound: 'laugh',
    seconds: 5.5,
  ),
  'frog': Actor(
    '🐸',
    Move.hop,
    0x7FD67A,
    extra: '🪰',
    sound: 'ribbit',
    size: .8,
  ),
  'sheep': Actor(
    '🐑',
    Move.run,
    0xF3F0E6,
    extra: '☁️',
    sound: 'baa',
    herd: 3,
    size: .7,
  ),
  'chicken': Actor(
    '🐓',
    Move.run,
    0xF08A5C,
    extra: '🥚',
    sound: 'cluck',
    size: .8,
  ),
  'camel': Actor(
    '🐫',
    Move.stomp,
    0xE3BC7A,
    extra: '🌴',
    sound: 'gallop',
    seconds: 6,
  ),
  'owl': Actor('🦉', Move.fly, 0xC9A27A, extra: '✨', sound: 'hoot', size: .9),
  // Fierce
  'lion_roar': Actor(
    '🦁',
    Move.roar,
    0xF0A63A,
    extra: '🔥',
    sound: 'roar',
    seconds: 5.5,
    size: 1.5,
    fierce: true,
  ),
  'tiger': Actor(
    '🐅',
    Move.run,
    0xF07F2E,
    extra: '⚡',
    sound: 'growl',
    size: 1.2,
    fierce: true,
  ),
  'cheetah': Actor(
    '🐆',
    Move.run,
    0xE9C04F,
    extra: '💨',
    sound: 'whoosh',
    seconds: 4,
    size: 1.1,
    fierce: true,
  ),
  'wolf': Actor(
    '🐺',
    Move.roar,
    0x8FA6D9,
    extra: '🌕',
    sound: 'howl',
    seconds: 5.5,
    size: 1.3,
    fierce: true,
  ),
  'bear': Actor(
    '🐻',
    Move.stomp,
    0xB07A4A,
    extra: '🍯',
    sound: 'growl',
    seconds: 5.5,
    size: 1.2,
    fierce: true,
  ),
  'shark': Actor(
    '🦈',
    Move.swim,
    0x4FA7E0,
    extra: '🫧',
    sound: 'splash',
    seconds: 5.5,
    size: 1.2,
    fierce: true,
  ),
  'crocodile': Actor(
    '🐊',
    Move.run,
    0x5FB86A,
    extra: '💥',
    sound: 'snap',
    size: 1.2,
    fierce: true,
  ),
  'eagle': Actor(
    '🦅',
    Move.fly,
    0xD9B26A,
    extra: '🪶',
    sound: 'screech',
    size: 1.2,
    fierce: true,
  ),
  'dragon': Actor(
    '🐉',
    Move.fly,
    0xF0532D,
    extra: '🔥',
    sound: 'roar',
    seconds: 6.5,
    size: 1.6,
    fierce: true,
  ),
  'trex': Actor(
    '🦖',
    Move.stomp,
    0x6FBF5A,
    extra: '💥',
    sound: 'roar',
    seconds: 6.5,
    size: 1.6,
    fierce: true,
  ),
  'elephant': Actor(
    '🐘',
    Move.stomp,
    0xA9B4C9,
    extra: '💦',
    sound: 'trumpet',
    seconds: 6,
    size: 1.5,
  ),
  'horse_run': Actor(
    '🐎',
    Move.run,
    0xE0B25A,
    extra: '✨',
    sound: 'gallop',
    seconds: 4.8,
    size: 1.3,
  ),
  'dolphin': Actor(
    '🐬',
    Move.swim,
    0x6FC9F0,
    extra: '💙',
    sound: 'splash',
    seconds: 5.5,
  ),
  // Birds and more animals
  'parrot': Actor(
    '🦜',
    Move.fly,
    0x4FD07A,
    extra: '🪶',
    sound: 'squeak',
    size: 1,
  ),
  'flamingo': Actor(
    '🦩',
    Move.fly,
    0xFF8FB1,
    extra: '💗',
    sound: 'squeak',
    seconds: 5.5,
    size: 1.1,
  ),
  'dove': Actor(
    '🕊️',
    Move.fly,
    0xE6F0FF,
    extra: '🤍',
    sound: 'hoot',
    seconds: 5.5,
    size: 1,
  ),
  'swan': Actor(
    '🦢',
    Move.swim,
    0xF3F7FF,
    extra: '🤍',
    sound: 'splash',
    seconds: 6,
    size: 1.1,
    dive: false,
  ),
  'giraffe': Actor(
    '🦒',
    Move.stomp,
    0xE8B75A,
    extra: '🌿',
    sound: 'whoosh',
    seconds: 6.5,
    size: 1.6,
  ),
  'zebra': Actor(
    '🦓',
    Move.run,
    0xE6E6E6,
    extra: '✨',
    sound: 'gallop',
    herd: 2,
    size: 1.1,
  ),
  'deer': Actor(
    '🦌',
    Move.run,
    0xC9935A,
    extra: '🍃',
    sound: 'whoosh',
    seconds: 4.6,
    size: 1.2,
  ),
  'kangaroo': Actor(
    '🦘',
    Move.hop,
    0xD9965A,
    extra: '💥',
    sound: 'boing',
    size: 1.2,
  ),
  'squirrel': Actor(
    '🐿️',
    Move.hop,
    0xC77B45,
    extra: '🌰',
    sound: 'squeak',
    size: .8,
  ),
  'fox': Actor('🦊', Move.run, 0xF07A2E, extra: '🍂', sound: 'bark', size: 1),
  'turtle': Actor(
    '🐢',
    Move.run,
    0x6FBF5A,
    extra: '😂',
    sound: 'giggle',
    seconds: 7,
    size: .9,
  ),
  'whale': Actor(
    '🐋',
    Move.swim,
    0x4F8FE8,
    extra: '💦',
    sound: 'splash',
    seconds: 6.5,
    size: 1.7,
  ),
  // Vehicles
  'race_car': Actor(
    '🏎️',
    Move.drive,
    0xE8453C,
    sound: 'engine',
    seconds: 4.2,
    size: 1.3,
  ),
  'sports_car': Actor(
    '🚗',
    Move.drive,
    0x4F8FE8,
    sound: 'horn',
    seconds: 4.2,
    size: 1.1,
  ),
  'moto': Actor(
    '🏍️',
    Move.drive,
    0xF0913A,
    sound: 'engine',
    seconds: 4,
    size: 1.1,
  ),
  'fire_truck': Actor(
    '🚒',
    Move.drive,
    0xE8453C,
    sound: 'siren',
    seconds: 5,
    size: 1.2,
  ),
  'bicycle': Actor(
    '🚲',
    Move.drive,
    0x7FD6A0,
    extra: '🎵',
    sound: 'bell',
    seconds: 5,
    size: .9,
  ),
  'train': Actor(
    '🚂',
    Move.drive,
    0xC8923A,
    sound: 'choo',
    seconds: 6,
    size: 1.3,
  ),
  'plane': Actor(
    '✈️',
    Move.fly,
    0x9ADCF5,
    sound: 'jet',
    seconds: 5,
    size: 1.3,
    mirror: true,
  ),
  'helicopter': Actor(
    '🚁',
    Move.hover,
    0x8FB7FF,
    sound: 'heli',
    seconds: 6,
    size: 1.2,
  ),
  'rocket': Actor(
    '🚀',
    Move.rocket,
    0xFF8A3D,
    extra: '⭐',
    sound: 'rocket',
    seconds: 5,
    size: 1.4,
    turn: -math.pi / 4,
  ),
};

double? actorSeconds(String name) => actors[name]?.seconds;

/// How long a gift stays on the screen: the time the team set for it in the dashboard,
/// else its animal's own time, else 4.2 seconds.
double giftSeconds(String? effect, Object? chosen) {
  final set = chosen is num ? chosen.toDouble() : 0.0;
  if (set > 0) return set.clamp(2, 20).toDouble();
  return actors[effect]?.seconds ?? 4.2;
}

/// The sound a gift makes: the one the team chose for it, else its animal's own.
String giftSound(String? effect, String? chosen) => switch (chosen) {
  'none' => '',
  null || '' => actors[effect]?.sound ?? '',
  _ => chosen,
};

/// How much a gift moves in the gift list: a little for a cheap one, a lot for a precious one.
int giftTier(int price) => price < 50
    ? 0
    : price < 300
    ? 1
    : price < 2000
    ? 2
    : price < 10000
    ? 3
    : 4;

/// The movement of a gift's picture in the list at [t] seconds: an animal runs or hops on the spot,
/// a car shakes, a bird floats. Any other gift breathes, more and more with its price.
({double dx, double dy, double angle, double scale}) giftMotion(
  String? effect,
  int price,
  double t,
) {
  final tier = giftTier(price);
  final amp = .55 + tier * .2;
  final s = math.sin;
  final beat = (double speed) => s(t * speed).abs();
  switch (actors[effect]?.move) {
    case Move.run:
      return (
        dx: s(t * 3) * 2 * amp,
        dy: -beat(7) * 5 * amp,
        angle: .1 * amp * s(t * 7),
        scale: 1,
      );
    case Move.drive:
      final dash = _fract(t / 2.4);
      final push = dash < .2 ? -s(dash / .2 * math.pi) * 7 * amp : 0.0;
      return (
        dx: push + s(t * 40) * .7,
        dy: s(t * 33) * .6,
        angle: 0,
        scale: 1,
      );
    case Move.fly || Move.hover:
      return (
        dx: s(t * 1.3) * 2 * amp,
        dy: s(t * 2.6) * 4.5 * amp,
        angle: .1 * s(t * 2.6),
        scale: 1,
      );
    case Move.roar:
      final roar = math.pow(math.max(0, s(t * 1.7)), 6).toDouble();
      return (
        dx: roar * s(t * 60) * 1.6,
        dy: 0,
        angle: 0,
        scale: 1 + .16 * amp * roar,
      );
    case Move.hop:
      return (
        dx: 0,
        dy: -beat(4.5) * 8 * amp,
        angle: .08 * s(t * 4.5),
        scale: 1,
      );
    case Move.dance:
      return (
        dx: s(t * 4) * 3 * amp,
        dy: -beat(8) * 3 * amp,
        angle: .28 * amp * s(t * 4),
        scale: 1,
      );
    case Move.swim:
      return (
        dx: s(t * 2) * 3 * amp,
        dy: s(t * 4) * 3,
        angle: .18 * s(t * 2 + 1),
        scale: 1,
      );
    case Move.rocket:
      final lift = _fract(t / 2);
      return (
        dx: s(t * 45) * .6,
        dy: -(lift < .3 ? s(lift / .3 * math.pi) : 0) * 9 * amp,
        angle: 0,
        scale: 1,
      );
    case Move.stomp:
      return (
        dx: s(t * 2) * 2 * amp,
        dy: -beat(2.5) * 3 * amp,
        angle: .06 * s(t * 2.5),
        scale: 1,
      );
    case null:
      return (
        dx: 0,
        dy: s(t * 2) * (1.2 + tier * .6),
        angle: tier >= 1 ? .05 * tier * s(t * 1.6) : 0,
        scale: 1 + (tier >= 2 ? .025 * tier * s(t * 3) : 0),
      );
  }
}

/// Light behind a gift in the list, from none for a cheap one to a turning ring for a precious one.
void paintGiftAura(
  FxCanvas c,
  double w,
  double h,
  int price,
  int rgb,
  double t,
) {
  final tier = giftTier(price);
  if (tier < 2) return;
  final x = w / 2, y = h / 2, r = math.min(w, h) * .42;
  final breathe = .75 + .25 * math.sin(t * 2.2);
  c.glow(x, y, r * 1.25, r * 1.25, rgb, .16 * tier * breathe);
  if (tier < 3) return;
  c.ring(x, y, r, 1.6, [rgb, 0xFFF3D1, rgb, 0xFFFFFF, rgb], t * 1.4, .55);
  final sparks = tier == 3 ? 3 : 5;
  for (var i = 0; i < sparks; i++) {
    final a = t * 1.6 + i / sparks * _tau;
    final pulse = .5 + .5 * math.sin(t * 5 + i * 2);
    c.shape(
      FxShape.spark,
      x + math.cos(a) * r,
      y + math.sin(a) * r,
      7 * pulse + 3,
      a,
      1,
      0xFFF3D1,
      .9 * pulse,
    );
  }
}

void _picture(
  FxCanvas c,
  Actor a,
  double x,
  double y,
  double size,
  double alpha, [
  double angle = 0,
]) => _sink != null
    ? _sink!(ActorPose(x, y, size, angle, alpha))
    : c.text(
        a.emoji,
        x,
        y,
        size,
        0xFFFFFF,
        alpha,
        angle: angle + a.turn,
        mirror: a.mirror,
      );

/// Little pictures that rise around the stage and fade.
void _floaters(
  FxCanvas c,
  String what,
  double w,
  double h,
  double t,
  double power,
  double u, [
  int n = 8,
]) {
  if (what.isEmpty) return;
  for (var i = 0; i < n; i++) {
    final p = _fract(t * (.22 + .12 * _rnd(i, 7)) + _rnd(i, 8));
    final x = w * (.08 + .84 * _place(i + 3)) + math.sin(t * 2 + i) * 10 * u;
    final y = h * (.92 - .75 * p);
    c.text(
      what,
      x,
      y,
      (20 + 14 * _rnd(i, 9)) * u,
      0xFFFFFF,
      power * _life(p, .2) * .9,
      angle: .3 * math.sin(t * 1.5 + i),
    );
  }
}

/// Puffs of dust or smoke behind something moving to the left.
void _puffs(
  FxCanvas c,
  double x,
  double y,
  double t,
  double size,
  int rgb,
  double alpha, [
  int n = 6,
]) {
  for (var k = 0; k < n; k++) {
    final p = _fract(t * 2.2 + k / n);
    c.glow(
      x + p * size * 1.6,
      y - p * size * .35,
      size * (.12 + .3 * p),
      size * (.1 + .22 * p),
      rgb,
      alpha * (1 - p) * .55,
    );
  }
}

void _speedLines(
  FxCanvas c,
  double x,
  double y,
  double size,
  double t,
  int rgb,
  double alpha,
) {
  for (var k = 0; k < 5; k++) {
    final len =
        size * (.6 + .5 * _rnd(k, 3)) * (.7 + .3 * math.sin(t * 20 + k));
    final yy = y + (k - 2) * size * .16;
    final start = x + size * .55 + _rnd(k, 4) * size * .3;
    c.line(start, yy, start + len, yy, 2.4, rgb, alpha * .55);
  }
}

/// Where a crossing is at [q] (0 → 1): from just outside the right edge to just outside the left.
double _across(double w, double size, double q) =>
    w + size - (w + size * 2) * q;

bool _paintActor(
  FxCanvas c,
  String name,
  double w,
  double h,
  double t,
  double power,
  double u,
) {
  final a = actors[name];
  if (a == null) return false;
  final size = 112 * u * a.size;
  final p = _clamp(t / (_length ?? a.seconds));
  final tt = t;
  c.glow(
    w / 2,
    h * .58,
    w * .8,
    h * .42,
    a.tint,
    (a.fierce ? .26 : .17) * power,
  );
  if (a.fierce) c.glow(w / 2, h, w * .9, h * .3, 0x8A1E1E, .22 * power);
  switch (a.move) {
    case Move.run:
      final q = _clamp((p - .03) / .9);
      for (var i = 0; i < a.herd; i++) {
        final qi = q - i * .085;
        if (qi <= 0 || qi >= 1) continue;
        var x = _across(w, size, qi);
        var y =
            h * .62 - (math.sin(tt * 9 + i * 1.3)).abs() * size * .22 * _calm;
        if (a.fierce) {
          // A leap in the middle of the run.
          final leap = _clamp((qi - .38) / .24);
          y -= math.sin(leap * math.pi) * size * 1.1;
          x -= math.sin(leap * math.pi) * size * .15;
        }
        _puffs(
          c,
          x + size * .35,
          h * .62 + size * .38,
          tt + i * .3,
          size,
          0xD9C3A0,
          power,
        );
        if (a.herd == 1) _speedLines(c, x, y, size, tt, a.tint, power);
        _picture(c, a, x, y, size, power, .12 * _calm * math.sin(tt * 9 + i));
      }
      if (a.fierce) {
        // Three claw marks as it passes.
        final mark = _clamp((p - .45) / .1) * _clamp((.85 - p) / .2);
        for (var k = 0; k < 3; k++) {
          final x = w * (.36 + k * .1);
          c.line(
            x,
            h * .3,
            x - w * .12,
            h * .48,
            5 * u,
            0xFFF3D1,
            power * mark * .8,
          );
          c.line(
            x,
            h * .3,
            x - w * .12,
            h * .48,
            12 * u,
            a.tint,
            power * mark * .25,
          );
        }
      }
    case Move.drive:
      final q = _clamp((p - .02) / .86);
      final along =
          q +
          .12 *
              math.sin(
                q * _tau,
              ); // fast in, a slow show in the middle, fast out
      final road = h * .66;
      c.box(
        w / 2,
        road + size * .48,
        w * 1.2,
        10 * u,
        4,
        0,
        0x2A2F3D,
        power * .7,
      );
      for (var k = 0; k < 8; k++) {
        final x = _fract(k / 8 + tt * 1.4) * (w + 80 * u) - 40 * u;
        c.box(x, road + size * .48, 34 * u, 3 * u, 2, 0, 0xF8DE9A, power * .7);
      }
      final x = _across(w, size, along);
      final y = road + math.sin(tt * 55) * 1.4 * u * _calm;
      c.glow(
        x - size * .6,
        y + size * .1,
        size * .7,
        size * .25,
        0xFFF3D1,
        power * .35,
      ); // headlights
      if (name == 'fire_truck') {
        final flash = math.sin(tt * 14) > 0;
        c.glow(
          x,
          y - size * .5,
          size * .6,
          size * .4,
          flash ? 0xFF3B3B : 0x3B7BFF,
          power * .7,
        );
      }
      if (name == 'train') {
        for (var k = 0; k < 6; k++) {
          final sp = _fract(tt * .9 + k / 6);
          c.glow(
            x - size * .25 + sp * size * 1.4,
            y - size * .55 - sp * size * .9,
            size * (.12 + .25 * sp),
            size * (.1 + .2 * sp),
            0xE6E9F0,
            power * (1 - sp) * .6,
          );
        }
      } else {
        _puffs(
          c,
          x + size * .45,
          y + size * .3,
          tt,
          size * .8,
          0xB8BEC9,
          power,
        );
      }
      _speedLines(c, x, y, size, tt, a.tint, power);
      _picture(c, a, x, y, size, power);
    case Move.fly:
      final q = _clamp((p - .03) / .9);
      double fx(double k) => _across(w, size, k);
      double fy(double k) => h * .36 + math.sin(k * _tau) * h * .1;
      if (name == 'unicorn') {
        const rainbow = [
          0xFF5A5A,
          0xFF9F43,
          0xFFE15A,
          0x6FD67A,
          0x5FB8F0,
          0xB58BF5,
        ];
        for (var band = 0; band < rainbow.length; band++) {
          for (var k = 0; k < 14; k++) {
            final k1 = q - k * .02, k2 = q - (k + 1) * .02;
            if (k2 < 0) break;
            final off = (band - 2.5) * 5 * u;
            c.line(
              fx(k1),
              fy(k1) + off + size * .2,
              fx(k2),
              fy(k2) + off + size * .2,
              5 * u,
              rainbow[band],
              power * (1 - k / 14) * .8,
            );
          }
        }
      } else {
        for (var k = 1; k < 12; k++) {
          final kq = q - k * .018;
          if (kq < 0) break;
          c.dot(
            fx(kq) + size * .2,
            fy(kq),
            (5 - k * .35) * u,
            a.tint,
            power * (1 - k / 12) * .8,
          );
        }
      }
      final x = fx(q), y = fy(q) + math.sin(tt * 10) * 4 * u * _calm;
      if (name == 'dragon') {
        final breath = _clamp((q - .3) / .08) * _clamp((.7 - q) / .08);
        for (var k = 0; k < 9; k++) {
          final d = _fract(tt * 2.4 + k / 9);
          c.glow(
            x - size * (.5 + d * 1.6),
            y + size * (.1 + d * .3),
            size * (.12 + d * .35),
            size * (.1 + d * .25),
            d < .4 ? 0xFFE08A : 0xF0532D,
            power * breath * (1 - d),
          );
        }
      }
      _picture(c, a, x, y, size, power, .1 * _calm * math.sin(tt * 10));
    case Move.hover:
      final come = _clamp(p / .3), go = _clamp((p - .72) / .28);
      final x =
          w * 1.25 -
          w * .75 * (1 - math.pow(1 - come, 3).toDouble()) -
          w * .9 * go * go;
      final y = h * .38 + math.sin(tt * 3) * 10 * u;
      for (var k = 0; k < 6; k++) {
        final d = _fract(tt * 1.8 + k / 6);
        c.line(
          x - size * .5 + k * size * .2,
          y + size * (.6 + d),
          x - size * .55 + k * size * .2,
          y + size * (.75 + d),
          2 * u,
          0xDCE6F5,
          power * (1 - d) * .5,
        );
      }
      c.line(
        x - size * .6,
        y - size * .5,
        x + size * .6,
        y - size * .5,
        3 * u,
        0xFFFFFF,
        power * (math.sin(tt * 50) > 0 ? .7 : .2),
      );
      _picture(c, a, x, y, size, power, -.08 + .04 * math.sin(tt * 3));
    case Move.roar:
      final grow = _clamp(p / .18), fade = _clamp((1 - p) / .14);
      final pop = grow < 1 ? 1 + .25 * math.sin(grow * math.pi) : 1.0;
      final roaring = _clamp((p - .22) / .05) * _clamp((.78 - p) / .08);
      final x = w / 2 + math.sin(tt * 70) * 5 * u * roaring;
      final y = h * .5 + (1 - grow) * h * .3;
      for (var k = 0; k < 5; k++) {
        final rp = _fract(tt * .95 + k / 5);
        final r = size * .45 + rp * math.max(w, h) * .55;
        c.ring(
          x,
          y,
          r,
          (10 - 7 * rp) * u,
          [a.tint, 0xFFF3D1, a.tint],
          rp * 3,
          power * roaring * (1 - rp) * .55,
        );
      }
      for (var k = 0; k < 12; k++) {
        final ang = k / 12 * _tau + tt * .3;
        final len = (.35 + .25 * math.sin(tt * 20 + k)) * w;
        c.line(
          x + math.cos(ang) * size * .7,
          y + math.sin(ang) * size * .7,
          x + math.cos(ang) * len,
          y + math.sin(ang) * len,
          3 * u,
          0xFFF3D1,
          power * roaring * .18,
        );
      }
      _picture(
        c,
        a,
        x,
        y,
        size * grow * pop * math.max(.6, fade),
        power * fade,
      );
    case Move.hop:
      final q = _clamp((p - .03) / .9);
      for (var i = 0; i < a.herd; i++) {
        final qi = q - i * .12;
        if (qi <= 0 || qi >= 1) continue;
        final hops = qi * 5;
        final up = math.sin(_fract(hops) * math.pi);
        final x = _across(w, size, qi);
        final y = h * .64 - up * size * .9;
        if (up < .25)
          c.glow(
            x,
            h * .64 + size * .42,
            size * .45,
            size * .08,
            0x000000,
            power * .25,
          );
        _picture(
          c,
          a,
          x,
          y,
          size,
          power,
          -.25 * _calm * math.cos(_fract(hops) * math.pi),
        );
      }
    case Move.dance:
      final grow = _clamp(p / .15), fade = _clamp((1 - p) / .14);
      final x = w / 2 + math.sin(tt * 3.5) * w * .2;
      final y = h * .55 - (math.sin(tt * 7)).abs() * size * .35 * _calm;
      c.glow(
        w / 2,
        h * .55 + size * .5,
        size,
        size * .16,
        0x000000,
        power * .2,
      );
      for (var k = 0; k < 6; k++) {
        final ang = tt * 1.2 + k / 6 * _tau;
        c.shape(
          FxShape.star,
          w / 2 + math.cos(ang) * w * .38,
          h * .5 + math.sin(ang) * h * .18,
          12 * u,
          ang,
          1,
          _party[k],
          power * .7,
        );
      }
      _picture(
        c,
        a,
        x,
        y,
        size * grow * math.max(.5, fade),
        power * fade,
        .35 * _calm * math.sin(tt * 7),
      );
    case Move.swim:
      final water = h * .7;
      for (var band = 0; band < 3; band++) {
        for (var k = 0; k < 24; k++) {
          final x1 = w * k / 24, x2 = w * (k + 1) / 24;
          double wave(double x) =>
              water +
              band * 14 * u +
              math.sin(x / w * 9 + tt * 3 + band) * 6 * u;
          c.line(
            x1,
            wave(x1),
            x2,
            wave(x2),
            3 * u,
            band == 0 ? 0xBDEBFF : 0x4FA7E0,
            power * (.7 - band * .2),
          );
        }
      }
      final q = _clamp((p - .03) / .9);
      final jump = a.dive ? _clamp((q - .35) / .3) : 0.0;
      final arc = math.sin(jump * math.pi);
      final x = _across(w, size, q);
      final y = water + size * .1 - arc * size * 1.5 + math.sin(tt * 4) * 4 * u;
      if (jump > 0 && jump < .15 || jump > .85 && jump < 1) {
        for (var k = 0; k < 10; k++) {
          final sp = _rnd(k, 3);
          c.dot(
            x + (sp - .5) * size,
            water - _rnd(k, 4) * size * .7 * (1 - arc),
            (3 + 4 * sp) * u,
            0xDFF5FF,
            power * .8,
          );
        }
      }
      final tilt = jump > 0 && jump < 1 ? -math.cos(jump * math.pi) * .6 : 0.0;
      _picture(c, a, x, y, size, power, tilt);
    case Move.rocket:
      final lift = _clamp((p - .12) / .8);
      final x = w / 2 + math.sin(tt * 45) * 1.6 * u;
      final y = h * .78 - lift * lift * (h * .78 + size * 1.6);
      for (var k = 0; k < 10; k++) {
        final d = _fract(tt * 3 + k / 10);
        c.glow(
          x + (_rnd(k, 2) - .5) * size * .3 * d,
          y + size * (.45 + d * 1.4),
          size * (.16 + .22 * d),
          size * (.22 + .3 * d),
          d < .35 ? 0xFFE08A : 0xFF7A3D,
          power * (1 - d) * .8,
        );
      }
      if (lift < .4)
        _puffs(
          c,
          w / 2 - size * .9,
          h * .78 + size * .55,
          tt,
          size,
          0xD5DAE3,
          power * (1 - lift * 2.5),
          8,
        );
      for (var k = 0; k < 14; k++) {
        final sx = w * _place(k),
            sy = _fract(_rnd(k, 5) + tt * (.6 + lift)) * h;
        c.line(
          sx,
          sy,
          sx,
          sy + 30 * u * (.3 + lift),
          2 * u,
          0xFFFFFF,
          power * .35 * lift,
        );
      }
      _picture(c, a, x, y, size, power);
    case Move.stomp:
      final q = _clamp((p - .03) / .92);
      final step = tt * 1.7;
      final land = 1 - _fract(step); // 1 just after a foot comes down
      final shake = math.pow(land, 8).toDouble();
      final x = _across(w, size, q) + math.sin(tt * 80) * 4 * u * shake;
      final y = h * .6 - math.sin(_fract(step) * math.pi) * size * .08;
      c.glow(
        w / 2,
        h * .62 + size * .55,
        w * .7,
        size * .25,
        0xD9C3A0,
        power * .45 * shake,
      );
      _puffs(c, x + size * .3, h * .6 + size * .45, tt, size, 0xC8B08A, power);
      if (name == 'trex' && p > .4 && p < .62) {
        final rp = _fract(tt * 1.4);
        c.ring(
          x - size * .4,
          y - size * .2,
          size * .3 + rp * w * .5,
          8 * u * (1 - rp),
          [a.tint, 0xFFF3D1, a.tint],
          rp,
          power * (1 - rp) * .6,
        );
      }
      _picture(c, a, x, y, size, power, .05 * _calm * math.sin(step * math.pi));
  }
  _floaters(c, a.extra, w, h, tt, power * .9, u, a.fierce ? 6 : 9);
  return true;
}

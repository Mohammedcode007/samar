import 'dart:math' as math;

import '../fx/engine.dart';

const _tau = math.pi * 2;
double _clamp(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);
double _ease(double v) => 1 - math.pow(1 - _clamp(v), 3).toDouble();
double _rnd(int i, int salt) {
  final v = math.sin(i * 12.9898 + salt * 78.233) * 43758.5453;
  return v - v.floorToDouble();
}

void _confetti(FxCanvas c, double x, double y, double r, double p) {
  if (p <= 0 || p >= 1) return;
  const colors = [0xF2C12E, 0xE5484D, 0x2FA36B, 0x3F7FE8, 0xFFFFFF];
  for (var i = 0; i < 22; i++) {
    final a = i / 22 * _tau + _rnd(i, 3);
    final d = r * _ease(p) * (.5 + _rnd(i, 5) * .7);
    c.shape(
      i.isEven ? FxShape.paper : FxShape.star,
      x + math.cos(a) * d,
      y + math.sin(a) * d + p * p * r * .6,
      r * .09 * (1 - p * .6),
      p * 6 + i,
      1,
      colors[i % colors.length],
      1 - p,
    );
  }
}

// =====================================================================================
// Billiards
// =====================================================================================

/// The size of the table in its own units, as on the server (rules/pool.js).
const poolW = 2.0, poolH = 1.0, poolR = .026;
const poolPockets = [
  (0.0, 0.0), (1.0, -0.012), (2.0, 0.0), //
  (0.0, 1.0), (1.0, 1.012), (2.0, 1.0),
];

/// Seconds the cue takes to pull back and strike before the balls move.
const poolStrike = .35;

const _ballColors = {
  1: 0xF2C12E, 2: 0x2C5BD6, 3: 0xD63B2C, 4: 0x6B3FA0, //
  5: 0xEE7B1F, 6: 0x1E8B4C, 7: 0x8A2433, 8: 0x151515,
};
int poolColor(int id) =>
    id == 0 ? 0xF7F3E8 : _ballColors[id > 8 ? id - 8 : id]!;

/// How the table sits on the screen: along its length from top to bottom on a tall space, else from side to side.
class PoolLayout {
  PoolLayout(double width, double height) : upright = height / width > 1.25 {
    final rails = .07;
    final long = poolW + rails * 2, short = poolH + rails * 2;
    scale = upright
        ? math.min(width / short, height / long)
        : math.min(width / long, height / short);
    rail = rails * scale;
    size = upright
        ? (w: short * scale, h: long * scale)
        : (w: long * scale, h: short * scale);
  }
  final bool upright;
  late final double scale, rail;
  late final ({double w, double h}) size;

  /// Screen place of a point of the table.
  (double, double) at(double x, double y) => upright
      ? (rail + y * scale, rail + x * scale)
      : (rail + x * scale, rail + y * scale);

  /// Table place of a point of the screen.
  (double, double) back(double sx, double sy) => upright
      ? ((sy - rail) / scale, (sx - rail) / scale)
      : ((sx - rail) / scale, (sy - rail) / scale);

  /// A direction on the table drawn on the screen.
  double angleOnScreen(double a) =>
      upright ? math.atan2(math.cos(a), math.sin(a)) : a;
}

typedef PoolBall = ({int id, double x, double y, bool inside});

/// Where every ball is at [dt] seconds into the shot [paths] (frames of the server), and how far a potted
/// ball has gone into its pocket (0 → 1).
List<(PoolBall, double)> poolBallsAt(
  List<PoolBall> rest,
  Map<int, List<int>> paths,
  Map<int, int> pots,
  int fps,
  double dt,
) {
  final f = (dt - poolStrike) * fps;
  return [
    for (final b in rest)
      () {
        final path = paths[b.id];
        if (path == null || f <= 0) {
          if (path != null) {
            return (
              (id: b.id, x: path[0] / 1000, y: path[1] / 1000, inside: false),
              0.0,
            );
          }
          return (b, b.inside ? 1.0 : 0.0);
        }
        final count = path.length ~/ 2;
        final i = f.floor().clamp(0, count - 1);
        final j = math.min(i + 1, count - 1);
        final k = (f - i).clamp(0.0, 1.0);
        final x = (path[i * 2] + (path[j * 2] - path[i * 2]) * k) / 1000;
        final y =
            (path[i * 2 + 1] + (path[j * 2 + 1] - path[i * 2 + 1]) * k) / 1000;
        final pot = pots[b.id];
        final sink = pot == null ? 0.0 : _clamp((f - pot + 1) / 6);
        return (
          (id: b.id, x: x, y: y, inside: pot != null && f >= pot + 5),
          sink,
        );
      }(),
  ];
}

/// Seconds a shot with [frames] takes on the screen.
double poolShotSeconds(int frames, int fps) => poolStrike + frames / fps;

/// The first thing the white ball meets going in direction [a]: a ball, or a cushion.
({double x, double y, int? ball, double tx, double ty}) poolAim(
  List<PoolBall> balls,
  double cx,
  double cy,
  double a,
) {
  final dx = math.cos(a), dy = math.sin(a);
  var best = double.infinity;
  int? hit;
  for (final b in balls) {
    if (b.id == 0 || b.inside) continue;
    final ox = cx - b.x, oy = cy - b.y;
    final bq = ox * dx + oy * dy;
    final cq = ox * ox + oy * oy - 4 * poolR * poolR;
    final disc = bq * bq - cq;
    if (disc < 0) continue;
    final t = -bq - math.sqrt(disc);
    if (t > 0 && t < best) {
      best = t;
      hit = b.id;
    }
  }
  for (final t in [
    if (dx > 0) (poolW - poolR - cx) / dx,
    if (dx < 0) (poolR - cx) / dx,
    if (dy > 0) (poolH - poolR - cy) / dy,
    if (dy < 0) (poolR - cy) / dy,
  ]) {
    if (t > 0 && t < best) {
      best = t;
      hit = null;
    }
  }
  final gx = cx + dx * best, gy = cy + dy * best;
  if (hit == null) return (x: gx, y: gy, ball: null, tx: 0, ty: 0);
  final b = balls.firstWhere((b) => b.id == hit);
  final nx = b.x - gx, ny = b.y - gy, n = math.sqrt(nx * nx + ny * ny);
  return (x: gx, y: gy, ball: hit, tx: nx / n, ty: ny / n);
}

void _poolBall(FxCanvas c, double x, double y, double r, int id, double alpha) {
  if (alpha <= 0 || r <= .5) return;
  c.dot(
    x + r * .18,
    y + r * .28,
    r * 1.02,
    0x000000,
    .35 * alpha,
  ); // its shadow on the cloth
  final color = poolColor(id);
  if (id > 8) {
    c.dot(x, y, r, 0xF7F3E8, alpha);
    c.box(x, y, r * 1.96, r * 1.05, r * .45, 0, color, alpha);
  } else {
    c.dot(x, y, r, color, alpha);
  }
  if (id != 0) {
    c.dot(x, y, r * .46, 0xFFFFFF, alpha);
    c.text('$id', x, y + r * .02, r * .62, 0x111111, alpha);
  }
  c.ring(x, y, r * .93, r * .14, const [0x000000, 0x000000], 0, .18 * alpha);
  c.dot(
    x - r * .38,
    y - r * .42,
    r * .3,
    0xFFFFFF,
    .55 * alpha,
  ); // the shine of the lamp
}

/// The table, the balls (moving along [paths] during a shot), and, while aiming, the cue and its guide.
void paintPool(
  FxCanvas c,
  PoolLayout l,
  List<PoolBall> balls,
  double t,
  double dt, {
  Map<int, List<int>> paths = const {},
  Map<int, int> pots = const {},
  int fps = 25,
  double? shotAngle,
  double shotPower = 0,
  double? aim,
  double power = .6,
  bool inHand = false,
  bool won = false,
}) {
  final w = l.size.w, h = l.size.h;
  // Wood, then the cloth with a pool of light in the middle.
  c.box(w / 2, h / 2, w, h, l.rail * .9, 0, 0x5A2E17, 1);
  c.box(
    w / 2,
    h / 2,
    w - l.rail * .5,
    h - l.rail * .5,
    l.rail * .7,
    0,
    0x7A4022,
    1,
  );
  c.box(
    w / 2,
    h / 2,
    w - l.rail * 1.5,
    h - l.rail * 1.5,
    l.rail * .3,
    0,
    0x0E6B3D,
    1,
  );
  c.box(w / 2, h / 2, w - l.rail * 2, h - l.rail * 2, 4, 0, 0x138A4E, 1);
  c.glow(w / 2, h / 2, w * .55, h * .5, 0x5FE39A, .28);
  // The diamonds on the rails, and the head string.
  for (var i = 1; i < 8; i++) {
    if (i == 4) continue;
    final (ax, ay) = l.at(i / 4, -.035);
    final (bx, by) = l.at(i / 4, poolH + .035);
    c.dot(ax, ay, l.scale * .007, 0xF8E9C0, .9);
    c.dot(bx, by, l.scale * .007, 0xF8E9C0, .9);
  }
  for (var i = 1; i < 4; i++) {
    final (ax, ay) = l.at(-.035, i / 4);
    final (bx, by) = l.at(poolW + .035, i / 4);
    c.dot(ax, ay, l.scale * .007, 0xF8E9C0, .9);
    c.dot(bx, by, l.scale * .007, 0xF8E9C0, .9);
  }
  {
    final (ax, ay) = l.at(.5, 0);
    final (bx, by) = l.at(.5, poolH);
    c.line(ax, ay, bx, by, 1, 0xFFFFFF, .12);
  }
  for (final (px, py) in poolPockets) {
    final (sx, sy) = l.at(px, py);
    c.dot(sx, sy, l.scale * .058, 0x2B1407, 1);
    c.dot(sx, sy, l.scale * .048, 0x050302, 1);
  }

  final now = paths.isEmpty
      ? [for (final b in balls) (b, b.inside ? 1.0 : 0.0)]
      : poolBallsAt(balls, paths, pots, fps, dt);
  final r = poolR * l.scale;

  // The cue: pulled back and thrust during a shot, following the finger while aiming.
  final cue = now.where((e) => e.$1.id == 0).firstOrNull?.$1;
  final stickAngle = shotAngle ?? aim;
  if (cue != null && !cue.inside && stickAngle != null) {
    final striking = shotAngle != null;
    final p = striking ? _clamp(dt / poolStrike) : 0.0;
    final gone = striking && dt > poolStrike + .25;
    if (!gone) {
      final back = striking
          ? (p < .6
                ? .03 + .09 * shotPower * (p / .6)
                : .12 * shotPower * (1 - (p - .6) / .4))
          : .03 + .1 * power;
      final a = l.angleOnScreen(stickAngle);
      final (cx, cy) = l.at(cue.x, cue.y);
      final tipX = cx - math.cos(a) * (r + back * l.scale);
      final tipY = cy - math.sin(a) * (r + back * l.scale);
      final len = l.scale * .9;
      final endX = tipX - math.cos(a) * len, endY = tipY - math.sin(a) * len;
      c.line(tipX + 2, tipY + 3, endX + 2, endY + 3, r * .55, 0x000000, .25);
      c.line(tipX, tipY, endX, endY, r * .55, 0xC8955A, 1);
      final grip = .62;
      c.line(
        tipX - math.cos(a) * len * grip,
        tipY - math.sin(a) * len * grip,
        endX,
        endY,
        r * .7,
        0x2A1A10,
        1,
      );
      c.line(
        tipX,
        tipY,
        tipX - math.cos(a) * r * .6,
        tipY - math.sin(a) * r * .6,
        r * .5,
        0x3B7BD6,
        1,
      );
    }
  }

  // The guide while aiming: the white's way, a faint ball where it meets, and where that ball would go.
  if (aim != null && cue != null && paths.isEmpty) {
    final hit = poolAim(balls, cue.x, cue.y, aim);
    final (ax, ay) = l.at(cue.x, cue.y);
    final (bx, by) = l.at(hit.x, hit.y);
    final dist = math.sqrt((bx - ax) * (bx - ax) + (by - ay) * (by - ay));
    final dashes = (dist / 8).floor();
    for (var i = 0; i < dashes; i += 2) {
      final s0 = i / dashes, s1 = math.min(1.0, (i + 1) / dashes);
      c.line(
        ax + (bx - ax) * s0,
        ay + (by - ay) * s0,
        ax + (bx - ax) * s1,
        ay + (by - ay) * s1,
        1.6,
        0xFFFFFF,
        .7,
      );
    }
    c.ring(bx, by, r, 1.2, const [0xFFFFFF, 0xFFFFFF], 0, .8);
    if (hit.ball != null) {
      final b = balls.firstWhere((b) => b.id == hit.ball);
      final (tx, ty) = l.at(b.x, b.y);
      final (ex, ey) = l.at(b.x + hit.tx * .3, b.y + hit.ty * .3);
      c.line(
        tx,
        ty,
        ex,
        ey,
        2,
        poolColor(b.id) == 0x151515 ? 0xFFFFFF : poolColor(b.id),
        .85,
      );
    }
  }

  for (final (b, sink) in now) {
    if (b.inside && sink >= 1) continue;
    final (sx, sy) = l.at(b.x, b.y);
    _poolBall(c, sx, sy, r * (1 - sink * .55), b.id, 1 - sink * .8);
  }

  if (inHand && cue != null && paths.isEmpty) {
    final (sx, sy) = l.at(cue.x, cue.y);
    c.ring(
      sx,
      sy,
      r * 1.7 + math.sin(t * 5) * 2,
      2,
      const [0xFFFFFF, 0xF2C12E, 0xFFFFFF],
      t,
      .8,
    );
  }
  if (won) _confetti(c, w / 2, h / 2, math.min(w, h) * .6, (dt - 1) / 2.2);
}

// =====================================================================================
// Hopscotch
// =====================================================================================

/// The chalk squares from the bottom: (row, column), where a single square takes both columns.
const _hopSquares = {
  1: (0, -1), 2: (1, -1), 3: (2, -1), 4: (3, 0), 5: (3, 1), //
  6: (4, -1), 7: (5, 0), 8: (5, 1), 9: (6, -1), 10: (7, -1),
};
const hopThrow = 1.3, hopHop = .42, hopFall = .9;
const hopColors = [0xE5484D, 0x3F7FE8, 0x2FA36B, 0xF2B93B, 0xB04FD8, 0xEE7B1F];

/// The squares walked on a trip with the stone on [stone] (as on the server).
List<int> hopTrip(int stone) {
  final up = [
    for (var n = 1; n <= 10; n++)
      if (n != stone) n,
  ];
  return [...up, ...up.reversed.skip(1)];
}

class HopLayout {
  HopLayout(this.w, this.h) {
    cell = math.min(w / 3.2, h / 10.2);
    left = w / 2 - cell;
    bottom = h - cell * 1.6;
  }
  final double w, h;
  late final double cell, left, bottom;

  /// The middle of square [n]; 0 is the start line, 11 is past the top.
  (double, double) centre(int n) {
    if (n <= 0) return (w / 2, bottom + cell * .95);
    if (n > 10) return (w / 2, bottom - cell * 8.3);
    final (row, col) = _hopSquares[n]!;
    final y = bottom - row * cell - cell / 2;
    final x = col < 0 ? w / 2 : left + col * cell + cell / 2;
    return (x, y);
  }
}

void _kid(
  FxCanvas c,
  double x,
  double y,
  double s,
  int color, {
  double lean = 0,
  bool oneLeg = true,
  double alpha = 1,
  double arms = 0,
}) {
  // The figure leans by [lean] (radians) around its feet at (x, y).
  (double, double) p(double dx, double dy) => (
    x + dx * math.cos(lean) - dy * math.sin(lean),
    y + dx * math.sin(lean) + dy * math.cos(lean),
  );
  final (hx, hy) = p(0, -s * .95);
  final (bx, by) = p(0, -s * .6);
  final (wx, wy) = p(0, -s * .32);
  final (fx1, fy1) = p(-s * .1, 0);
  final (fx2, fy2) = oneLeg ? p(s * .16, -s * .16) : p(s * .12, 0);
  final (ax1, ay1) = p(-s * .3, -s * (.62 + arms * .25));
  final (ax2, ay2) = p(s * .3, -s * (.62 + arms * .25));
  c.dot(x, y + 1, s * .22, 0x000000, .18 * alpha);
  c.line(wx, wy, fx1, fy1, s * .09, 0x2A2A3A, alpha);
  c.line(wx, wy, fx2, fy2, s * .09, 0x2A2A3A, alpha);
  c.line(bx, by, ax1, ay1, s * .08, 0xF1C27D, alpha);
  c.line(bx, by, ax2, ay2, s * .08, 0xF1C27D, alpha);
  c.line(bx, by - s * .06, wx, wy, s * .22, color, alpha);
  c.dot(hx, hy, s * .17, 0xF1C27D, alpha);
  c.dot(hx - s * .05, hy - s * .02, s * .025, 0x222222, alpha);
  c.dot(hx + s * .05, hy - s * .02, s * .025, 0x222222, alpha);
  c.box(
    hx,
    hy - s * .13,
    s * .3,
    s * .08,
    s * .04,
    lean,
    color,
    alpha,
  ); // a cap in the player's color
}

void _stone(FxCanvas c, double x, double y, double s, double alpha) {
  c.dot(x + s * .1, y + s * .15, s * .42, 0x000000, .25 * alpha);
  c.glow(x, y, s * .5, s * .36, 0x9A9A9A, alpha);
  c.dot(x, y, s * .32, 0x8C8C8C, alpha);
  c.dot(x - s * .1, y - s * .08, s * .12, 0xD8D8D8, alpha);
}

typedef HopThrow = ({int seat, int target, int landed, int? fell, bool done});

/// The pavement, the chalk squares, the players waiting at the start, and the last throw played out.
void paintHop(
  FxCanvas c,
  double w,
  double h,
  List<int> at,
  List<bool> out,
  int turn,
  double t,
  double dt, {
  HopThrow? move,
}) {
  final l = HopLayout(w, h);
  final s = l.cell;
  // Pavement stones, then the chalk.
  c.box(w / 2, h / 2, w, h, 14, 0, 0x8E8A86, 1);
  for (var i = 0; i < 40; i++) {
    c.dot(_rnd(i, 1) * w, _rnd(i, 2) * h, 1 + _rnd(i, 3) * 2, 0x6E6A66, .5);
  }
  for (var n = 1; n <= 10; n++) {
    final (x, y) = l.centre(n);
    final mineNext = turn >= 0 && turn < at.length && at[turn] + 1 == n;
    c.box(
      x,
      y,
      s - 2,
      s - 2,
      3,
      0,
      mineNext ? 0xFFF2B0 : 0xFFFFFF,
      mineNext ? .18 + .08 * math.sin(t * 4) : .06,
    );
    for (final (dx, dy, ex, ey) in [
      (-1.0, -1.0, 1.0, -1.0),
      (1.0, -1.0, 1.0, 1.0),
      (1.0, 1.0, -1.0, 1.0),
      (-1.0, 1.0, -1.0, -1.0),
    ]) {
      c.line(
        x + dx * s / 2,
        y + dy * s / 2,
        x + ex * s / 2,
        y + ey * s / 2,
        3,
        0xFFFFFF,
        .85,
      );
    }
    c.text('$n', x, y, s * .42, 0xFFFFFF, .9);
  }
  // The arch at the top, and the line to start from.
  final (tx, ty) = l.centre(10);
  c.ring(tx, ty - s * .5, s * .55, 3, const [0xFFFFFF, 0xFFFFFF], 0, .5);
  c.line(
    w / 2 - s * 1.3,
    l.bottom + s * .3,
    w / 2 + s * 1.3,
    l.bottom + s * .3,
    3,
    0xFFFFFF,
    .8,
  );

  final m = move;
  // Players who are not playing the throw wait at the start line, each with the square they reached.
  final waiting = [
    for (var i = 0; i < at.length; i++)
      if (!out[i] && i != (m?.seat ?? turn)) i,
  ];
  for (final (k, i) in waiting.indexed) {
    final x = w / 2 + (k - (waiting.length - 1) / 2) * s * .55;
    _kid(
      c,
      x,
      l.bottom + s * 1.45,
      s * .55,
      hopColors[i % hopColors.length],
      oneLeg: false,
      alpha: .9,
    );
  }

  final seat = m?.seat ?? turn;
  if (seat < 0 || seat >= at.length) return;
  final color = hopColors[seat % hopColors.length];
  final (sx, sy) = l.centre(0);
  if (m == null || dt > 30) {
    _kid(
      c,
      sx,
      sy,
      s * .9,
      color,
      oneLeg: false,
      arms: .3 + .3 * math.sin(t * 3).abs(),
    );
    return;
  }

  // 1) The stone flies along an arch, bounces once, and settles.
  final fly = _clamp(dt / (hopThrow * .75));
  final (gx, gy) = m.landed == 0
      ? (w / 2 + s * 1.9 * (m.target.isEven ? 1 : -1), l.centre(m.target).$2)
      : l.centre(m.landed);
  final sxs = sx + s * .3, sys = sy - s * .5;
  final arc = math.sin(fly * math.pi) * s * 2.2;
  final bounce = fly >= 1
      ? math.sin(_clamp((dt - hopThrow * .75) / (hopThrow * .25)) * math.pi) *
            s *
            .18
      : 0.0;
  final steps = hopTrip(m.target);
  final hopsTime = dt - hopThrow;
  final hopIndex = hopsTime < 0 ? -1 : (hopsTime / hopHop).floor();
  // The stone is picked up on the way back, on the square before it.
  final pickAt =
      steps.indexed
          .where((e) => e.$1 > steps.length ~/ 2 && e.$2 == m.target - 1)
          .firstOrNull
          ?.$1 ??
      steps.length - 1;
  final picked = m.done && hopIndex > pickAt;
  if (!picked) {
    _stone(
      c,
      sxs + (gx - sxs) * fly,
      sys + (gy - sys) * fly - arc - bounce,
      s * .5,
      1,
    );
  }
  if (fly >= 1 && fly < 1.2 && m.landed == m.target) {
    _confetti(c, gx, gy, s * .5, _clamp((dt - hopThrow * .75) / .5) * .9);
  }

  // 2) The hops, square by square, and back to the start.
  if (hopsTime < 0 || m.landed != m.target) {
    final sad = hopsTime > 0 && m.landed != m.target;
    _kid(
      c,
      sx,
      sy,
      s * .9,
      color,
      oneLeg: false,
      lean: sad ? .12 * math.sin(dt * 6) : 0,
      arms: sad ? -.4 : .2 * fly,
    );
    return;
  }
  final last = m.fell ?? steps.length;
  if (hopIndex >= last) {
    if (m.fell != null) {
      // Lost the balance: the figure tips over on the square.
      final (fx, fy) = l.centre(steps[m.fell!]);
      final tip = _clamp((hopsTime - last * hopHop) / (hopFall * .6));
      _kid(
        c,
        fx,
        fy,
        s * .9,
        color,
        lean: tip * 1.35 * (m.target.isEven ? 1 : -1),
        oneLeg: false,
        arms: -.5,
      );
      return;
    }
    final home = _clamp((hopsTime - last * hopHop) / .4);
    final (fx, fy) = l.centre(steps.last);
    _kid(
      c,
      fx + (sx - fx) * home,
      fy + (sy - fy) * home,
      s * .9,
      color,
      oneLeg: false,
      arms: 1,
    );
    if (at[seat] >= 10)
      _confetti(
        c,
        w / 2,
        h * .4,
        w * .7,
        _clamp((hopsTime - last * hopHop) / 2),
      );
    return;
  }
  final k = _clamp((hopsTime - hopIndex * hopHop) / hopHop);
  final from = hopIndex == 0 ? 0 : steps[hopIndex - 1];
  final to = steps[hopIndex];
  final (ax, ay) = l.centre(from);
  final (bx, by) = l.centre(to);
  final rise = math.sin(k * math.pi) * s * .55;
  final wobble = m.fell == hopIndex ? math.sin(k * 20) * .25 * k : 0.0;
  _kid(
    c,
    ax + (bx - ax) * _ease(k),
    ay + (by - ay) * _ease(k) - rise,
    s * .9,
    color,
    lean: wobble,
    arms: .4 + .4 * math.sin(k * math.pi),
  );
}

/// Seconds the last throw takes on the screen (as the server waits).
double hopSeconds(HopThrow m) {
  if (m.landed != m.target) return hopThrow + .5;
  final hops = hopTrip(m.target).length;
  return hopThrow +
      (m.fell == null ? hops * hopHop + .4 : (m.fell! + 1) * hopHop + hopFall);
}

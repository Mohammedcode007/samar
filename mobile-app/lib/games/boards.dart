import 'dart:math' as math;

import '../fx/engine.dart';

/// The boards of the games as pure mathematics, like the rest of the effects: what is drawn depends only on the
/// game as it was, the game as it is, and the seconds since the last move ([dt]). [t] is the clock of the screen.

/// Four seats, four colors: in every game a seat keeps its color.
const seatColors = [0xE5484D, 0x2FA36B, 0xF2B93B, 0x3F7FE8];
const _tau = math.pi * 2;
double _clamp(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);
double _ease(double v) => 1 - math.pow(1 - _clamp(v), 3).toDouble();
double _rnd(int i, int salt) {
  final v = math.sin(i * 12.9898 + salt * 78.233) * 43758.5453;
  return v - v.floorToDouble();
}

int mixRgb(int a, int b, double t) {
  int part(int shift) {
    final x = a >> shift & 255, y = b >> shift & 255;
    return (x + (y - x) * t).round().clamp(0, 255) << shift;
  }

  return part(16) | part(8) | part(0);
}

void _burst(
  FxCanvas c,
  double x,
  double y,
  double r,
  double p,
  List<int> colors, [
  int n = 14,
]) {
  if (p <= 0 || p >= 1) return;
  for (var i = 0; i < n; i++) {
    final a = i / n * _tau + _rnd(i, 3),
        d = r * _ease(p) * (.6 + _rnd(i, 5) * .6);
    c.shape(
      i.isEven ? FxShape.spark : FxShape.star,
      x + math.cos(a) * d,
      y + math.sin(a) * d + p * p * r * .4,
      r * .13 * (1 - p),
      p * 4 + i,
      1,
      colors[i % colors.length],
      1 - p,
    );
  }
}

// ---------- Dice ----------
const _pips = [
  <double>[],
  [0, 0],
  [-1, -1, 1, 1],
  [-1, -1, 0, 0, 1, 1],
  [-1, -1, 1, -1, -1, 1, 1, 1],
  [-1, -1, 1, -1, 0, 0, -1, 1, 1, 1],
  [-1, -1, 1, -1, -1, 0, 1, 0, -1, 1, 1, 1],
];
const diceSeconds = .85;

/// A dice that tumbles for [diceSeconds] and lands on [value]; null waits to be thrown.
void paintDice(
  FxCanvas c,
  double x,
  double y,
  double s,
  int? value,
  double t,
  double dt, {
  int color = 0xE9B949,
  bool ready = false,
}) {
  final p = value == null ? 1.0 : _clamp(dt / diceSeconds);
  final rolling = value != null && p < 1;
  final hop = rolling ? (math.sin(p * math.pi * 3).abs() * (1 - p)) : 0.0;
  final breath = ready ? math.sin(t * 5) : 0.0;
  final size = s * (1 + breath * .04);
  final cy = y - hop * s * .55;
  c.glow(
    x,
    y + s * .55,
    s * (.62 - hop * .2),
    s * .14,
    0x000000,
    .45 - hop * .2,
  );
  if (ready) c.glow(x, cy, s * 1.05, s * 1.05, color, .35 + .2 * breath);
  final angle = rolling ? (1 - p) * (1 - p) * 11 : (ready ? breath * .06 : 0.0);
  // While it turns in the air one side grows narrow, which reads as a cube.
  final squash = rolling ? .72 + .28 * math.cos(dt * 24).abs() : 1.0;
  final face = rolling
      ? 1 + (_rnd((dt * 14).floor(), value) * 6).floor() % 6
      : value ?? 1 + (t * .8).floor() % 6;
  final side = mixRgb(color, 0x2A1A05, .45);
  c.box(x, cy + s * .05, size * squash, size, s * .22, angle, side, 1);
  c.box(x, cy, size * squash, size * .97, s * .22, angle, 0xFFF9EC, 1);
  c.box(
    x,
    cy - s * .03,
    size * squash * .86,
    size * .8,
    s * .2,
    angle,
    0xFFFFFF,
    .7,
  );
  final ink = face == 1 ? 0xD8365F : 0x2B2440;
  final pips = _pips[face];
  for (var i = 0; i < pips.length; i += 2) {
    final px = pips[i] * s * .25 * squash, py = pips[i + 1] * s * .25;
    c.dot(
      x + px * math.cos(angle) - py * math.sin(angle),
      cy + px * math.sin(angle) + py * math.cos(angle),
      s * (face == 1 ? .12 : .085),
      ink,
      value == null ? .45 : 1,
    );
  }
  if (value == 6 && !rolling) {
    _burst(c, x, y, s * 1.1, (dt - diceSeconds) / .8, [
      color,
      0xFFFFFF,
      0xF8DE9A,
    ]);
  }
}

// ---------- Ludo ----------
/// The road, as column and row of a board of 15 by 15, from the first square of the first color.
const _road = [
  1,
  6,
  2,
  6,
  3,
  6,
  4,
  6,
  5,
  6,
  6,
  5,
  6,
  4,
  6,
  3,
  6,
  2,
  6,
  1,
  6,
  0,
  7,
  0,
  8,
  0, //
  8,
  1,
  8,
  2,
  8,
  3,
  8,
  4,
  8,
  5,
  9,
  6,
  10,
  6,
  11,
  6,
  12,
  6,
  13,
  6,
  14,
  6,
  14,
  7,
  14,
  8, //
  13,
  8,
  12,
  8,
  11,
  8,
  10,
  8,
  9,
  8,
  8,
  9,
  8,
  10,
  8,
  11,
  8,
  12,
  8,
  13,
  8,
  14,
  7,
  14,
  6,
  14, //
  6,
  13,
  6,
  12,
  6,
  11,
  6,
  10,
  6,
  9,
  5,
  8,
  4,
  8,
  3,
  8,
  2,
  8,
  1,
  8,
  0,
  8,
  0,
  7,
  0,
  6, //
];
const _safe = [0, 8, 13, 21, 26, 34, 39, 47];
const _yards = [2.5, 2.5, 11.5, 2.5, 11.5, 11.5, 2.5, 11.5];

/// Where a piece stands, in squares, with the middle of a square at a whole number.
(double, double) ludoSpot(int color, int at, int token) {
  if (at < 0) {
    return (
      _yards[color * 2] + (token.isEven ? -.95 : .95),
      _yards[color * 2 + 1] + (token < 2 ? -.95 : .95),
    );
  }
  if (at <= 50) {
    final i = (color * 13 + at) % 52;
    return (_road[i * 2].toDouble(), _road[i * 2 + 1].toDouble());
  }
  final step = (at - 50).toDouble() - (at == 56 ? .35 : 0);
  return switch (color) {
    0 => (step, 7),
    1 => (7, step),
    2 => (14 - step, 7),
    _ => (7, 14 - step),
  };
}

class LudoSeat {
  const LudoSeat(this.color, this.tokens, {this.out = false});
  final int color;
  final List<int> tokens;
  final bool out;
}

const ludoStep = .17;

/// How long the last move takes to watch: the next dice waits for it.
double ludoMoveSeconds(int from, int to, bool captured) =>
    (from < 0 ? 1 : to - from) * ludoStep + (captured ? .6 : .15);

/// [move]: seat, token, from, to and the captured pieces (seat, token, from) of the last move, or null.
void paintLudo(
  FxCanvas c,
  double size,
  List<LudoSeat> seats,
  double t,
  double dt, {
  int turn = -1,
  List<int> can = const [],
  ({int seat, int token, int from, int to, List<(int, int, int)> captured})?
  move,
}) {
  final u = size / 15;
  double at(double v) => (v + .5) * u;
  void square(double x, double y, int rgb, [double a = 1]) =>
      c.box(at(x), at(y), u * .94, u * .94, u * .16, 0, rgb, a);

  c.box(size / 2, size / 2, size, size, u * .9, 0, 0xB98532, 1);
  c.box(
    size / 2,
    size / 2,
    size - u * .16,
    size - u * .16,
    u * .84,
    0,
    0xF7EFDD,
    1,
  );
  for (var color = 0; color < 4; color++) {
    final x = at(_yards[color * 2]), y = at(_yards[color * 2 + 1]);
    final rgb = seatColors[color];
    final active =
        turn >= 0 && turn < seats.length && seats[turn].color == color;
    c.box(x, y, u * 5.8, u * 5.8, u * .8, 0, rgb, 1);
    c.box(
      x,
      y - u * .06,
      u * 5.5,
      u * 5.5,
      u * .7,
      0,
      mixRgb(rgb, 0xFFFFFF, .14),
      1,
    );
    if (active) {
      c.ring(
        x,
        y,
        u * (2.62 + .1 * math.sin(t * 5)),
        u * .22,
        [
          rgb, 0xFFFFFF, 0xF8DE9A, rgb, //
        ],
        t * 2,
        .95,
      );
    }
    c.dot(x, y, u * 2.35, 0xFFF9EC, 1);
    for (var i = 0; i < 4; i++) {
      final (sx, sy) = ludoSpot(color, -1, i);
      c.dot(at(sx), at(sy), u * .62, mixRgb(rgb, 0xFFFFFF, .62), 1);
    }
  }
  for (var i = 0; i < 52; i++) {
    final x = _road[i * 2].toDouble(), y = _road[i * 2 + 1].toDouble();
    final start = i % 13 == 0;
    square(x, y, 0xD9CCB0);
    c.box(
      at(x),
      at(y) - u * .03,
      u * .86,
      u * .86,
      u * .14,
      0, //
      start ? seatColors[i ~/ 13] : 0xFFFCF4,
      1,
    );
    if (_safe.contains(i)) {
      c.shape(
        FxShape.star,
        at(x),
        at(y),
        u * .3,
        0,
        1, //
        start ? 0xFFFFFF : 0xCDBB92,
        1,
      );
    }
  }
  for (var color = 0; color < 4; color++) {
    for (var i = 51; i < 56; i++) {
      final (x, y) = ludoSpot(color, i, 0);
      square(x, y, mixRgb(seatColors[color], 0x2A1A05, .15));
      c.box(
        at(x),
        at(y) - u * .03,
        u * .86,
        u * .86,
        u * .14,
        0,
        seatColors[color],
        1,
      );
    }
  }
  // Home: four sides that meet in the middle.
  final m = size / 2, h = u * 1.5;
  final corners = [m - h, m - h, m + h, m - h, m + h, m + h, m - h, m + h];
  const sides = [3, 0, 0, 1, 1, 2, 2, 3];
  for (var color = 0; color < 4; color++) {
    final a = sides[color * 2] * 2, b = sides[color * 2 + 1] * 2;
    c.poly(
      [corners[a], corners[a + 1], corners[b], corners[b + 1], m, m],
      seatColors[color],
      1,
    );
  }
  c.glow(m, m, u * 1.1, u * 1.1, 0xFFF3D1, .5 + .2 * math.sin(t * 2));
  c.shape(FxShape.crown, m, m, u * .48, 0, 1, 0x7A5312, 1);
  c.shape(FxShape.crown, m, m - u * .05, u * .46, 0, 1, 0xFFE9A8, 1);

  // Pieces that share a square stand side by side.
  final crowd = <String, int>{};
  final placed = <(double, double, int, int, int, double)>[];
  for (var seat = 0; seat < seats.length; seat++) {
    if (seats[seat].out) continue;
    for (var i = 0; i < seats[seat].tokens.length; i++) {
      final now = seats[seat].tokens[i];
      var (x, y) = ludoSpot(seats[seat].color, now, i);
      var lift = 0.0;
      final moving = move != null && move.seat == seat && move.token == i;
      final steps = moving ? (move.from < 0 ? 1 : move.to - move.from) : 0;
      if (moving && dt < steps * ludoStep) {
        final p = dt / ludoStep, n = p.floor(), f = p - n;
        final before = move.from < 0 ? -1 : move.from + n;
        final (ax, ay) = ludoSpot(seats[seat].color, before, i);
        final (bx, by) = ludoSpot(
          seats[seat].color,
          move.from < 0 ? 0 : before + 1,
          i, //
        );
        x = ax + (bx - ax) * f;
        y = ay + (by - ay) * f;
        lift = math.sin(f * math.pi) * (move.from < 0 ? 1.2 : .55);
      } else if (move != null && !moving) {
        final hit = move.captured
            .where((k) => k.$1 == seat && k.$2 == i)
            .firstOrNull;
        final begin = (move.from < 0 ? 1 : move.to - move.from) * ludoStep;
        if (hit != null && dt < begin + .6) {
          final (ax, ay) = ludoSpot(seats[seat].color, hit.$3, i);
          final p = _ease((dt - begin) / .6);
          x = ax + (x - ax) * p;
          y = ay + (y - ay) * p;
          lift = math.sin(p * math.pi) * 2;
        }
      }
      placed.add((x, y, seat, i, now, lift));
      final key = '${x.toStringAsFixed(1)}:${y.toStringAsFixed(1)}';
      crowd[key] = (crowd[key] ?? 0) + 1;
    }
  }
  placed.sort((a, b) => a.$2.compareTo(b.$2));
  final seen = <String, int>{};
  for (final (x, y, seat, i, _, lift) in placed) {
    final key = '${x.toStringAsFixed(1)}:${y.toStringAsFixed(1)}';
    final n = crowd[key]!, k = seen[key] = (seen[key] ?? -1) + 1;
    final scale = n > 1 ? .78 : 1.0;
    final dx = n > 1 ? (k - (n - 1) / 2) * .36 : 0.0;
    final mine = seat == turn && can.contains(i) && (move == null || dt > .3);
    final jump = mine ? (math.sin(t * 7 + i).abs() * .22) : 0.0;
    _pawn(
      c,
      at(x + dx),
      at(y),
      u * scale,
      seatColors[seats[seat].color],
      (lift + jump) * u,
      glow: mine ? .6 + .3 * math.sin(t * 7) : 0,
    );
  }
  if (move != null) {
    final begin = (move.from < 0 ? 1 : move.to - move.from) * ludoStep;
    final (x, y) = ludoSpot(seats[move.seat].color, move.to, move.token);
    if (move.captured.isNotEmpty || move.to == 56) {
      _burst(c, at(x), at(y), u * 2.4, (dt - begin) / 1.1, [
        seatColors[seats[move.seat].color], 0xFFFFFF, 0xF8DE9A, //
      ], 22);
    }
  }
}

void _pawn(
  FxCanvas c,
  double x,
  double y,
  double u,
  int rgb,
  double lift, {
  double glow = 0,
}) {
  final dark = mixRgb(rgb, 0x160E24, .5), light = mixRgb(rgb, 0xFFFFFF, .55);
  c.glow(x, y + u * .28, u * .5, u * .2, 0x000000, .5);
  if (glow > 0)
    c.ring(x, y, u * .52, u * .09, [0xFFFFFF, 0xF8DE9A, 0xFFFFFF], 0, glow);
  final b = y - lift;
  c.dot(x, b + u * .16, u * .34, dark, 1);
  c.dot(x, b + u * .1, u * .33, rgb, 1);
  c.poly(
    [
      x - u * .22,
      b + u * .06,
      x + u * .22,
      b + u * .06,
      x + u * .1,
      b - u * .32,
      x - u * .1,
      b - u * .32,
    ],
    rgb,
    1,
  );
  c.dot(x, b - u * .36, u * .23, dark, 1);
  c.dot(x, b - u * .39, u * .215, rgb, 1);
  c.glow(x - u * .07, b - u * .47, u * .13, u * .1, light, .95);
}

// ---------- Four in a row ----------
const dropColors = [0xE5484D, 0xF2B93B];
double _bounce(double p) {
  if (p < .55) return p * p / .3025;
  if (p < .78) {
    final q = (p - .665) / .115;
    return 1 - (1 - q * q) * .13;
  }
  if (p < .92) {
    final q = (p - .85) / .07;
    return 1 - (1 - q * q) * .035;
  }
  return 1;
}

/// [board]: for each column the seats of its pieces, from the bottom. [last]: column and row of the newest one.
void paintConnect(
  FxCanvas c,
  double w,
  double h,
  List<List<int>> board,
  double t,
  double dt, {
  (int, int)? last,
  List<(int, int)> line = const [],
  int? hover,
  int turn = 0,
}) {
  final u = w / 7.4, left = u * .2, top = h - u * 6.2;
  double cx(int col) => left + u * (col + .5);
  double cy(int row) => top + u * (5.5 - row);
  if (hover != null) {
    final bob = math.sin(t * 5) * u * .08;
    _chip(c, cx(hover), top - u * .55 + bob, u * .4, dropColors[turn], .95);
  }
  c.box(
    w / 2,
    top + u * 3.02 + u * .07,
    w - u * .1,
    u * 6.3,
    u * .5,
    0,
    0x14204A,
    1,
  );
  // What falls is behind the board, so the board is drawn as a frame around each hole.
  c.box(w / 2, top + u * 3, w - u * .1, u * 6.25, u * .5, 0, 0x3557B8, 1);
  c.glow(w * .3, top + u, w * .5, u * 1.4, 0x7FA2F5, .35);
  for (var col = 0; col < 7; col++) {
    for (var row = 0; row < 6; row++) {
      c.dot(cx(col), cy(row) + u * .03, u * .42, 0x223C8C, 1);
      c.dot(cx(col), cy(row), u * .39, 0x0F1836, 1);
    }
  }
  final won = dt > .75 && line.isNotEmpty;
  for (var col = 0; col < board.length; col++) {
    for (var row = 0; row < board[col].length; row++) {
      final rgb = dropColors[board[col][row]];
      var y = cy(row);
      if (last == (col, row)) {
        final from = top - u * .6;
        y = from + (y - from) * _bounce(_clamp(dt / .62));
      }
      final inLine = line.contains((col, row));
      _chip(
        c,
        cx(col),
        y,
        u * .39,
        won && !inLine ? mixRgb(rgb, 0x0F1836, .55) : rgb,
        1,
      );
      if (won && inLine) {
        final pulse = .5 + .5 * math.sin(t * 6 + col);
        c.glow(cx(col), y, u * .75, u * .75, 0xFFFFFF, .35 * pulse);
        c.ring(
          cx(col),
          y,
          u * .4,
          u * .07,
          [0xFFFFFF, 0xF8DE9A, 0xFFFFFF],
          t * 3,
          1,
        );
      }
    }
  }
  if (won) {
    final (a, b) = line[line.length ~/ 2];
    _burst(c, cx(a), cy(b), u * 2.6, (dt - .75) / 1.4, [
      0xFFFFFF,
      0xF8DE9A,
      0xE5588F,
      0x6FD6A0,
    ], 26);
  }
}

void _chip(FxCanvas c, double x, double y, double r, int rgb, double a) {
  c.dot(x, y, r, mixRgb(rgb, 0x1A0F05, .35), a);
  c.dot(x, y - r * .05, r * .93, rgb, a);
  c.ring(
    x,
    y - r * .05,
    r * .66,
    r * .09,
    [
      mixRgb(rgb, 0xFFFFFF, .5),
      mixRgb(rgb, 0x000000, .25),
      mixRgb(rgb, 0xFFFFFF, .5),
    ],
    .8,
    a,
  );
  c.glow(x - r * .3, y - r * .4, r * .45, r * .3, 0xFFFFFF, .55 * a);
}

// ---------- Dominoes ----------
/// A tile that lies with its first half toward the angle 0. [s] is the side of one half.
void paintTile(
  FxCanvas c,
  double x,
  double y,
  double s,
  double angle,
  int a,
  int b, {
  double alpha = 1,
  bool hidden = false,
  double lift = 0,
}) {
  c.box(
    x,
    y + s * (.1 + lift * .25),
    s * 2,
    s,
    s * .2,
    angle,
    0x000000,
    .28 * alpha,
  );
  final cy = y - lift * s * .25;
  c.box(
    x,
    cy + s * .05,
    s * 1.96,
    s * .96,
    s * .18,
    angle,
    hidden ? 0x1C2749 : 0xB59B6A,
    alpha,
  );
  c.box(
    x,
    cy,
    s * 1.96,
    s * .94,
    s * .18,
    angle,
    hidden ? 0x33457F : 0xFFF8E7,
    alpha,
  );
  final ca = math.cos(angle), sa = math.sin(angle);
  if (hidden) {
    c.shape(FxShape.moon, x, cy, s * .28, 0, 1, 0xE9C765, alpha);
    return;
  }
  c.line(
    x - sa * s * -.34,
    cy + ca * -s * .34,
    x + sa * -s * .34,
    cy + ca * s * .34,
    s * .05,
    0xC9B17E,
    alpha,
  );
  for (final (half, n) in [(-.49, a), (.49, b)]) {
    final pips = _pips[n];
    for (var i = 0; i < pips.length; i += 2) {
      // On a domino the two rows of a six run along the tile.
      final px = half * s + pips[i + 1] * s * .25, py = pips[i] * s * .25;
      c.dot(
        x + px * ca - py * sa,
        cy + px * sa + py * ca,
        s * .085,
        const [
          0,
          0xD8365F,
          0x2B6CB0,
          0x2F8F5B,
          0xB7791F,
          0x7A5BD0,
          0x2B2440,
        ][n],
        alpha,
      );
    }
  }
}

typedef TilePlace = ({double x, double y, double angle, double s});

/// Lays the line as a snake inside the box, as large as it can be. A double stands across.
List<TilePlace> dominoLayout(List<(int, int)> line, double w, double h) {
  for (var s = math.min(w / 7, h / 3.2); ; s *= .93) {
    final out = <TilePlace>[];
    var x = s * .6, row = 0, way = 1;
    final wide = w - s * .6;
    var y = s * 1.3;
    for (final (a, b) in line) {
      final double2 = a == b;
      final length = double2 ? s : s * 2;
      final end = x + way * length;
      if (end > wide || end < s * .6 - .001) {
        // The corner tile goes down at the edge, and the next row runs back.
        final cx = way > 0
            ? math.min(x + s * .5, w - s * .5)
            : math.max(x - s * .5, s * .5);
        out.add((x: cx, y: y + s * .5, angle: math.pi / 2, s: s));
        y += s * 2;
        way = -way;
        row++;
        x = cx - way * s * .5; // right under the corner tile
        continue;
      }
      out.add((
        x: x + way * length / 2, y: y, //
        angle: double2 ? math.pi / 2 : (way > 0 ? 0 : math.pi),
        s: s,
      ));
      x = end;
    }
    final bottom = y + s * 1.2;
    if (bottom <= h || s < 6) {
      // In the middle of the box, so a short line does not hang from the top.
      final low = out.isEmpty ? 0.0 : out.map((p) => p.x).reduce(math.min);
      final high = out.isEmpty ? w : out.map((p) => p.x).reduce(math.max);
      final dx = row > 0 ? 0.0 : (w - low - high) / 2,
          dy = math.max(0.0, (h - bottom) / 2);
      return [
        for (final p in out) (x: p.x + dx, y: p.y + dy, angle: p.angle, s: p.s),
      ];
    }
  }
}

/// [fresh]: index of the tile that was put last; it flies in from [from] (0 to 1 across, 0 top or 1 bottom).
void paintDominoes(
  FxCanvas c,
  double w,
  double h,
  List<(int, int)> line,
  double t,
  double dt, {
  int? fresh,
  (double, double) from = (.5, 0),
}) {
  final places = dominoLayout(line, w, h);
  void one(int i) {
    final p = places[i];
    var (x, y, angle, lift) = (p.x, p.y, p.angle, 0.0);
    if (i == fresh && dt < .5) {
      final e = _ease(dt / .5);
      x = from.$1 * w + (x - from.$1 * w) * e;
      y = from.$2 * h + (y - from.$2 * h) * e;
      angle += (1 - e) * 4;
      lift = math.sin(e * math.pi) * 1.6;
    }
    paintTile(c, x, y, p.s, angle, line[i].$1, line[i].$2, lift: lift);
    if (i == fresh && dt >= .42)
      _burst(c, x, y, p.s * 1.5, (dt - .42) / .6, [0xF8DE9A, 0xFFFFFF], 10);
  }

  for (var i = 0; i < line.length; i++) {
    if (i != fresh) one(i);
  }
  if (fresh != null && fresh < line.length) one(fresh);
  // The two open ends breathe, so it is clear where the next tile goes.
  if (places.isNotEmpty) {
    for (final p in {places.first, places.last}) {
      c.glow(
        p.x,
        p.y,
        p.s * 1.5,
        p.s * 1.5,
        0xF8DE9A,
        .12 + .08 * math.sin(t * 3),
      );
    }
  }
}

// ---------- The race ----------
class Runner {
  const Runner(
    this.name,
    this.before,
    this.at, {
    this.color = 0,
    this.mine = false,
    this.slip = false,
    this.place = 0,
    this.since = 9,
  });
  final String name;
  final int before, at, color, place;
  final bool mine, slip;

  /// Seconds since this car last moved or slipped.
  final double since;
}

const carColors = [
  0xE5484D,
  0x3F7FE8,
  0x2FA36B,
  0xF2B93B,
  0x9B5DE5,
  0xF15BB5,
  0x00BBF9,
  0xFF8A5C,
];
void paintRace(
  FxCanvas c,
  double w,
  double h,
  List<Runner> cars,
  int goal,
  double t,
) {
  final lane = h / cars.length, start = w * .13, end = w * .9;
  c.box(w / 2, h / 2, w, h, 14, 0, 0x262B3B, 1);
  for (var i = 0; i < cars.length; i++) {
    final y = lane * (i + .5);
    if (i > 0) {
      for (var k = 0; k < 14; k++) {
        c.line(
          w * (k + .2) / 14,
          lane * i,
          w * (k + .62) / 14,
          lane * i,
          1.6,
          0xFFFFFF,
          .22,
        );
      }
    }
    if (cars[i].mine) c.box(w / 2, y, w, lane * .94, 8, 0, 0xE9B949, .1);
  }
  // The line of the finish.
  for (var i = 0; i < (h / 7).floor(); i++) {
    for (var k = 0; k < 2; k++) {
      c.box(
        end + k * 7 + 3.5,
        i * 7 + 3.5,
        7,
        7,
        0,
        0,
        (i + k).isEven ? 0xFFFFFF : 0x14161F,
        1,
      );
    }
  }
  for (var i = 0; i < cars.length; i++) {
    final r = cars[i], y = lane * (i + .5), size = math.min(lane * .74, w * .1);
    final p = r.before + (r.at - r.before) * _ease(r.since / .55);
    final x = start + (end - start - size * .7) * p / goal;
    final going = r.since < .55 && r.at > r.before;
    final spin = r.slip && r.since < 1.2
        ? math.sin(r.since * 14) * .5 * (1 - r.since / 1.2)
        : 0.0;
    if (going) {
      for (var k = 0; k < 7; k++) {
        c.line(
          x - size * (.8 + k * .22),
          y + (_rnd(k, 4) - .5) * size * .7,
          x - size * (1.1 + k * .3),
          y + (_rnd(k, 4) - .5) * size * .7,
          1.6,
          0xFFFFFF,
          .5 * (1 - r.since / .55),
        );
      }
      c.shape(
        FxShape.flame,
        x - size * .85,
        y,
        size * .32,
        -math.pi / 2,
        1,
        0xFF8A3D,
        .9,
      );
    }
    if (r.slip && r.since < 1.2) {
      for (var k = 0; k < 8; k++) {
        c.glow(
          x - size * (.4 + k * .12),
          y + (_rnd(k, 8) - .5) * size,
          size * (.2 + r.since * .4),
          size * (.2 + r.since * .4),
          0xC9CFDD,
          .4 * (1 - r.since / 1.2),
        );
      }
    }
    _car(
      c,
      x,
      y + math.sin(t * 18 + i) * .4,
      size,
      carColors[r.color % carColors.length],
      spin,
      t,
    );
    c.text(
      r.name,
      6,
      y - lane * .32,
      math.min(11, lane * .3),
      r.mine ? 0xF8DE9A : 0xFFFFFF,
      .85,
      left: true,
    );
    if (r.place > 0) {
      c.shape(
        FxShape.crown,
        end + 24,
        y,
        size * .3,
        0,
        1,
        const [0xF2C75C, 0xD5DCE8, 0xC98B5A][math.min(2, r.place - 1)],
        1,
      );
    }
  }
}

void _car(
  FxCanvas c,
  double x,
  double y,
  double s,
  int rgb,
  double angle,
  double t,
) {
  final dark = mixRgb(rgb, 0x05060C, .5);
  double rx(double dx, double dy) =>
      x + (dx * math.cos(angle) - dy * math.sin(angle)) * s;
  double ry(double dx, double dy) =>
      y + (dx * math.sin(angle) + dy * math.cos(angle)) * s;
  void part(
    double dx,
    double dy,
    double w,
    double h,
    double r,
    int color, [
    double a = 1,
  ]) => c.box(rx(dx, dy), ry(dx, dy), w * s, h * s, r * s, angle, color, a);
  c.glow(x, y + s * .3, s * .85, s * .3, 0x000000, .5);
  for (final dx in [-.42, .42]) {
    for (final dy in [-.3, .3]) {
      part(dx, dy, .3, .14, .05, 0x0B0D14);
    }
  }
  part(0, 0, 1.5, .58, .22, dark);
  part(.02, -.015, 1.44, .5, .2, rgb);
  part(.5, -.015, .34, .4, .14, mixRgb(rgb, 0xFFFFFF, .22));
  part(-.02, -.015, .62, .4, .12, 0x101A33);
  part(.16, -.015, .16, .34, .06, 0x9CC7F5, .9);
  part(-.66, -.015, .1, .56, .03, dark);
  part(-.02, -.015, .9, .07, .02, 0xFFFFFF, .75);
  c.dot(rx(.71, -.17), ry(.71, -.17), s * .05, 0xFFF3C4, 1);
  c.dot(rx(.71, .15), ry(.71, .15), s * .05, 0xFFF3C4, 1);
  c.glow(rx(.95, 0), ry(.95, 0), s * .35, s * .24, 0xFFF3C4, .35);
}

// ---------- Clocks, stage and the challenge ----------
/// What is left of the time, as a ring that turns from green to red. [left] goes from 1 to 0.
void paintClock(
  FxCanvas c,
  double x,
  double y,
  double r,
  double left,
  double t,
) {
  final p = _clamp(left);
  final rgb = p > .5
      ? mixRgb(0xF2B93B, 0x35B77A, (p - .5) * 2)
      : mixRgb(0xE5484D, 0xF2B93B, p * 2);
  final beat = p < .25 && p > 0 ? math.sin(t * 12) * r * .04 : 0.0;
  c.ring(x, y, r, r * .17, [0x7F879E, 0x7F879E], 0, .28);
  final n = (72 * p).ceil();
  for (var i = 0; i < n; i++) {
    final a = -math.pi / 2 + i / 72 * _tau;
    c.dot(
      x + math.cos(a) * (r + beat),
      y + math.sin(a) * (r + beat),
      r * .085,
      rgb,
      1,
    );
  }
  if (n > 0) {
    final a = -math.pi / 2 + (n - 1) / 72 * _tau;
    c.glow(x + math.cos(a) * r, y + math.sin(a) * r, r * .35, r * .35, rgb, .8);
  }
}

/// A theatre: curtains that open when someone comes on, moving lights, and hearts for every cheer.
void paintTheatre(
  FxCanvas c,
  double w,
  double h,
  double t,
  double dt, {
  bool opening = false,
  double cheer = 9,
}) {
  c.box(w / 2, h / 2, w, h, 18, 0, 0x1A1030, 1);
  for (var i = 0; i < 3; i++) {
    final a = math.sin(t * .8 + i * 2.1) * .5, x = w * (.2 + i * .3);
    final bx = x + math.tan(a) * h;
    final rgb = const [0xF8DE9A, 0xE5588F, 0x5FB8F0][i];
    c.poly(
      [x - 4, 0, x + 4, 0, bx + w * .13, h * .92, bx - w * .13, h * .92],
      rgb,
      .13,
    );
    c.glow(bx, h * .9, w * .16, h * .06, rgb, .5);
  }
  c.glow(w / 2, h * .52, w * .34, h * .42, 0xFFF3D1, .3);
  c.box(w / 2, h * .97, w, h * .16, 8, 0, 0x6B3F1D, 1);
  for (var i = 0; i < 9; i++) {
    c.line(
      w * i / 8,
      h * .9,
      w * (.5 + (i / 8 - .5) * 1.3),
      h,
      1,
      0x3E2410,
      .7,
    );
  }
  final open = opening ? _ease(dt / 1.3) : 1.0;
  final fold = w * (.5 - .36 * open) / 5;
  for (final side in [-1, 1]) {
    for (var i = 0; i < 5; i++) {
      final x = side < 0 ? fold * (i + .5) : w - fold * (i + .5);
      c.box(
        x + math.sin(t * 1.4 + i) * 1.2,
        h * .45,
        fold * 1.12,
        h * .95,
        fold * .4,
        0,
        i.isEven ? 0xA3182F : 0x7C1024,
        1,
      );
      c.box(x - fold * .2, h * .45, fold * .16, h * .9, 2, 0, 0xE05A6E, .35);
    }
  }
  c.box(w / 2, h * .03, w, h * .13, 6, 0, 0x7C1024, 1);
  for (var i = 0; i < 12; i++) {
    c.dot(w * (i + .5) / 12, h * .1, w * .035, 0xA3182F, 1);
    c.dot(
      w * (i + .5) / 12,
      h * .125,
      w * .009,
      0xF2C75C,
      .6 + .4 * math.sin(t * 5 + i),
    );
  }
  if (cheer < 1.8) {
    for (var i = 0; i < 8; i++) {
      final p = _clamp(cheer / 1.8 - i * .04);
      c.shape(
        FxShape.heart,
        w * (.3 + _rnd(i, 6) * .4) + math.sin(p * 8 + i) * 8,
        h * (.9 - p * .75),
        w * .03,
        0,
        1,
        const [0xE5588F, 0xF2C75C, 0xFF8A5C][i % 3],
        (1 - p) * .95,
      );
    }
  }
}

/// Two rooms that push against each other. [share] is the part of the first room, 0 to 1.
void paintDuel(
  FxCanvas c,
  double w,
  double h,
  double share,
  double t,
  double hit,
  int side,
) {
  const a = 0x3F7FE8, b = 0xE5484D;
  final kick = hit < .5 ? math.sin(hit * 30) * 3 * (1 - hit / .5) : 0.0;
  final x = w * (.06 + .88 * _clamp(share)) + kick, y = h / 2;
  c.box(w / 2, y, w, h, h / 2, 0, 0x0B0F1C, 1);
  c.box(x / 2, y, math.max(h, x - 2), h * .84, h * .42, 0, a, 1);
  c.box((x + w) / 2, y, math.max(h, w - x - 2), h * .84, h * .42, 0, b, 1);
  for (var i = 0; i < 16; i++) {
    final p = (t * .35 + _rnd(i, 2)) % 1;
    final left = i.isEven;
    final from = left ? 0.0 : w, px = from + (x - from) * p;
    c.line(
      px,
      y + (_rnd(i, 7) - .5) * h * .6,
      px - (left ? 10 : -10),
      y + (_rnd(i, 7) - .5) * h * .6,
      1.5,
      0xFFFFFF,
      .4 * p,
    );
  }
  final pulse =
      .75 + .25 * math.sin(t * 9) + (hit < .5 ? .8 * (1 - hit / .5) : 0);
  c.glow(x, y, h * 1.3 * pulse, h * 1.1 * pulse, 0xFFF3D1, .95);
  c.shape(
    FxShape.bolt,
    x,
    y,
    h * .5 * pulse,
    math.sin(t * 13) * .25,
    1,
    0xFFFFFF,
    1,
  );
  if (hit < .7)
    _burst(c, x + (side == 0 ? -1 : 1) * h * .6, y, h * 1.6, hit / .7, [
      side == 0 ? 0x9CC7F5 : 0xFFB3A8,
      0xFFFFFF,
    ], 12);
}

/// A flame for days in a row. It grows and changes color with them.
void paintStreak(
  FxCanvas c,
  double x,
  double y,
  double r,
  int days,
  double t, {
  bool asleep = false,
}) {
  final rgb = asleep
      ? 0x8A90A3
      : days >= 100
      ? 0x9B5DE5
      : days >= 30
      ? 0x3F9BF0
      : days >= 7
      ? 0xF0532D
      : 0xFF8A3D;
  final lick = asleep ? 0.0 : math.sin(t * 8) * .06;
  if (!asleep) c.glow(x, y, r * 1.5, r * 1.5, rgb, .4);
  c.shape(FxShape.flame, x, y, r, lick, 1, rgb, 1);
  c.shape(
    FxShape.flame,
    x,
    y + r * .3,
    r * (.62 + lick),
    -lick,
    1,
    mixRgb(rgb, 0xFFE27A, .7),
    1,
  );
  c.shape(FxShape.flame, x, y + r * .52, r * .32, lick, 1, 0xFFF9E0, 1);
}

// ---------- Snakes and ladders ----------
const snakeLadders = {
  1: 38, 4: 14, 9: 31, 21: 42, 28: 84, 36: 44, 51: 67, 71: 91, 80: 100, //
};
const snakeSnakes = {
  16: 6,
  47: 26,
  49: 11,
  56: 53,
  62: 19,
  64: 60,
  87: 24,
  93: 73,
  95: 75,
  98: 78, //
};

/// Six seats: the four colors of the other games and two more.
const snakeSeatColors = [
  0xE5484D, 0x2FA36B, 0xF2B93B, 0x3F7FE8, 0x9B5DE5, 0x14B8A6, //
];
const _snakeSkins = [
  0x2FA36B, 0xE5484D, 0x9B5DE5, 0xE8912E, 0x3F7FE8, 0x14B8A6, 0xD946EF, //
];
const snakeStep = .16, snakeSlide = .8;

/// The middle of square [n] in squares from the top left (0–10). Square 1 is bottom left and the rows wind
/// back and forth; 0 is the start, at the corner of the first square.
(double, double) snakeSpot(int n) {
  if (n <= 0) return (.22, 9.8);
  final row = (n - 1) ~/ 10, i = (n - 1) % 10;
  final col = row.isEven ? i : 9 - i;
  return (col + .5, 9.5 - row);
}

/// A snake's body from its head to its tail, as a gentle wave; the same line carries a piece down.
(double, double) _snakeAt(int head, int tail, double s, double wave) {
  final (x1, y1) = snakeSpot(head);
  final (x2, y2) = snakeSpot(tail);
  final dx = x2 - x1, dy = y2 - y1;
  final len = math.sqrt(dx * dx + dy * dy);
  final nx = -dy / len, ny = dx / len;
  final bend = math.sin(s * math.pi * 3 + wave) * .38 * math.sin(s * math.pi);
  return (x1 + dx * s + nx * bend, y1 + dy * s + ny * bend);
}

/// How long the last move takes to watch.
double snakeMoveSeconds(int from, int to, int end, int dice) {
  final walk = from + dice > 100 ? (100 - from) + (100 - to) : to - from;
  return diceSeconds + walk * snakeStep + (end != to ? snakeSlide : 0) + .3;
}

/// [at]: where each seat stands now. [move]: the last throw, or null.
void paintSnakes(
  FxCanvas c,
  double size,
  List<int> at,
  List<bool> out,
  double t,
  double dt, {
  int turn = -1,
  ({int seat, int from, int to, int end, int dice})? move,
}) {
  final u = size / 10.6;
  final pad = u * .3;
  double px(double v) => pad + v * u;
  // The board: a frame, then squares in two soft tones that change by row, numbered.
  c.box(size / 2, size / 2, size, size, u * .5, 0, 0x6B4423, 1);
  c.box(
    size / 2,
    size / 2,
    size - u * .14,
    size - u * .14,
    u * .45,
    0,
    0xFDF6E3,
    1,
  );
  const tones = [0xFDE7C7, 0xD9F2E3, 0xDDE8FB, 0xF8DDE6, 0xEDE3FB];
  for (var n = 1; n <= 100; n++) {
    final (x, y) = snakeSpot(n);
    final row = (n - 1) ~/ 10;
    final tone = tones[row % tones.length];
    c.box(
      px(x),
      px(y),
      u * .95,
      u * .95,
      u * .14,
      0,
      n.isEven ? tone : mixRgb(tone, 0xFFFFFF, .55),
      1,
    );
    c.text('$n', px(x - .3), px(y - .3), u * .24, 0x8A7356, .9);
  }
  final (hx, hy) = snakeSpot(100);
  c.shape(FxShape.crown, px(hx), px(hy) + u * .08, u * .5, 0, 1, 0xC8901A, .85);

  // Ladders: two rails and their rungs, with a little light running up them.
  for (final e in snakeLadders.entries) {
    final (x1, y1) = snakeSpot(e.key);
    final (x2, y2) = snakeSpot(e.value);
    final dx = x2 - x1, dy = y2 - y1;
    final len = math.sqrt(dx * dx + dy * dy);
    final nx = -dy / len * .2, ny = dx / len * .2;
    for (final side in [-1.0, 1.0]) {
      c.line(
        px(x1 + nx * side),
        px(y1 + ny * side) + u * .04,
        px(x2 + nx * side),
        px(y2 + ny * side) + u * .04,
        u * .12,
        0x5A3A16,
        .45,
      );
      c.line(
        px(x1 + nx * side),
        px(y1 + ny * side),
        px(x2 + nx * side),
        px(y2 + ny * side),
        u * .1,
        0xB7792F,
        1,
      );
    }
    final rungs = (len * 2.4).round();
    for (var k = 1; k < rungs; k++) {
      final f = k / rungs;
      c.line(
        px(x1 + dx * f - nx),
        px(y1 + dy * f - ny),
        px(x1 + dx * f + nx),
        px(y1 + dy * f + ny),
        u * .08,
        0xD9A45A,
        1,
      );
    }
    final run = (t * .35 + e.key * .13) % 1;
    c.glow(
      px(x1 + dx * run),
      px(y1 + dy * run),
      u * .35,
      u * .35,
      0xFFF1C1,
      .45,
    );
  }

  // Snakes: a body that thins to the tail and slowly moves, a head with eyes and a flicking tongue.
  var k = 0;
  for (final e in snakeSnakes.entries) {
    final skin = _snakeSkins[k++ % _snakeSkins.length];
    final wave = t * 1.6 + e.key;
    const n = 18;
    for (var i = n; i >= 0; i--) {
      final s = i / n;
      final (x, y) = _snakeAt(e.key, e.value, s, wave);
      final r = u * (.2 - .14 * s);
      c.dot(px(x), px(y) + r * .25, r, mixRgb(skin, 0x0B1A10, .45), .9);
      c.dot(px(x), px(y), r, i.isEven ? skin : mixRgb(skin, 0xFFFFFF, .25), 1);
    }
    final (x, y) = _snakeAt(e.key, e.value, 0, wave);
    final (bx, by) = _snakeAt(e.key, e.value, .05, wave);
    final ax = x - bx, ay = y - by, al = math.sqrt(ax * ax + ay * ay) + 1e-6;
    final fx = ax / al, fy = ay / al;
    c.dot(px(x), px(y), u * .27, mixRgb(skin, 0x000000, .1), 1);
    for (final side in [-1.0, 1.0]) {
      final ex = x + fx * .08 - fy * .12 * side,
          ey = y + fy * .08 + fx * .12 * side;
      c.dot(px(ex), px(ey), u * .075, 0xFFFFFF, 1);
      c.dot(px(ex + fx * .02), px(ey + fy * .02), u * .04, 0x111111, 1);
    }
    if (math.sin(t * 3 + e.key) > .55) {
      c.line(
        px(x + fx * .25),
        px(y + fy * .25),
        px(x + fx * .45),
        px(y + fy * .45),
        u * .05,
        0xE5484D,
        1,
      );
    }
  }

  // The pieces. The moving one replays its throw: the walk, the way back past 100, then the ladder or the snake.
  final crowd = <int, int>{};
  for (var seat = 0; seat < at.length; seat++) {
    if (!out[seat]) crowd[at[seat]] = (crowd[at[seat]] ?? 0) + 1;
  }
  final seen = <int, int>{};
  for (var seat = 0; seat < at.length; seat++) {
    if (out[seat]) continue;
    var (x, y) = snakeSpot(at[seat]);
    var lift = 0.0;
    final m = move != null && move.seat == seat ? move : null;
    if (m != null) {
      final path = <int>[
        for (var s = m.from + 1; s <= math.min(100, m.from + m.dice); s++) s,
        if (m.from + m.dice > 100)
          for (var s = 99; s >= m.to; s--) s,
      ];
      final w = dt - diceSeconds;
      final walking = path.length * snakeStep;
      if (w < 0) {
        (x, y) = snakeSpot(m.from);
      } else if (w < walking && path.isNotEmpty) {
        final p = w / snakeStep, i = p.floor(), f = p - i;
        final (ax, ay) = snakeSpot(i == 0 ? m.from : path[i - 1]);
        final (bx, by) = snakeSpot(path[i]);
        x = ax + (bx - ax) * f;
        y = ay + (by - ay) * f;
        lift = math.sin(f * math.pi) * .45;
      } else if (m.end != m.to && w < walking + snakeSlide) {
        final p = _ease((w - walking) / snakeSlide);
        if (m.end > m.to) {
          final (ax, ay) = snakeSpot(m.to);
          final (bx, by) = snakeSpot(m.end);
          x = ax + (bx - ax) * p;
          y = ay + (by - ay) * p;
          lift = .3;
        } else {
          (x, y) = _snakeAt(m.to, m.end, p, t * 1.6 + m.to);
        }
      }
    }
    final n = crowd[at[seat]] ?? 1;
    final i = seen[at[seat]] = (seen[at[seat]] ?? -1) + 1;
    final settled =
        m == null || dt > snakeMoveSeconds(m.from, m.to, m.end, m.dice);
    final dx = settled && n > 1 ? (i - (n - 1) / 2) * .22 : 0.0;
    final mine = seat == turn && settled;
    _pawn(
      c,
      px(x + dx),
      px(y) + u * .12,
      u * (n > 1 && settled ? .78 : .95),
      snakeSeatColors[seat % snakeSeatColors.length],
      (lift + (mine ? math.sin(t * 6).abs() * .16 : 0)) * u,
      glow: mine ? .6 + .3 * math.sin(t * 6) : 0,
    );
  }
  // Light where the piece arrived: gold after a ladder or on 100, red after a snake.
  if (move != null && move.end != move.to || (move?.end == 100)) {
    final m = move!;
    final w =
        dt -
        diceSeconds -
        (m.from + m.dice > 100
                ? (100 - m.from) + (100 - m.to)
                : m.to - m.from) *
            snakeStep -
        snakeSlide;
    final (x, y) = snakeSpot(m.end);
    final up = m.end > m.to || m.end == 100;
    _burst(
      c,
      px(x),
      px(y),
      u * 2.2,
      w / 1.1,
      up ? [0xFFD36A, 0xFFFFFF, 0x2FA36B] : [0xE5484D, 0x111111, 0xFFB4B4],
      20,
    );
  }
}

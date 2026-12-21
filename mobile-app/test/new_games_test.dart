import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:samar/fx/engine.dart';
import 'package:samar/games/new_boards.dart';

class _Counter implements FxCanvas {
  int drawn = 0;
  void _check(List<double> values) {
    for (final v in values) {
      if (!v.isFinite) throw StateError('not a number: $values');
    }
    drawn++;
  }

  @override
  void dot(double x, double y, double r, int rgb, double a) =>
      _check([x, y, r, a]);
  @override
  void glow(double x, double y, double rx, double ry, int rgb, double a) =>
      _check([x, y, rx, ry, a]);
  @override
  void line(
    double x1,
    double y1,
    double x2,
    double y2,
    double w,
    int rgb,
    double a,
  ) => _check([x1, y1, x2, y2, w, a]);
  @override
  void shape(
    FxShape s,
    double x,
    double y,
    double size,
    double angle,
    double flip,
    int rgb,
    double a,
  ) => _check([x, y, size, angle, a]);
  @override
  void ring(
    double x,
    double y,
    double r,
    double w,
    List<int> colors,
    double angle,
    double a,
  ) => _check([x, y, r, w, a]);
  @override
  void box(
    double x,
    double y,
    double w,
    double h,
    double corner,
    double angle,
    int rgb,
    double a,
  ) => _check([x, y, w, h, a]);
  @override
  void poly(List<double> points, int rgb, double a) => _check([...points, a]);
  @override
  void text(
    String v,
    double x,
    double y,
    double size,
    int rgb,
    double a, {
    bool left = false,
    double angle = 0,
    bool mirror = false,
  }) => _check([x, y, size, a]);
}

void main() {
  final rack = <PoolBall>[
    (id: 0, x: .5, y: .5, inside: false),
    for (var i = 1; i <= 15; i++)
      (id: i, x: 1.5 + (i % 5) * .045, y: .3 + (i ~/ 5) * .06, inside: false),
  ];

  test('the table fits its space, upright on a tall one, and a touch finds its point again', () {
    for (final (w, h) in const [
      (360.0, 300.0),
      (360.0, 640.0),
      (300.0, 900.0),
    ]) {
      final l = PoolLayout(w, h);
      expect(l.size.w <= w + .01 && l.size.h <= h + .01, true);
      expect(l.upright, h / w > 1.25);
      final (sx, sy) = l.at(1.3, .4);
      final (x, y) = l.back(sx, sy);
      expect((x - 1.3).abs() < 1e-9 && (y - .4).abs() < 1e-9, true);
    }
  });

  test('the balls follow the frames of a shot and sink into their pocket', () {
    final paths = {
      0: [500, 500, 600, 500, 700, 500],
      3: [1000, 0, 1000, -12],
    };
    final pots = {3: 1};
    final start = poolBallsAt(rack, paths, pots, 25, 0);
    expect(start.first.$1.x, .5);
    final mid = poolBallsAt(rack, paths, pots, 25, poolStrike + 1.5 / 25);
    expect((mid.first.$1.x - .65).abs() < 1e-9, true);
    final late = poolBallsAt(rack, paths, pots, 25, poolStrike + 10 / 25);
    expect(late.firstWhere((e) => e.$1.id == 3).$2, 1);
    expect(late.firstWhere((e) => e.$1.id == 3).$1.inside, true);
  });

  test('the guide stops at the first ball in the way, or at a cushion', () {
    final hit = poolAim(rack, .5, .5, -math.pi / 2);
    // Nothing between the white and the near cushion.
    expect(hit.ball == null, true);
    expect((hit.y - poolR).abs() < 1e-9, true);
    final aimed = poolAim(
      rack,
      .5,
      .5,
      math.atan2(rack[1].y - .5, rack[1].x - .5),
    );
    expect(aimed.ball != null, true);
  });

  test('the table, a shot and the aim draw on any screen at any moment', () {
    final paths = {
      0: [
        for (var i = 0; i < 40; i++) ...[500 + i * 20, 500],
      ],
    };
    for (final (w, h) in const [(360.0, 300.0), (360.0, 700.0)]) {
      for (var t = 0.0; t < 3; t += .1) {
        final c = _Counter();
        paintPool(
          c,
          PoolLayout(w, h),
          rack,
          t,
          t,
          paths: paths,
          shotAngle: 0,
          shotPower: .8,
          won: t > 1,
        );
        expect(c.drawn > 30 && c.drawn < 900, true);
        final aim = _Counter();
        paintPool(aim, PoolLayout(w, h), rack, t, 99, aim: t, inHand: true);
        expect(aim.drawn > 30, true);
      }
    }
  });

  test('hopscotch walks the same squares as the server, and draws every moment of a throw', () {
    expect(hopTrip(3), [1, 2, 4, 5, 6, 7, 8, 9, 10, 9, 8, 7, 6, 5, 4, 2, 1]);
    for (final m in <HopThrow>[
      (seat: 0, target: 4, landed: 4, fell: null, done: true),
      (seat: 1, target: 7, landed: 7, fell: 5, done: false),
      (seat: 0, target: 9, landed: 0, fell: null, done: false),
      (seat: 2, target: 10, landed: 10, fell: null, done: true),
    ]) {
      final end = hopSeconds(m);
      for (var dt = 0.0; dt < end + 1; dt += .05) {
        final c = _Counter();
        paintHop(
          c,
          300,
          520,
          [m.target, 3, 0],
          [false, false, false],
          m.seat,
          dt,
          dt,
          move: m,
        );
        expect(c.drawn > 40 && c.drawn < 900, true, reason: '$m $dt');
      }
    }
    final idle = _Counter();
    paintHop(idle, 300, 520, [0, 0], [false, false], 0, 1, 1);
    expect(idle.drawn > 40, true);
  });
}

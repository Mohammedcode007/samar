import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:samar/fx/engine.dart';
import 'package:samar/games/boards.dart';

/// Counts what is drawn and refuses a number that a phone cannot draw.
class _Counter implements FxCanvas {
  int drawn = 0;
  void _check(List<double> all) {
    drawn++;
    if (all.any((v) => !v.isFinite)) throw StateError('not a number: $all');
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
  ) => _check([x, y, size, angle, flip, a]);
  @override
  void ring(
    double x,
    double y,
    double r,
    double w,
    List<int> colors,
    double angle,
    double a,
  ) => _check([x, y, r, w, angle, a]);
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
  ) => _check([x, y, w, h, corner, angle, a]);
  @override
  void poly(List<double> points, int rgb, double a) => _check([...points, a]);
  @override
  void text(
    String value,
    double x,
    double y,
    double size,
    int rgb,
    double a, {
    bool left = false,
    double angle = 0,
    bool mirror = false,
  }) => _check([x, y, size, a, angle]);
}

void main() {
  test('every effect draws at every moment, and stays light enough', () {
    for (final name in [...fxNames, 'unknown']) {
      for (var t = 0.0; t < 12; t += .13) {
        final c = _Counter();
        paintFx(c, name, 360, 720, t);
        expect(c.drawn < 900, true, reason: '$name at $t: ${c.drawn}');
        if (t > 1) expect(c.drawn > 0, true, reason: '$name at $t');
      }
    }
  });

  test('the boost lifts off, bursts and fades, on any screen', () {
    for (final (w, h) in const [(360.0, 720.0), (800.0, 400.0)]) {
      for (var t = 0.0; t < boostSeconds; t += .09) {
        final c = _Counter();
        paintFx(c, 'boost', w, h, t);
        expect(c.drawn > 0 && c.drawn < 900, true, reason: '$t: ${c.drawn}');
      }
    }
  });

  test(
    'every animal and vehicle crosses, roars or flies, and leaves on time',
    () {
      for (final MapEntry(key: name, value: a) in actors.entries) {
        for (final (w, h) in const [(360.0, 720.0), (800.0, 400.0)]) {
          var seen = 0;
          for (var t = 0.0; t <= a.seconds; t += .07) {
            final c = _Counter();
            paintFx(c, name, w, h, t);
            expect(c.drawn > 0 && c.drawn < 900, true, reason: '$name $t');
            seen++;
          }
          expect(seen > 20, true);
        }
        expect(a.sound.isNotEmpty, true, reason: name);
      }
    },
  );

  test(
    'a real animation follows the same path, gliding instead of bouncing',
    () {
      for (final MapEntry(key: name, value: a) in actors.entries) {
        var seen = 0;
        for (var t = 0.0; t <= a.seconds; t += .1) {
          final poses = actorPoses(name, 360, 720, t);
          expect(poses.length <= a.herd, true, reason: name);
          for (final p in poses) {
            expect(p.x.isFinite && p.y.isFinite && p.size >= 0, true);
            expect(p.angle.abs() < 1.2, true, reason: '$name ${p.angle}');
            seen++;
          }
          final c = _Counter();
          paintStage(c, name, 360, 720, t);
          expect(c.drawn > 0 && c.drawn < 900, true);
        }
        expect(seen > 0, true, reason: name);
      }
      // A horse with real legs barely rises; the emoji horse has to jump to look like it runs.
      double rise(bool natural) {
        var top = 0.0;
        for (var t = 1.0; t < 3; t += .02) {
          final p = actorPoses(
            'horse_run',
            360,
            720,
            t,
            natural: natural,
          ).single;
          top = math.max(top, 720 * .62 - p.y);
        }
        return top;
      }

      expect(rise(true) < rise(false) * .3, true);
    },
  );

  test(
    'a gift set to stay longer crosses more slowly and still leaves at its end',
    () {
      expect(giftSeconds('lion_roar', 0), actors['lion_roar']!.seconds);
      expect(giftSeconds('lion_roar', 12), 12);
      expect(giftSeconds('hearts', null), 4.2);
      expect(giftSeconds('hearts', 99), 20);
      double where(double t, double? seconds) =>
          actorPoses('horse_run', 360, 720, t, seconds: seconds).single.x;
      expect(
        where(2, 12) > where(2, null),
        true,
      ); // slower: still further right
      expect(
        actorPoses('horse_run', 360, 720, 11.9, seconds: 12).isEmpty ||
            actorPoses('horse_run', 360, 720, 11.9, seconds: 12).single.x < 0,
        true,
      );
    },
  );

  test('gifts in the list move more as they cost more, and never far', () {
    expect(giftTier(10), 0);
    expect(giftTier(100), 1);
    expect(giftTier(1000), 2);
    expect(giftTier(5000), 3);
    expect(giftTier(50000), 4);
    for (final effect in [null, 'sparkle', ...actors.keys]) {
      for (final price in const [5, 100, 900, 4000, 30000]) {
        for (var t = 0.0; t < 20; t += .11) {
          final m = giftMotion(effect, price, t);
          expect(m.dx.abs() < 14 && m.dy.abs() < 14, true, reason: '$effect');
          expect(m.angle.abs() < .5 && (m.scale - 1).abs() < .3, true);
        }
      }
    }
    expect(giftSound('lion_roar', ''), 'roar');
    expect(giftSound('lion_roar', 'growl'), 'growl');
    expect(giftSound('hearts', null), '');
    expect(giftSound('lion_roar', 'none'), '');
  });

  test('the squares of snakes and ladders wind up the board', () {
    expect(snakeSpot(1), (.5, 9.5));
    expect(snakeSpot(10), (9.5, 9.5));
    expect(snakeSpot(11), (9.5, 8.5));
    expect(snakeSpot(100), (.5, .5));
    for (final e in {...snakeLadders, ...snakeSnakes}.entries) {
      expect(e.key != e.value && e.value >= 1 && e.value <= 100, true);
    }
    expect(
      snakeMoveSeconds(97, 98, 78, 5) > snakeMoveSeconds(97, 98, 98, 1),
      true,
    );
  });

  test('every frame draws, also one this version does not know', () {
    for (final style in [
      'ring',
      'neon',
      'flame',
      'stars',
      'petals',
      'wings',
      'crown',
      'diamond',
      'hearts',
      'orbit',
      'lightning',
      'aurora',
      'snow',
      'galaxy', //
      'later',
    ]) {
      // With one color or three, and at moments when the lightning flashes and when it rests.
      for (final colors in const [
        [0xF8DE9A],
        [0x8FD3FF, 0xB58BF5, 0xFFFFFF],
      ]) {
        for (final t in const [0.0, 0.7, 2.5, 5.3]) {
          final c = _Counter();
          paintFrame(c, style, colors, 40, 40, 30, t, spin: true);
          expect(c.drawn > 0, true, reason: style);
        }
      }
    }
  });

  test('every badge and rank mark draws at every moment', () {
    expect(emblemNames.length, 16);
    for (var t = 0.0; t < 8; t += .21) {
      for (final name in [...emblemNames, 'unknown']) {
        final c = _Counter();
        paintBadge(c, name, const [0xE9B949, 0x3B8BE8], 40, 40, 30, t);
        expect(c.drawn > 0, true, reason: name);
      }
      for (final role in rankColors.keys) {
        final c = _Counter();
        paintRank(c, role, 10, 10, 8, t);
        expect(c.drawn > 0, true, reason: role);
      }
      final none = _Counter();
      paintRank(none, 'member', 10, 10, 8, t);
      expect(none.drawn, 0);
    }
  });

  test(
    'the ludo road has 52 squares next to each other, and home at its end',
    () {
      for (var color = 0; color < 4; color++) {
        final seen = <String>{};
        for (var at = 0; at <= 56; at++) {
          final (x, y) = ludoSpot(color, at, 0);
          expect(x >= 0 && x <= 14 && y >= 0 && y <= 14, true);
          expect(seen.add('$x:$y'), true, reason: '$color at $at');
          if (at == 0) continue;
          final (a, b) = ludoSpot(color, at - 1, 0);
          expect((x - a).abs() <= 1 && (y - b).abs() <= 1, true, reason: '$at');
        }
      }
    },
  );

  test('every board draws at every moment of a move', () {
    for (var dt = 0.0; dt < 4; dt += .07) {
      final boards = <void Function(_Counter)>[
        (c) => paintLudo(
          c,
          300,
          const [
            LudoSeat(0, [5, -1, 30, 56]),
            LudoSeat(2, [12, 12, -1, 53]),
          ],
          dt,
          dt,
          turn: 0,
          can: const [0],
          move: (
            seat: 0,
            token: 0,
            from: 1,
            to: 5,
            captured: const [(1, 0, 9)],
          ),
        ),
        (c) => paintConnect(
          c,
          300,
          290,
          const [
            [0, 1],
            [0],
            [0],
            [0],
            [],
            [],
            [],
          ],
          dt,
          dt,
          last: (3, 0),
          line: const [(0, 0), (1, 0), (2, 0), (3, 0)],
          hover: 4,
        ),
        (c) => paintRace(
          c,
          300,
          120,
          [
            Runner('a', 2, 3, since: dt, mine: true),
            Runner('b', 3, 3, slip: true, since: dt, place: 1),
          ],
          10,
          dt,
        ),
        (c) => paintTheatre(c, 300, 200, dt, dt, opening: true, cheer: dt),
        (c) => paintDuel(c, 300, 28, dt / 4, dt, dt, 1),
        (c) => paintClock(c, 20, 20, 15, 1 - dt / 4, dt),
        (c) => paintStreak(c, 20, 20, 15, 40, dt),
        for (var v = 1; v <= 6; v++) (c) => paintDice(c, 20, 20, 30, v, dt, dt),
        for (final m in const [
          (
            seat: 0,
            from: 0,
            to: 1,
            end: 38,
            dice: 1,
          ), // a ladder from the start
          (seat: 1, from: 12, to: 16, end: 6, dice: 4), // a snake
          (
            seat: 0,
            from: 97,
            to: 98,
            end: 78,
            dice: 5,
          ), // back from 100, then a snake
          (seat: 1, from: 94, to: 100, end: 100, dice: 6), // the end
        ])
          (c) => paintSnakes(
            c,
            320,
            [m.seat == 0 ? m.end : 40, m.seat == 1 ? m.end : 40, 0],
            const [false, false, true],
            dt,
            dt,
            turn: 1,
            move: m,
          ),
      ];
      for (final b in boards) {
        final c = _Counter();
        b(c);
        expect(c.drawn > 0 && c.drawn < 900, true, reason: '${c.drawn}');
      }
    }
  });

  test('a line of dominoes always stays inside its box', () {
    final line = <(int, int)>[];
    for (var i = 0; i < 28; i++) {
      line.add((i % 7, i % 4 == 0 ? i % 7 : (i + 1) % 7));
      for (final (w, h) in const [
        (320.0, 150.0),
        (380.0, 220.0),
        (240.0, 120.0),
      ]) {
        final places = dominoLayout(line, w, h);
        expect(places.length, line.length);
        for (final p in places) {
          expect(
            p.x >= 0 && p.x <= w && p.y >= 0 && p.y <= h,
            true,
            reason: '${line.length} in $w x $h: ${p.x}, ${p.y}',
          );
        }
      }
    }
  });

  test('an outline is a start and whole curves', () {
    expect(outlines.length, FxShape.values.length);
    for (final o in outlines.values) {
      expect((o.length - 2) % 6, 0);
    }
  });
}

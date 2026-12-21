import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import 'game_views.dart';
import 'games_state.dart';
import 'new_boards.dart';

// ---------- Billiards ----------
class PoolView extends StatefulWidget {
  const PoolView(this.game, this.myId, this.play, this.room, {super.key});
  final Game game;
  final String myId;
  final Play play;
  final double room;
  @override
  State<PoolView> createState() => _PoolViewState();
}

class _PoolViewState extends State<PoolView> {
  double? _aim;
  double _power = .6;
  (double, double)? _place; // where I put the white ball, when it is in my hand
  bool _dragBall = false, _sending = false;
  final _timers = <Timer>[];

  Game get game => widget.game;
  List<Json> get _players => mapList(game.view['players'], (p) => p);
  int get _turn => game.view['turn'] as int? ?? 0;
  bool get _inHand => game.view['inHand'] == true;
  bool get _mine =>
      game.live &&
      game.phase == 'aim' &&
      _players.length > _turn &&
      _players[_turn]['user'] == widget.myId;

  List<PoolBall> get _balls => [
    for (final b in mapList(game.view['balls'], (b) => b))
      (
        id: b['id'] as int,
        x: (b['x'] as num).toDouble(),
        y: (b['y'] as num).toDouble(),
        inside: b['in'] as bool,
      ),
  ];

  /// The balls with the white where I put it.
  List<PoolBall> get _table {
    final p = _place;
    return [
      for (final b in _balls)
        if (b.id == 0 && p != null)
          (id: 0, x: p.$1, y: p.$2, inside: false)
        else if (b.id == 0 && b.inside)
          (id: 0, x: .5, y: .5, inside: false)
        else
          b,
    ];
  }

  @override
  void didUpdateWidget(PoolView old) {
    super.didUpdateWidget(old);
    if (old.game.move == game.move) return;
    _place = null;
    final last = game.last;
    if (last?['kind'] != 'shot') return;
    // A tap of the cue, then a knock for every ball that falls in, at the moment it falls.
    for (final t in _timers) {
      t.cancel();
    }
    _timers
      ..clear()
      ..add(
        Timer(
          Duration(milliseconds: (poolStrike * 1000).round()),
          HapticFeedback.lightImpact,
        ),
      );
    final fps = last!['fps'] as int? ?? 25;
    for (final p in (last['pots'] as List? ?? const [])) {
      final frame = (p as List)[1] as int;
      _timers.add(
        Timer(
          Duration(milliseconds: ((poolStrike + frame / fps) * 1000).round()),
          HapticFeedback.mediumImpact,
        ),
      );
    }
  }

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    super.dispose();
  }

  Future<void> _shoot() async {
    final aim = _aim;
    if (aim == null || _sending) return;
    setState(() => _sending = true);
    try {
      await widget.play({
        'type': 'shoot',
        'angle': aim,
        'power': _power,
        if (_inHand && _place != null)
          'place': {'x': _place!.$1, 'y': _place!.$2},
      });
      _aim = null;
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  bool _free(double x, double y) =>
      x > poolR * 2 &&
      x < poolW - poolR * 2 &&
      y > poolR * 2 &&
      y < poolH - poolR * 2 &&
      _balls.every(
        (b) =>
            b.id == 0 ||
            b.inside ||
            math.sqrt((b.x - x) * (b.x - x) + (b.y - y) * (b.y - y)) >
                poolR * 2.9,
      );

  void _touch(PoolLayout l, Offset at, {bool start = false}) {
    if (!_mine) return;
    final (tx, ty) = l.back(at.dx, at.dy);
    final cue = _table.firstWhere((b) => b.id == 0);
    if (start) {
      final d = math.sqrt(
        (tx - cue.x) * (tx - cue.x) + (ty - cue.y) * (ty - cue.y),
      );
      _dragBall = _inHand && d < poolR * 3;
    }
    setState(() {
      if (_dragBall) {
        if (_free(tx, ty)) _place = (tx, ty);
      } else {
        _aim = math.atan2(ty - cue.y, tx - cue.x);
      }
    });
  }

  String _status(BuildContext context) {
    final s = context.s;
    final last = game.last;
    if (game.phase == 'over' || game.ended) {
      final w = game.view['winner'] as int?;
      final why = game.view['why'] as String?;
      if (w == null || w >= _players.length) return s('gameOver');
      return s(why == 'eightEarly' ? 'pool.lostEight' : 'pool.won', {
        'name': game.name(_players[w]['user'] as String),
      });
    }
    if (game.phase == 'show') return s('pool.rolling');
    final name = game.name(_players[_turn]['user'] as String);
    final foul = last?['kind'] == 'shot' ? last!['foul'] as String? : null;
    final lines = [
      if (foul != null) s('pool.foul.$foul'),
      if (last?['kind'] == 'timeout') s('pool.timeout'),
      if (_mine && _inHand)
        s('pool.inHand')
      else if (_mine)
        s('pool.yourShot')
      else
        s('turnOf', {'name': name}),
    ];
    return lines.join(' — ');
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final width = MediaQuery.sizeOf(context).width - 20;
    final l = PoolLayout(width, math.max(180.0, widget.room - 150));
    final last = game.last;
    final shot = last?['kind'] == 'shot' && last!['paths'] != null
        ? last
        : null;
    final paths = <int, List<int>>{
      for (final p in (shot?['paths'] as List? ?? const []))
        (p as List)[0] as int: [for (final v in p.skip(1)) v as int],
    };
    final pots = <int, int>{
      for (final p in (shot?['pots'] as List? ?? const []))
        (p as List)[0] as int: p[1] as int,
    };
    final won = game.phase == 'over' && game.view['winner'] != null;
    final balls = shot == null ? _table : _balls;
    return Column(
      children: [
        Row(
          children: [
            for (final (i, p) in _players.indexed) ...[
              if (i == 1)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: game.live && game.phase == 'aim'
                      ? TurnClock(game, total: 30, size: 36)
                      : const SizedBox(width: 36),
                ),
              Expanded(
                child: SeatChip(
                  name: game.name(p['user'] as String),
                  user: game.people[p['user']],
                  color: Color(0xFF000000 | (i == 0 ? 0xF2C12E : 0x3F7FE8)),
                  active: game.live && i == _turn,
                  out: p['out'] as bool? ?? false,
                  note: p['group'] == null
                      ? null
                      : '${s('pool.${p['group']}')} · ${context.number(p['left'] as int? ?? 0)}',
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        GestureDetector(
          onPanStart: (d) => _touch(l, d.localPosition, start: true),
          onPanUpdate: (d) => _touch(l, d.localPosition),
          onTapDown: (d) => _touch(l, d.localPosition, start: true),
          child: MoveBoard(
            move: game.move,
            size: Size(l.size.w, l.size.h),
            paint: (c, box, t, dt) => paintPool(
              c,
              l,
              balls,
              t,
              dt,
              paths: paths,
              pots: pots,
              fps: shot?['fps'] as int? ?? 25,
              shotAngle: shot == null
                  ? null
                  : (shot['angle'] as num).toDouble(),
              shotPower: shot == null ? 0 : (shot['power'] as num).toDouble(),
              aim: _mine ? _aim : null,
              power: _power,
              inHand: _mine && _inHand,
              won: won,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          _status(context),
          textAlign: TextAlign.center,
          maxLines: 2,
          style: context.text.labelLarge,
        ),
        if (_mine)
          Row(
            children: [
              const Icon(Icons.bolt, size: 20),
              Expanded(
                child: Slider(
                  value: _power,
                  min: .05,
                  max: 1,
                  label: s('pool.power'),
                  onChanged: (v) => setState(() => _power = v),
                ),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.sports_baseball_outlined),
                label: Text(s('pool.shoot')),
                onPressed: _aim == null || _sending ? null : _shoot,
              ),
            ],
          ),
        if (_mine && _aim == null)
          Text(s('pool.howToAim'), style: context.text.bodySmall),
      ],
    );
  }
}

// ---------- Hopscotch ----------
class HopView extends StatefulWidget {
  const HopView(this.game, this.myId, this.play, this.room, {super.key});
  final Game game;
  final String myId;
  final Play play;
  final double room;
  @override
  State<HopView> createState() => _HopViewState();
}

class _HopViewState extends State<HopView> {
  final _timers = <Timer>[];
  Game get game => widget.game;
  List<Json> get _players => mapList(game.view['players'], (p) => p);
  int get _turn => game.view['turn'] as int? ?? 0;
  bool get _mine =>
      game.live &&
      game.phase == 'throw' &&
      _players.length > _turn &&
      _players[_turn]['user'] == widget.myId;

  HopThrow? get _throw {
    final last = game.last;
    if (last?['kind'] != 'throw') return null;
    return (
      seat: last!['seat'] as int,
      target: last['target'] as int,
      landed: last['landed'] as int,
      fell: last['fell'] as int?,
      done: last['done'] as bool,
    );
  }

  @override
  void didUpdateWidget(HopView old) {
    super.didUpdateWidget(old);
    if (old.game.move == game.move) return;
    final m = _throw;
    if (m == null) return;
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
    HapticFeedback.selectionClick();
    // A tap when the stone lands, a light one for each hop, a strong one for a fall.
    _timers.add(
      Timer(
        Duration(milliseconds: (hopThrow * 750).round()),
        HapticFeedback.lightImpact,
      ),
    );
    if (m.landed == m.target) {
      final hops = m.fell == null ? hopTrip(m.target).length : m.fell! + 1;
      for (var i = 1; i <= hops; i++) {
        _timers.add(
          Timer(
            Duration(milliseconds: ((hopThrow + i * hopHop) * 1000).round()),
            HapticFeedback.selectionClick,
          ),
        );
      }
      if (m.fell != null) {
        _timers.add(
          Timer(
            Duration(
              milliseconds: ((hopThrow + hops * hopHop + .3) * 1000).round(),
            ),
            HapticFeedback.heavyImpact,
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    super.dispose();
  }

  String _status(BuildContext context) {
    final s = context.s;
    if (game.phase == 'over' || game.ended) {
      final w = game.view['winner'] as int?;
      if (w == null || w >= _players.length) return s('gameOver');
      return s('hop.won', {'name': game.name(_players[w]['user'] as String)});
    }
    final m = _throw;
    if (game.phase == 'show' && m != null) {
      final name = game.name(_players[m.seat]['user'] as String);
      if (m.landed != m.target) return s('hop.missed', {'name': name});
      if (m.fell != null) return s('hop.fell', {'name': name});
      return s('hop.hopping', {'name': name, 'n': context.number(m.target)});
    }
    final target = (_players[_turn]['at'] as int) + 1;
    return _mine
        ? s('hop.yourTurn', {'n': context.number(target)})
        : s('turnOf', {'name': game.name(_players[_turn]['user'] as String)});
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final height = math.max(260.0, widget.room - 120);
    final width = math.min(MediaQuery.sizeOf(context).width - 20, height * .62);
    final m = _throw;
    return Column(
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          alignment: WrapAlignment.center,
          children: [
            for (final (i, p) in _players.indexed)
              SeatChip(
                name: game.name(p['user'] as String),
                user: game.people[p['user']],
                color: Color(0xFF000000 | hopColors[i % hopColors.length]),
                active: game.live && i == _turn,
                out: p['out'] as bool? ?? false,
                note: '${context.number(p['at'] as int)}/10',
              ),
          ],
        ),
        const SizedBox(height: 6),
        MoveBoard(
          move: game.move,
          size: Size(width, height),
          paint: (c, box, t, dt) => paintHop(
            c,
            box.width,
            box.height,
            [for (final p in _players) p['at'] as int],
            [for (final p in _players) p['out'] as bool? ?? false],
            game.live ? _turn : -1,
            t,
            dt,
            move: m == null || dt > hopSeconds(m) + 3 ? null : m,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (game.live && game.phase == 'throw') ...[
              TurnClock(game, total: 15, size: 36),
              const SizedBox(width: 10),
            ],
            Flexible(
              child: Text(
                _status(context),
                maxLines: 2,
                textAlign: TextAlign.center,
                style: context.text.labelLarge,
              ),
            ),
            if (_mine) ...[
              const SizedBox(width: 10),
              FilledButton.icon(
                icon: const Text('🪨'),
                label: Text(s('hop.throw')),
                onPressed: () => widget.play({'type': 'throw'}),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../fx/engine.dart';
import '../fx/fx.dart';
import '../shared/widgets.dart';
import 'arena.dart';
import 'boards.dart';
import 'games_state.dart';
import 'new_views.dart';

typedef Play = Future<void> Function(Json action);

/// Draws a board with two clocks: the screen's own, and the seconds since the last move.
class MoveBoard extends StatefulWidget {
  const MoveBoard({
    super.key,
    required this.move,
    required this.paint,
    this.size = Size.infinite,
    this.child,
  });
  final int move;
  final void Function(FxCanvas c, Size size, double t, double dt) paint;
  final Size size;
  final Widget? child;
  @override
  State<MoveBoard> createState() => _MoveBoardState();
}

class _MoveBoardState extends State<MoveBoard> {
  bool _fresh = false;
  double _from = -99;

  @override
  void didUpdateWidget(MoveBoard old) {
    super.didUpdateWidget(old);
    if (old.move != widget.move) _fresh = true;
  }

  @override
  Widget build(BuildContext context) {
    final still = context.still;
    return FxPaint(
      (c, size, t) {
        if (_fresh) {
          _fresh = false;
          _from = still ? t - 99 : t;
        }
        widget.paint(c, size, t, t - _from);
      },
      size: widget.size,
      child: widget.child,
    );
  }
}

/// The time that is left, as a ring with a number inside.
class TurnClock extends StatelessWidget {
  const TurnClock(this.game, {super.key, required this.total, this.size = 44});
  final Game game;
  final double total, size;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Stack(
      alignment: Alignment.center,
      children: [
        FxPaint(
          (c, box, t) => paintClock(
            c,
            box.width / 2,
            box.height / 2,
            box.width * .4,
            game.left.inMilliseconds / 1000 / total,
            t,
          ),
          size: Size.square(size),
        ),
        StreamBuilder<int>(
          stream: Stream.periodic(const Duration(milliseconds: 250), (i) => i),
          builder: (context, _) => Text(
            context.number((game.left.inMilliseconds / 1000).ceil()),
            style: context.text.labelLarge,
            textScaler: TextScaler.noScaling,
          ),
        ),
      ],
    ),
  );
}

/// A player with their color; a bright edge and a small bounce when it is their turn.
class SeatChip extends StatelessWidget {
  const SeatChip({
    super.key,
    required this.name,
    this.user,
    required this.color,
    this.active = false,
    this.out = false,
    this.note,
  });
  final String name;
  final UserCard? user;
  final Color color;
  final bool active, out;
  final String? note;
  @override
  Widget build(BuildContext context) => AnimatedScale(
    scale: active && !context.still ? 1.06 : 1,
    duration: const Duration(milliseconds: 260),
    curve: Curves.easeOutBack,
    child: Opacity(
      opacity: out ? .4 : 1,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 260),
        padding: const EdgeInsetsDirectional.fromSTEB(4, 4, 10, 4),
        decoration: BoxDecoration(
          color: active ? color.withValues(alpha: .28) : context.colors.raised,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: active ? color : Colors.transparent,
            width: 1.6,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
              child: user == null
                  ? const SizedBox.square(dimension: 24)
                  : Avatar.of(user!, size: 24),
            ),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 84),
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.labelMedium,
              ),
            ),
            if (note != null) ...[
              const SizedBox(width: 5),
              Text(
                note!,
                style: context.text.labelMedium?.copyWith(
                  color: context.colors.warm,
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

Color seatColor(int i) => Color(0xFF000000 | seatColors[i % 4]);

/// The picture of a running game. [room] is the height it may take.
class GameView extends StatelessWidget {
  const GameView({
    super.key,
    required this.game,
    required this.myId,
    required this.play,
    required this.room,
  });
  final Game game;
  final String myId;
  final Play play;
  final double room;
  @override
  Widget build(BuildContext context) => switch (game.game) {
    'arena' => ArenaView(game, myId, play, room),
    'ludo' => LudoView(game, myId, play, room),
    'snakes' => SnakesView(game, myId, play, room),
    'domino' => DominoView(game, myId, play, room),
    'connect4' => ConnectView(game, myId, play, room),
    'quiz' => QuizView(game, myId, play),
    'race' => RaceView(game, myId, play, room),
    'word' => WordView(game, myId, play),
    'talent' => TalentView(game, myId, play, room),
    'pool' => PoolView(game, myId, play, room),
    'hop' => HopView(game, myId, play, room),
    // A newer server may have a game that this version does not know.
    _ => EmptyState(context.s('updateForGame')),
  };
}

// ---------- Ludo ----------
class LudoView extends StatefulWidget {
  const LudoView(this.game, this.myId, this.play, this.room, {super.key});
  final Game game;
  final String myId;
  final Play play;
  final double room;
  @override
  State<LudoView> createState() => _LudoViewState();
}

class _LudoViewState extends State<LudoView> {
  Timer? _only;
  int _dice = 0;
  Game get game => widget.game;
  List<Json> get _players => mapList(game.view['players'], (p) => p);
  int get _turn => game.view['turn'] as int;
  bool get _mine => game.live && _players[_turn]['user'] == widget.myId;
  List<int> get _can => (game.view['can'] as List).cast<int>();

  @override
  void didUpdateWidget(LudoView old) {
    super.didUpdateWidget(old);
    if (old.game.move == game.move) return;
    final kind = game.last?['kind'];
    if (kind == 'roll') {
      _dice++;
      HapticFeedback.selectionClick();
    }
    if (kind == 'move') HapticFeedback.lightImpact();
    _only?.cancel();
    // With one possible piece there is nothing to choose.
    if (_mine && game.phase == 'move' && _can.length == 1) {
      final token = _can.single;
      _only = Timer(const Duration(milliseconds: 1250), () {
        if (mounted && _mine && game.phase == 'move') {
          widget.play({'type': 'move', 'token': token});
        }
      });
    }
  }

  @override
  void dispose() {
    _only?.cancel();
    super.dispose();
  }

  void _tap(Offset at, double size) {
    if (!_mine || game.phase != 'move') return;
    final u = size / 15;
    final me = _players[_turn];
    final tokens = (me['tokens'] as List).cast<int>();
    var best = -1;
    var near = 1.6;
    for (final i in _can) {
      final (x, y) = ludoSpot(me['color'] as int, tokens[i], i);
      final d = (Offset((x + .5) * u, (y + .4) * u) - at).distance / u;
      if (d < near) {
        near = d;
        best = i;
      }
    }
    if (best >= 0) {
      _only?.cancel();
      widget.play({'type': 'move', 'token': best});
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final last = game.last;
    final moved = last?['kind'] == 'move' ? last : null;
    final seats = [
      for (final p in _players)
        LudoSeat(
          p['color'] as int,
          (p['tokens'] as List).cast<int>(),
          out: p['out'] as bool,
        ),
    ];
    final size = math.min(
      MediaQuery.sizeOf(context).width - 20,
      math.max(200.0, widget.room - 122),
    );
    final roll = last?['kind'] == 'roll';
    final ready = _mine && game.phase == 'roll';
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
                color: seatColor(p['color'] as int),
                active: game.live && i == _turn,
                out: p['out'] as bool,
                note: (p['place'] as int) > 0
                    ? '🏅${context.number(p['place'] as int)}'
                    : null,
              ),
          ],
        ),
        const SizedBox(height: 8),
        GestureDetector(
          onTapUp: (d) => _tap(d.localPosition, size),
          child: MoveBoard(
            move: game.move,
            size: Size.square(size),
            paint: (c, box, t, dt) => paintLudo(
              c,
              box.width,
              seats,
              t,
              dt,
              turn: game.live ? _turn : -1,
              can: _mine && game.phase == 'move' ? _can : const [],
              move: moved == null
                  ? null
                  : (
                      seat: moved['seat'] as int,
                      token: moved['token'] as int,
                      from: moved['from'] as int,
                      to: moved['to'] as int,
                      captured: [
                        for (final k in mapList(moved['captured'], (k) => k))
                          (
                            k['seat'] as int,
                            k['token'] as int,
                            k['from'] as int,
                          ),
                      ],
                    ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        if (game.live)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TurnClock(game, total: 20, size: 38),
              const SizedBox(width: 10),
              Semantics(
                button: true,
                label: s('rollDice'),
                child: GestureDetector(
                  onTap: ready ? () => widget.play({'type': 'roll'}) : null,
                  child: MoveBoard(
                    move: _dice,
                    size: const Size.square(66),
                    paint: (c, box, t, dt) => paintDice(
                      c,
                      box.width / 2,
                      box.height / 2 + 4,
                      38,
                      roll || moved != null ? last!['dice'] as int : null,
                      t,
                      dt,
                      color: seatColors[seats[_turn].color],
                      ready: ready,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  ready
                      ? s('rollDice')
                      : _mine && game.phase == 'move'
                      ? s('pickPiece')
                      : s('turnOf', {
                          'name': game.name(_players[_turn]['user'] as String),
                        }),
                  maxLines: 2,
                  style: context.text.labelLarge,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

// ---------- Snakes and ladders ----------
class SnakesView extends StatefulWidget {
  const SnakesView(this.game, this.myId, this.play, this.room, {super.key});
  final Game game;
  final String myId;
  final Play play;
  final double room;
  @override
  State<SnakesView> createState() => _SnakesViewState();
}

class _SnakesViewState extends State<SnakesView> {
  int _dice = 0;
  Game get game => widget.game;
  List<Json> get _players => mapList(game.view['players'], (p) => p);
  int get _turn => game.view['turn'] as int;
  bool get _mine =>
      game.live &&
      game.phase == 'roll' &&
      _players[_turn]['user'] == widget.myId;

  @override
  void didUpdateWidget(SnakesView old) {
    super.didUpdateWidget(old);
    if (old.game.move == game.move || game.last?['kind'] != 'move') return;
    _dice++;
    HapticFeedback.selectionClick();
    final via = game.last?['via'];
    if (via != null) {
      Future.delayed(
        const Duration(milliseconds: 1500),
        via == 'snake'
            ? HapticFeedback.heavyImpact
            : HapticFeedback.mediumImpact,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final last = game.last;
    final moved = last?['kind'] == 'move' ? last : null;
    final size = math.min(
      MediaQuery.sizeOf(context).width - 20,
      math.max(200.0, widget.room - 122),
    );
    final color = Color(
      0xFF000000 | snakeSeatColors[_turn % snakeSeatColors.length],
    );
    final via = moved?['via'] as String?;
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
                color: Color(
                  0xFF000000 | snakeSeatColors[i % snakeSeatColors.length],
                ),
                active: game.live && i == _turn,
                out: p['out'] as bool,
                note: context.number(p['at'] as int),
              ),
          ],
        ),
        const SizedBox(height: 8),
        MoveBoard(
          move: game.move,
          size: Size.square(size),
          paint: (c, box, t, dt) => paintSnakes(
            c,
            box.width,
            [for (final p in _players) p['at'] as int],
            [for (final p in _players) p['out'] as bool],
            t,
            dt,
            turn: game.live ? _turn : -1,
            move: moved == null
                ? null
                : (
                    seat: moved['seat'] as int,
                    from: moved['from'] as int,
                    to: moved['to'] as int,
                    end: moved['end'] as int,
                    dice: moved['dice'] as int,
                  ),
          ),
        ),
        const SizedBox(height: 4),
        if (game.live)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TurnClock(game, total: 15, size: 38),
              const SizedBox(width: 10),
              Semantics(
                button: true,
                label: s('rollDice'),
                child: GestureDetector(
                  onTap: _mine ? () => widget.play({'type': 'roll'}) : null,
                  child: MoveBoard(
                    move: _dice,
                    size: const Size.square(66),
                    paint: (c, box, t, dt) => paintDice(
                      c,
                      box.width / 2,
                      box.height / 2 + 4,
                      38,
                      moved == null || _mine ? null : moved['dice'] as int,
                      t,
                      dt,
                      color: color.toARGB32() & 0xFFFFFF,
                      ready: _mine,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  _mine
                      ? s('rollDice')
                      : via != null && moved?['seat'] == _turn
                      ? s(via == 'ladder' ? 'snakes.up' : 'snakes.down', {
                          'name': game.name(
                            _players[moved!['seat'] as int]['user'] as String,
                          ),
                        })
                      : s('turnOf', {
                          'name': game.name(_players[_turn]['user'] as String),
                        }),
                  maxLines: 2,
                  style: context.text.labelLarge,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

// ---------- Four in a row ----------
class ConnectView extends StatefulWidget {
  const ConnectView(this.game, this.myId, this.play, this.room, {super.key});
  final Game game;
  final String myId;
  final Play play;
  final double room;
  @override
  State<ConnectView> createState() => _ConnectViewState();
}

class _ConnectViewState extends State<ConnectView> {
  int? _over;

  @override
  void didUpdateWidget(ConnectView old) {
    super.didUpdateWidget(old);
    if (old.game.move != widget.game.move) HapticFeedback.lightImpact();
  }

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final players = mapList(game.view['players'], (p) => p);
    final turn = game.view['turn'] as int;
    final mine = game.live && players[turn]['user'] == widget.myId;
    final last = game.last?['kind'] == 'drop' ? game.last : null;
    final w = math.min(
      MediaQuery.sizeOf(context).width - 24,
      math.max(190.0, (widget.room - 70) / .98),
    );
    int column(double x) => ((x / w * 7.4 - .2).floor()).clamp(0, 6);
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final (i, p) in players.indexed) ...[
              if (i == 1)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: game.live
                      ? TurnClock(game, total: 20, size: 38)
                      : const SizedBox.shrink(),
                ),
              Flexible(
                child: SeatChip(
                  name: game.name(p['user'] as String),
                  user: game.people[p['user']],
                  color: Color(0xFF000000 | dropColors[i]),
                  active: game.live && i == turn,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        GestureDetector(
          onTapDown: (d) => setState(() => _over = column(d.localPosition.dx)),
          onHorizontalDragUpdate: (d) =>
              setState(() => _over = column(d.localPosition.dx)),
          onTapUp: (d) {
            if (mine) {
              widget.play({'type': 'drop', 'col': column(d.localPosition.dx)});
            }
          },
          onHorizontalDragEnd: (_) {
            if (mine && _over != null) {
              widget.play({'type': 'drop', 'col': _over});
            }
          },
          child: MoveBoard(
            move: game.move,
            size: Size(w, w * .98),
            paint: (c, box, t, dt) => paintConnect(
              c,
              box.width,
              box.height,
              [
                for (final col in game.view['board'] as List)
                  (col as List).cast<int>(),
              ],
              t,
              dt,
              last: last == null
                  ? null
                  : (last['col'] as int, last['row'] as int),
              line: [
                for (final p in game.view['line'] as List? ?? const [])
                  ((p as List)[0] as int, p[1] as int),
              ],
              hover: mine ? _over ?? 3 : null,
              turn: turn,
            ),
          ),
        ),
      ],
    );
  }
}

// ---------- Dominoes ----------
class DominoView extends StatefulWidget {
  const DominoView(this.game, this.myId, this.play, this.room, {super.key});
  final Game game;
  final String myId;
  final Play play;
  final double room;
  @override
  State<DominoView> createState() => _DominoViewState();
}

class _DominoViewState extends State<DominoView> {
  @override
  void didUpdateWidget(DominoView old) {
    super.didUpdateWidget(old);
    if (old.game.move != widget.game.move) HapticFeedback.lightImpact();
  }

  Future<void> _put(List<int> tile, List<String> sides) async {
    var side = sides.first;
    final view = widget.game.view;
    if (sides.length > 1 && view['left'] != view['right']) {
      final pick = await choose<String>(context, [
        (
          value: 'left',
          label: '${context.s('leftEnd')}  (${view['left']})',
          icon: Icons.keyboard_double_arrow_left,
        ),
        (
          value: 'right',
          label: '${context.s('rightEnd')}  (${view['right']})',
          icon: Icons.keyboard_double_arrow_right,
        ),
      ], title: context.s('whichEnd'));
      if (pick == null) return;
      side = pick;
    }
    await widget.play({'type': 'put', 'tile': tile, 'side': side});
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final game = widget.game;
    final view = game.view;
    final players = mapList(view['players'], (p) => p);
    final turn = view['turn'] as int;
    final mine = game.phase == 'play' && players[turn]['user'] == widget.myId;
    final line = [
      for (final t in view['line'] as List)
        ((t as List)[0] as int, t[1] as int),
    ];
    final last = game.last;
    final put = last?['kind'] == 'put' ? last : null;
    final seat = put?['seat'] as int? ?? 0;
    final fromMe = put != null && players[seat]['user'] == widget.myId;
    final hand = mapList(game.mine?['hand'], (h) => h);
    final over = last?['kind'] == 'round' ? last : null;
    return Column(
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final (i, p) in players.indexed)
              SeatChip(
                name: game.name(p['user'] as String),
                user: game.people[p['user']],
                color: seatColor(i),
                active: game.phase == 'play' && i == turn,
                out: p['out'] as bool,
                note: p['passed'] == true
                    ? s('passed')
                    : '${context.number(p['count'] as int)}🁫'
                          '${(view['target'] as int) > 0 ? ' ${context.number(p['score'] as int)}' : ''}',
              ),
            if (game.phase == 'play') TurnClock(game, total: 25, size: 36),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 10),
          height: math.max(120, math.min(230, widget.room - 160)),
          decoration: BoxDecoration(
            gradient: const RadialGradient(
              colors: [Color(0xFF1F6B4E), Color(0xFF0E3A2B)],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFF8A6A32), width: 3),
          ),
          child: Stack(
            children: [
              Positioned.fill(
                child: MoveBoard(
                  move: game.move,
                  paint: (c, box, t, dt) => paintDominoes(
                    c,
                    box.width,
                    box.height,
                    line,
                    t,
                    dt,
                    fresh: put == null
                        ? null
                        : put['side'] == 'left'
                        ? 0
                        : line.length - 1,
                    from: fromMe
                        ? (.5, 1.2)
                        : ((seat + .5) / players.length, -.2),
                  ),
                ),
              ),
              PositionedDirectional(
                bottom: 6,
                end: 10,
                child: Text(
                  s('stock', {'n': context.number(view['stock'] as int)}),
                  style: context.text.labelSmall?.copyWith(
                    color: Precious.light,
                  ),
                ),
              ),
              if (over != null)
                Center(
                  child: Appear(
                    child: Precious(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 10,
                      ),
                      child: Text(
                        s('roundWon', {
                          'name': game.name(
                            players[over['seat'] as int]['user'] as String,
                          ),
                          'n': context.number(over['gained'] as int),
                        }),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (hand.isNotEmpty)
          SizedBox(
            height: 74,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              children: [
                for (final (i, h) in hand.indexed)
                  _HandTile(
                    key: ValueKey('${h['tile']}'),
                    index: i,
                    tile: (h['tile'] as List).cast<int>(),
                    fits: mine && (h['sides'] as List).isNotEmpty,
                    dim: mine && (h['sides'] as List).isEmpty,
                    onTap: () => _put(
                      (h['tile'] as List).cast<int>(),
                      (h['sides'] as List).cast<String>(),
                    ),
                  ),
              ],
            ),
          ),
        if (mine)
          game.mine?['canDraw'] == true
              ? Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: BusyButton(
                    compact: true,
                    label: s((view['stock'] as int) > 0 ? 'drawTile' : 'pass'),
                    onPressed: () => widget.play({'type': 'draw'}),
                  ),
                )
              : Text(s('yourTurn'), style: context.text.labelLarge),
      ],
    );
  }
}

class _HandTile extends StatelessWidget {
  const _HandTile({
    super.key,
    required this.index,
    required this.tile,
    required this.fits,
    required this.dim,
    required this.onTap,
  });
  final int index;
  final List<int> tile;
  final bool fits, dim;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Appear(
    index: index,
    child: Semantics(
      button: fits,
      label: '${tile[0]} ${tile[1]}',
      child: GestureDetector(
        onTap: fits ? onTap : null,
        child: Opacity(
          opacity: dim ? .45 : 1,
          child: FxPaint(
            (c, box, t) {
              if (fits) {
                c.glow(
                  box.width / 2,
                  box.height / 2,
                  box.width * .9,
                  box.height * .55,
                  0xF8DE9A,
                  .5 + .25 * math.sin(t * 4 + index),
                );
              }
              paintTile(
                c,
                box.width / 2,
                box.height / 2 - (fits ? 3 + math.sin(t * 4 + index) : 0),
                26,
                math.pi / 2,
                tile[0],
                tile[1],
              );
            },
            moving: fits,
            size: const Size(36, 62),
          ),
        ),
      ),
    ),
  );
}

// ---------- The quiz ----------
/// The best players now, with their points.
class ScoreRow extends StatelessWidget {
  const ScoreRow(this.game, this.scores, {super.key, required this.myId});
  final Game game;
  final Map<String, int> scores;
  final String myId;
  @override
  Widget build(BuildContext context) {
    final order = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final mine = order.indexWhere((e) => e.key == myId);
    final shown = [
      ...order.take(5).indexed,
      if (mine >= 5) (mine, order[mine]),
    ];
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        children: [
          for (final (i, e) in shown)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: Center(
                child: SeatChip(
                  key: ValueKey(e.key),
                  name: '${context.number(i + 1)}. ${game.name(e.key)}',
                  user: game.people[e.key],
                  color: i == 0 && e.value > 0
                      ? const Color(0xFFE9B949)
                      : e.key == myId
                      ? context.colors.accent
                      : context.colors.line,
                  active: e.key == myId,
                  note: context.number(e.value),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class QuizView extends StatefulWidget {
  const QuizView(this.game, this.myId, this.play, {super.key});
  final Game game;
  final String myId;
  final Play play;
  @override
  State<QuizView> createState() => _QuizViewState();
}

class _QuizViewState extends State<QuizView> {
  (int, int)?
  _picked; // round and choice: shown at once, before the answer of the server

  @override
  void didUpdateWidget(QuizView old) {
    super.didUpdateWidget(old);
    final g = widget.game;
    if (old.game.phase == 'ask' && g.phase == 'reveal') {
      final right = g.scores('gained').containsKey(widget.myId);
      right ? HapticFeedback.mediumImpact() : HapticFeedback.selectionClick();
    }
  }

  Future<void> _answer(int i) async {
    final round = widget.game.view['round'] as int;
    setState(() => _picked = (round, i));
    HapticFeedback.selectionClick();
    await widget.play({'type': 'answer', 'round': round, 'choice': i});
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final game = widget.game;
    final view = game.view;
    final q = asJson(view['question']);
    final round = view['round'] as int;
    final seconds = (view['seconds'] as int).toDouble();
    final options = (q[s.arabic ? 'optionsAr' : 'optionsEn'] as List)
        .cast<String>();
    final reveal = game.phase != 'ask';
    final picked =
        game.mine?['choice'] as int? ??
        (_picked?.$1 == round ? _picked!.$2 : null);
    final counts = (view['picked'] as List?)?.cast<int>();
    final total = math.max(1, counts?.fold<int>(0, (a, b) => a + b) ?? 1);
    final gained = game.scores('gained')[widget.myId];
    final streak = game.scores('streaks')[widget.myId] ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Precious(
            key: ValueKey(round),
            padding: const EdgeInsets.all(12),
            child: Stack(
              children: [
                Appear(
                  child: Row(
                    children: [
                      TurnClock(game, total: reveal ? 4.5 : seconds, size: 54),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s('roundOf', {
                                'n': context.number(round + 1),
                                'all': context.number(view['rounds'] as int),
                              }),
                              style: context.text.labelSmall?.copyWith(
                                color: Precious.light,
                              ),
                            ),
                            Text(
                              q[s.arabic ? 'ar' : 'en'] as String,
                              style: context.text.titleLarge?.copyWith(
                                color: Precious.light,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (streak > 1)
                        FxPaint(
                          (c, box, t) => paintStreak(
                            c,
                            box.width / 2,
                            box.height / 2,
                            12,
                            streak * 4,
                            t,
                          ),
                          size: const Size.square(34),
                        ),
                    ],
                  ),
                ),
                if (reveal && gained != null)
                  const Positioned.fill(child: FxOnce('confetti', seconds: 3)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        for (final (i, o) in options.indexed)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: Appear(
              key: ValueKey('$round-$i'),
              index: i + 1,
              child: _Answer(
                text: o,
                color: seatColor(i),
                picked: picked == i,
                right: reveal ? i == q['answer'] : null,
                share: reveal && counts != null ? counts[i] / total : 0,
                count: reveal && counts != null ? counts[i] : null,
                onTap: reveal || picked != null ? null : () => _answer(i),
              ),
            ),
          ),
        if (reveal)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              gained != null
                  ? s('rightPoints', {'n': context.number(gained)})
                  : picked == null
                  ? s('noAnswer')
                  : s('wrongAnswer'),
              textAlign: TextAlign.center,
              style: context.text.titleMedium?.copyWith(
                color: gained != null
                    ? context.colors.good
                    : context.colors.dim,
              ),
            ),
          )
        else
          Text(
            s('answeredN', {
              'n': context.number((view['answered'] as List).length),
            }),
            textAlign: TextAlign.center,
            style: context.text.bodySmall,
          ),
        ScoreRow(game, game.scores(), myId: widget.myId),
      ],
    );
  }
}

class _Answer extends StatelessWidget {
  const _Answer({
    required this.text,
    required this.color,
    required this.picked,
    required this.right,
    required this.share,
    required this.count,
    required this.onTap,
  });
  final String text;
  final Color color;
  final bool picked;
  final bool? right;
  final double share;
  final int? count;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final edge = right == true
        ? context.colors.good
        : right == false && picked
        ? Theme.of(context).colorScheme.error
        : picked
        ? color
        : context.colors.line;
    return AnimatedScale(
      scale: right == true && !context.still ? 1.025 : 1,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutBack,
      child: Material(
        color: context.colors.raised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: edge,
            width: picked || right == true ? 2.2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            children: [
              // How many chose it grows behind the words.
              Positioned.fill(
                child: AnimatedFractionallySizedBox(
                  duration: const Duration(milliseconds: 700),
                  curve: Curves.easeOutCubic,
                  alignment: AlignmentDirectional.centerStart,
                  widthFactor: share,
                  child: ColoredBox(
                    color: (right == true ? context.colors.good : color)
                        .withValues(alpha: .28),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 11,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: color,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text(text, style: context.text.labelLarge)),
                    if (right == true)
                      Icon(Icons.check_circle, color: context.colors.good)
                    else if (right == false && picked)
                      Icon(
                        Icons.cancel,
                        color: Theme.of(context).colorScheme.error,
                      ),
                    if (count != null) ...[
                      const SizedBox(width: 6),
                      Text(context.number(count!)),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------- The race ----------
class RaceView extends StatefulWidget {
  const RaceView(this.game, this.myId, this.play, this.room, {super.key});
  final Game game;
  final String myId;
  final Play play;
  final double room;
  @override
  State<RaceView> createState() => _RaceViewState();
}

class _RaceViewState extends State<RaceView> {
  /// For each car: where it was, where it is, when it moved, and whether it slipped.
  final _cars = <String, ({int before, int at, DateTime when, bool slip})>{};
  int? _busy;

  @override
  void initState() {
    super.initState();
    _read(first: true);
  }

  @override
  void didUpdateWidget(RaceView old) {
    super.didUpdateWidget(old);
    _read();
    if (old.game.mine?['n'] != widget.game.mine?['n']) _busy = null;
  }

  void _read({bool first = false}) {
    final now = DateTime.now();
    final last = widget.game.last;
    asJson(widget.game.view['runners']).forEach((id, r) {
      final at = asJson(r)['at'] as int, old = _cars[id];
      final slip =
          last?['kind'] == 'slip' &&
          last?['user'] == id &&
          (old == null || !old.slip || now.difference(old.when).inSeconds > 1);
      if (old == null) {
        _cars[id] = (
          before: at,
          at: at,
          when: now.subtract(const Duration(days: 1)),
          slip: false,
        );
      } else if (old.at != at) {
        _cars[id] = (before: old.at, at: at, when: now, slip: false);
      } else if (slip && !first) {
        _cars[id] = (before: at, at: at, when: now, slip: true);
      }
    });
  }

  Future<void> _answer(int i) async {
    setState(() => _busy = i);
    final at = widget.game.last;
    await widget.play({
      'type': 'answer',
      'n': widget.game.mine!['n'],
      'choice': i,
    });
    if (!mounted) return;
    setState(() => _busy = null);
    final now = widget.game.last;
    if (now?['user'] == widget.myId && now?['n'] != at?['n']) {
      now?['kind'] == 'slip'
          ? HapticFeedback.heavyImpact()
          : HapticFeedback.lightImpact();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final game = widget.game;
    final runners = asJson(game.view['runners']);
    final order = runners.keys.toList();
    // My car is always on the road, with the best of the others.
    final shown = [...order]
      ..sort((a, b) {
        if (a == widget.myId || b == widget.myId) {
          return a == widget.myId ? -1 : 1;
        }
        return (_cars[b]?.at ?? 0).compareTo(_cars[a]?.at ?? 0);
      });
    final lanes = shown.take(7).toList();
    final mine = game.mine;
    final done = runners[widget.myId] == null
        ? null
        : asJson(runners[widget.myId])['done'];
    final wait = mine == null
        ? 0
        : (mine['until'] as int) -
              DateTime.now().millisecondsSinceEpoch -
              game.skew;
    if (wait > 0) {
      Future.delayed(Duration(milliseconds: wait + 30), () {
        if (mounted) setState(() {});
      });
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: FxPaint(
            (c, box, t) {
              final now = DateTime.now();
              paintRace(
                c,
                box.width,
                box.height,
                [
                  for (final id in lanes)
                    Runner(
                      game.name(id),
                      _cars[id]!.before,
                      _cars[id]!.at,
                      color: order.indexOf(id),
                      mine: id == widget.myId,
                      slip: _cars[id]!.slip,
                      since:
                          now.difference(_cars[id]!.when).inMilliseconds / 1000,
                      place: asJson(runners[id])['done'] == null
                          ? 0
                          : asJson(asJson(runners[id])['done'])['place'] as int,
                    ),
                ],
                game.view['goal'] as int,
                t,
              );
            },
            size: Size(
              double.infinity,
              math.max(90, math.min(lanes.length * 40.0, widget.room - 150)),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (game.live)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TurnClock(
                game,
                total: ((asJson(game.json['options'])['seconds'] as int?) ?? 90)
                    .toDouble(),
                size: 44,
              ),
              const SizedBox(width: 14),
              if (done != null)
                Text(
                  s('finishedRace', {
                    'n': context.number(asJson(done)['place'] as int),
                  }),
                  style: context.text.titleLarge,
                )
              else if (mine != null)
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(
                    '${mine['text']} = ?',
                    key: ValueKey(mine['n']),
                    style: context.text.headlineMedium,
                  ),
                )
              else
                Text(s('watching')),
            ],
          ),
        if (game.live && mine != null && done == null)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
            child: AnimatedOpacity(
              opacity: wait > 0 ? .35 : 1,
              duration: const Duration(milliseconds: 150),
              child: Row(
                textDirection: TextDirection.ltr,
                children: [
                  for (final (i, v)
                      in (mine['choices'] as List).cast<int>().indexed)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(40, 46),
                          ),
                          onPressed: wait > 0 || _busy != null
                              ? null
                              : () => _answer(i),
                          child: Text('$v'),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

// ---------- The secret word ----------
class WordView extends StatefulWidget {
  const WordView(this.game, this.myId, this.play, {super.key});
  final Game game;
  final String myId;
  final Play play;
  @override
  State<WordView> createState() => _WordViewState();
}

class _WordViewState extends State<WordView> {
  final _text = TextEditingController();
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send(String type) async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    _text.clear();
    await widget.play({'type': type, 'text': text});
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final game = widget.game;
    final view = game.view;
    final teller = view['teller'] as String;
    final iTell = teller == widget.myId;
    final open = game.phase == 'hint';
    final known = view['word'] ?? game.mine?['word'];
    final word = known == null
        ? null
        : asJson(known)[s.arabic ? 'ar' : 'en'] as String;
    final letters = view['letters'] as int;
    final hints = (view['hints'] as List).cast<String>();
    final guesses = mapList(view['guesses'], (g) => g).reversed.take(4);
    final mayGuess = open && !iTell && game.scores().containsKey(widget.myId);
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TurnClock(
              game,
              total: open ? (view['seconds'] as int).toDouble() : 5,
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                open
                    ? iTell
                          ? s('youTell')
                          : s('tells', {'name': game.name(teller)})
                    : view['solvedBy'] == null
                    ? s('nobodyKnew')
                    : s('knewIt', {
                        'name': game.name(view['solvedBy'] as String),
                      }),
                style: context.text.titleMedium,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Stack(
          alignment: Alignment.center,
          children: [
            _Letters(
              word: word,
              count: letters,
              key: ValueKey('${view['round']}'),
            ),
            if (!open && view['solvedBy'] != null)
              Positioned.fill(
                child: FxOnce(
                  'fireworks',
                  key: ValueKey('w${view['round']}'),
                  seconds: 4,
                ),
              ),
          ],
        ),
        Text(
          '${s('category')}: ${s('word.${view['category']}')}',
          style: context.text.bodySmall,
        ),
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (i, h) in hints.indexed)
              Appear(
                key: ValueKey('h$i'),
                from: -20,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: context.colors.mine,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: context.colors.warm),
                  ),
                  child: Text('💡 $h'),
                ),
              ),
            for (final g in guesses)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  g['text'] == null
                      ? '✅ ${game.name(g['user'] as String)}'
                      : '${game.name(g['user'] as String)}: ${g['text']}',
                  style: context.text.bodySmall,
                ),
              ),
          ],
        ),
        if (open && (iTell || mayGuess))
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _text,
                    maxLength: 80,
                    textInputAction: TextInputAction.send,
                    decoration: InputDecoration(
                      counterText: '',
                      hintText: s(iTell ? 'writeHint' : 'writeGuess'),
                    ),
                    onSubmitted: (_) => _send(iTell ? 'hint' : 'guess'),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filled(
                  tooltip: s('send'),
                  icon: const Icon(Icons.send),
                  onPressed: () => _send(iTell ? 'hint' : 'guess'),
                ),
              ],
            ),
          ),
        ScoreRow(game, game.scores(), myId: widget.myId),
      ],
    );
  }
}

/// One card for each letter. They turn over, one after the other, when the word is shown.
class _Letters extends StatelessWidget {
  const _Letters({super.key, required this.word, required this.count});
  final String? word;
  final int count;
  @override
  Widget build(BuildContext context) {
    final letters = word == null
        ? List.filled(count, '')
        : word!.characters.toList();
    final size = math.min(
      40.0,
      (MediaQuery.sizeOf(context).width - 40) / math.max(1, letters.length) - 4,
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (final (i, l) in letters.indexed)
          TweenAnimationBuilder<double>(
            key: ValueKey('$i-${word != null}'),
            tween: Tween(begin: 0, end: word == null ? 0 : 1),
            duration: Duration(milliseconds: context.still ? 0 : 380 + i * 110),
            curve: Interval(
              i * 110 / (380 + i * 110),
              1,
              curve: Curves.easeInOut,
            ),
            builder: (context, v, _) => Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..setEntry(3, 2, .002)
                ..rotateY(v < .5 ? v * math.pi : (v - 1) * math.pi),
              child: Container(
                width: size,
                height: size * 1.25,
                margin: const EdgeInsets.all(2),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: v < .5 ? SamarColors.navy : SamarColors.gold,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  v < .5 ? '☾' : l,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    fontSize: size * .52,
                    fontWeight: FontWeight.w700,
                    color: v < .5 ? Precious.light : Precious.ink,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// ---------- The talent stage ----------
class TalentView extends StatefulWidget {
  const TalentView(this.game, this.myId, this.play, this.room, {super.key});
  final Game game;
  final String myId;
  final Play play;
  final double room;
  @override
  State<TalentView> createState() => _TalentViewState();
}

class _TalentViewState extends State<TalentView> {
  DateTime _cheer = DateTime(0);
  int _stage = 0;

  @override
  void didUpdateWidget(TalentView old) {
    super.didUpdateWidget(old);
    if (old.game.move == widget.game.move) return;
    final kind = widget.game.last?['kind'];
    if (kind == 'cheer') _cheer = DateTime.now();
    if (kind == 'stage') _stage++;
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final game = widget.game;
    final view = game.view;
    final at = view['at'] as int;
    final players = mapList(view['players'], (p) => p);
    final now = players[at]['user'] as String;
    final user = game.people[now];
    final mine = now == widget.myId;
    final phase = game.phase;
    final stars = game.mine?['stars'] as int?;
    final score = players[at]['score'] as num?;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: SizedBox(
              height: math.max(150, math.min(230, widget.room - 130)),
              child: MoveBoard(
                move: _stage,
                paint: (c, box, t, dt) => paintTheatre(
                  c,
                  box.width,
                  box.height,
                  t,
                  dt,
                  opening: dt < 2,
                  cheer:
                      DateTime.now().difference(_cheer).inMilliseconds / 1000,
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(height: 22),
                      if (user != null)
                        Appear(
                          key: ValueKey(at),
                          from: 40,
                          child: Avatar.of(user, size: 72),
                        ),
                      const SizedBox(height: 6),
                      Text(
                        game.name(now),
                        style: context.text.titleMedium?.copyWith(
                          color: Precious.light,
                        ),
                      ),
                      if (phase == 'score' && score != null)
                        Appear(
                          child: Text(
                            '⭐ ${context.number(score.toInt())}'
                            '${score % 1 == 0 ? '' : '٫${context.number((score * 10).round() % 10)}'}',
                            style: context.text.displayLarge?.copyWith(
                              color: const Color(0xFFF8DE9A),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TurnClock(
              game,
              total: switch (phase) {
                'stage' => (view['seconds'] as int).toDouble(),
                'vote' => 20,
                _ => 6,
              },
            ),
            const SizedBox(width: 12),
            if (phase == 'stage' && mine)
              BusyButton(
                label: s('finishedShow'),
                onPressed: () => widget.play({'type': 'finish'}),
              )
            else if (phase == 'stage')
              FilledButton.icon(
                icon: const Icon(Icons.favorite),
                label: Text(s('cheer')),
                onPressed: () {
                  HapticFeedback.lightImpact();
                  widget.play({'type': 'cheer'});
                },
              )
            else if (phase == 'vote')
              Text(
                mine
                    ? s('theyVote')
                    : s('votesN', {'n': context.number(view['votes'] as int)}),
                style: context.text.titleMedium,
              ),
          ],
        ),
        if (phase == 'vote' && !mine)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
            child: Row(
              children: [
                for (var i = 1; i <= 10; i++)
                  Expanded(
                    child: InkResponse(
                      onTap: () => widget.play({'type': 'vote', 'stars': i}),
                      child: Column(
                        children: [
                          AnimatedScale(
                            scale: stars != null && i <= stars ? 1.12 : .9,
                            duration: Duration(milliseconds: 120 + i * 25),
                            curve: Curves.easeOutBack,
                            child: Icon(
                              stars != null && i <= stars
                                  ? Icons.star
                                  : Icons.star_border,
                              color: context.colors.warm,
                              size: 27,
                            ),
                          ),
                          Text(
                            context.number(i),
                            style: context.text.labelSmall,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

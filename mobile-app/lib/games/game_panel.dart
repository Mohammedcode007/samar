import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../features/audio_stage.dart' show clock;
import '../features/spaces_state.dart';
import '../fx/engine.dart';
import '../fx/fx.dart';
import '../shared/widgets.dart';
import 'boards.dart';
import 'arena.dart';
import 'arena_moments.dart';
import 'game_views.dart';
import 'games_state.dart';

/// Everything that is played in a room, between the stage and the messages: the challenge with another room, and
/// the open tables. The chat stays under it.
class GamePanel extends ConsumerStatefulWidget {
  const GamePanel(this.space, {super.key});
  final Space space;
  @override
  ConsumerState<GamePanel> createState() => _GamePanelState();
}

class _GamePanelState extends ConsumerState<GamePanel> {
  String? _shown;
  bool _closed = false;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final id = widget.space.id;
    final st = ref.watch(gamesProvider(id)).valueOrNull;
    if (st == null) return const SizedBox.shrink();
    final myId = ref.watch(myIdProvider);
    final games = st.games;
    // The table I play at comes first, and opens by itself.
    final game =
        games.where((g) => g.id == _shown).firstOrNull ??
        games.where((g) => g.has(myId)).firstOrNull ??
        games.firstOrNull;
    final media = MediaQuery.of(context);
    final room = math.max(
      150.0,
      (media.size.height - media.viewInsets.bottom) * .5,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (st.battle != null)
          BattleBar(st.battle!, hit: st.hit, roomId: id)
        else
          for (final b in st.invitations) _Invitation(b, id),
        if (game != null)
          Material(
            color: context.colors.panel,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 40,
                  child: Row(
                    children: [
                      Expanded(
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          children: [
                            for (final g in games)
                              Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  end: 6,
                                ),
                                child: Center(
                                  child: ChoiceChip(
                                    label: Text(
                                      '${gameIcons[g.game] ?? '🎮'} ${s('game.${g.game}')}'
                                      '  ${context.number(g.players.length)}👤',
                                    ),
                                    selected: g.id == game.id && !_closed,
                                    onSelected: (_) => setState(() {
                                      _closed = g.id == game.id && !_closed;
                                      _shown = g.id;
                                    }),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: s('fullScreen'),
                        icon: const Icon(Icons.open_in_full, size: 18),
                        onPressed: () =>
                            context.push('/rooms/$id/game/${game.id}'),
                      ),
                      IconButton(
                        tooltip: s(_closed ? 'showGame' : 'hideGame'),
                        icon: Icon(
                          _closed ? Icons.expand_more : Icons.expand_less,
                        ),
                        onPressed: () => setState(() => _closed = !_closed),
                      ),
                    ],
                  ),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: _closed
                      ? const SizedBox(width: double.infinity)
                      : ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: room),
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: GameTable(
                              game,
                              widget.space,
                              room: room - 8,
                              key: ValueKey(game.id),
                            ),
                          ),
                        ),
                ),
                const Divider(),
              ],
            ),
          ),
      ],
    );
  }
}

/// One table: waiting for players, playing, or the winners.
class GameTable extends ConsumerWidget {
  const GameTable(this.game, this.space, {super.key, required this.room});
  final Game game;
  final Space space;
  final double room;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final myId = ref.watch(myIdProvider);
    final ctrl = ref.read(gamesProvider(space.id).notifier);
    final playing = game.has(myId);
    final host = game.hostId == myId && !game.battle;
    final mayStop = game.battle ? space.rank >= 4 : host || space.rank >= 2;
    final definition = ref
        .watch(gameListProvider)
        .valueOrNull
        ?.where((g) => g['key'] == game.game)
        .firstOrNull;
    final min = definition?['min'] as int? ?? 2;
    final max = definition?['max'] as int? ?? 4;
    final open = definition?['open'] == true;
    Future<void> run(Future<void> Function() f) => attempt(context, f);

    Widget body;
    if (game.lobby) {
      body = Column(
        children: [
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              for (final (i, p) in game.players.indexed)
                Appear(
                  key: ValueKey(p['userId']),
                  child: SeatChip(
                    name: game.name(p['userId'] as String),
                    user: game.people[p['userId']],
                    color: game.battle
                        ? Color(
                            0xFF000000 | (p['team'] == 0 ? 0x3F7FE8 : 0xE5484D),
                          )
                        : seatColor(i),
                    active: p['userId'] == game.hostId && !game.battle,
                  ),
                ),
              for (var i = game.players.length; i < math.min(max, 4); i++)
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: context.colors.line, width: 1.5),
                  ),
                  child: Icon(Icons.add, size: 16, color: context.colors.dim),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            game.battle
                ? s('teamsGather')
                : game.players.length < min
                ? s('needPlayers', {'n': context.number(min)})
                : host
                ? s('readyToStart')
                : s('waitHost', {'name': game.name(game.hostId)}),
            textAlign: TextAlign.center,
            style: context.text.bodySmall,
          ),
          if (game.battle) TurnClock(game, total: 30, size: 52),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            alignment: WrapAlignment.center,
            children: [
              if (!playing && space.joined && game.players.length < max)
                BusyButton(
                  label: s('joinGame'),
                  onPressed: () => run(() => ctrl.join(game.id)),
                ),
              if (host && game.players.length >= min)
                BusyButton(
                  label: s('startGame'),
                  onPressed: () => run(() => ctrl.start(game.id)),
                ),
            ],
          ),
        ],
      );
    } else if (game.ended) {
      body = GameResult(game, myId: myId);
      if (game.game == 'arena') {
        final first = game.result.firstOrNull;
        final winner = first?['userId'] as String?;
        body = ArenaFinale(
          gameId: game.id,
          myId: myId,
          winnerId: winner,
          winnerName: winner == null ? null : game.name(winner),
          playing: game.result.any((r) => r['userId'] == myId),
          child: body,
        );
      }
    } else {
      body = GameView(
        game: game,
        myId: myId,
        room: room - 34,
        play: (a) => run(() => ctrl.act(game.id, a)),
      );
    }
    return Column(
      children: [
        if (game.teams.length == 2 && !game.ended) TeamScore(game),
        body,
        if (!game.ended)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (game.live && !playing && open && space.joined)
                TextButton.icon(
                  icon: const Icon(Icons.login, size: 18),
                  label: Text(s('joinGame')),
                  onPressed: () => run(() => ctrl.join(game.id)),
                ),
              if (playing)
                TextButton.icon(
                  icon: const Icon(Icons.exit_to_app, size: 18),
                  label: Text(s('leaveGame')),
                  onPressed: () async {
                    if (game.lobby ||
                        await confirm(
                          context,
                          s('leaveGame'),
                          s('leaveGameBody'),
                        )) {
                      if (context.mounted) {
                        await run(() => ctrl.leave(game.id));
                      }
                    }
                  },
                ),
              if (mayStop)
                TextButton.icon(
                  icon: const Icon(Icons.stop_circle_outlined, size: 18),
                  label: Text(s('stopGame')),
                  onPressed: () async {
                    if (await confirm(
                          context,
                          s('stopGame'),
                          s('stopGameBody'),
                        ) &&
                        context.mounted) {
                      await run(() => ctrl.stop(game.id));
                    }
                  },
                ),
            ],
          ),
      ],
    );
  }
}

/// The points of the two rooms in a game between them.
class TeamScore extends StatelessWidget {
  const TeamScore(this.game, {super.key});
  final Game game;
  @override
  Widget build(BuildContext context) {
    final [a, b] = game.teams;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: MoveBoard(
        move: a * 100003 + b,
        size: const Size(double.infinity, 26),
        paint: (c, box, t, dt) => paintDuel(
          c,
          box.width,
          box.height,
          a + b == 0 ? .5 : a / (a + b),
          t,
          dt,
          0,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          child: Row(
            textDirection: TextDirection.ltr,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final n in [a, b])
                Text(
                  context.number(n),
                  style: context.text.labelLarge?.copyWith(color: Colors.white),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The three best on steps that rise, with confetti.
class GameResult extends StatelessWidget {
  const GameResult(this.game, {super.key, required this.myId});
  final Game game;
  final String myId;
  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final rows = game.result;
    final top = rows.take(3).toList();
    final mine = rows.where((r) => r['userId'] == myId).firstOrNull;
    final draw =
        rows.length > 1 && rows.where((r) => r['place'] == 1).length > 1;
    const heights = [84.0, 62.0, 46.0];
    const metals = [Color(0xFFE9B949), Color(0xFFC6CFDD), Color(0xFFC98B5A)];
    // The winner stands in the middle.
    final order = [
      if (top.length > 1) 1,
      if (top.isNotEmpty) 0,
      if (top.length > 2) 2,
    ];
    return SizedBox(
      height: 218,
      child: Stack(
        children: [
          const Positioned.fill(child: FxOnce('confetti', seconds: 6)),
          Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text(
                draw
                    ? s('draw')
                    : mine?['place'] == 1
                    ? s('youWon')
                    : s('gameOver'),
                style: context.text.titleLarge,
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final i in order)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (game.people[top[i]['userId']] != null)
                            Avatar.of(
                              game.people[top[i]['userId']]!,
                              size: i == 0 ? 50 : 38,
                            ),
                          SizedBox(
                            width: 84,
                            child: Text(
                              game.name(top[i]['userId'] as String),
                              maxLines: 1,
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.labelMedium,
                            ),
                          ),
                          TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0, end: heights[i]),
                            duration: Duration(
                              milliseconds: context.still ? 0 : 900 - i * 200,
                            ),
                            curve: Curves.easeOutBack,
                            builder: (_, h, __) => Container(
                              width: 78,
                              height: math.max(0, h),
                              alignment: Alignment.topCenter,
                              padding: const EdgeInsets.only(top: 6),
                              decoration: BoxDecoration(
                                color: metals[i],
                                borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(10),
                                ),
                              ),
                              child: Text(
                                context.number(top[i]['place'] as int),
                                textScaler: TextScaler.noScaling,
                                style: const TextStyle(
                                  fontSize: 22,
                                  height: 1.1,
                                  fontWeight: FontWeight.w800,
                                  color: Precious.ink,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A running challenge with another room.
class BattleBar extends StatelessWidget {
  const BattleBar(this.battle, {super.key, this.hit, required this.roomId});
  final Json battle;
  final ({int side, DateTime at})? hit;
  final String roomId;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final scores = (battle['scores'] as List).cast<int>();
    final [a, b] = scores;
    final sides = [
      for (final k in ['from', 'to'])
        battle[k] == null ? const <String, dynamic>{} : asJson(battle[k]),
    ];
    final ends = battle['endsAt'] as int?;
    final skew = (battle['now'] as int) - DateTime.now().millisecondsSinceEpoch;
    Widget side(int i) => Expanded(
      child: Text(
        '${sides[i]['name'] ?? ''}',
        maxLines: 1,
        textAlign: i == 0 ? TextAlign.left : TextAlign.right,
        overflow: TextOverflow.ellipsis,
        style: context.text.labelLarge?.copyWith(
          color: Precious.light,
          fontWeight: sides[i]['id'] == roomId ? FontWeight.w800 : null,
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
      child: Precious(
        radius: 16,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        child: Column(
          children: [
            Row(
              textDirection: TextDirection.ltr,
              children: [
                side(0),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: ends == null
                      ? Text('${gameIcons[battle['kind']]}')
                      : StreamBuilder<int>(
                          stream: Stream.periodic(
                            const Duration(seconds: 1),
                            (i) => i,
                          ),
                          builder: (context, _) {
                            final ms =
                                ends -
                                skew -
                                DateTime.now().millisecondsSinceEpoch;
                            return Text(
                              '⚔️ ${clock(Duration(milliseconds: math.max(0, ms)))}',
                              style: context.text.labelLarge?.copyWith(
                                color: Precious.light,
                              ),
                            );
                          },
                        ),
                ),
                side(1),
              ],
            ),
            if (battle['kind'] == 'pk') ...[
              const SizedBox(height: 6),
              MoveBoard(
                move: a + b,
                size: const Size(double.infinity, 28),
                paint: (c, box, t, dt) => paintDuel(
                  c,
                  box.width,
                  box.height,
                  a + b == 0 ? .5 : (a + 1) / (a + b + 2),
                  t,
                  dt,
                  hit?.side ?? 0,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 5,
                  ),
                  child: Row(
                    textDirection: TextDirection.ltr,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (final n in scores)
                        Text(
                          context.number(n),
                          style: context.text.labelLarge?.copyWith(
                            color: Colors.white,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(s('pkHow'), style: context.text.labelSmall),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Invitation extends ConsumerWidget {
  const _Invitation(this.battle, this.roomId);
  final Json battle;
  final String roomId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final from = battle['from'] == null ? null : asJson(battle['from']);
    final to = battle['to'] == null ? null : asJson(battle['to']);
    final mine = from?['id'] == roomId;
    final ctrl = ref.read(gamesProvider(roomId).notifier);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      child: Precious(
        radius: 16,
        padding: const EdgeInsets.all(10),
        child: Column(
          children: [
            Text(
              mine
                  ? s('waitRival', {'name': '${to?['name']}'})
                  : s('rivalAsks', {
                      'name': '${from?['name']}',
                      'kind': s('game.${battle['kind']}'),
                    }),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                if (!mine)
                  BusyButton(
                    compact: true,
                    label: s('acceptChallenge'),
                    onPressed: () => ctrl.answer(battle['id'] as String, true),
                  ),
                BusyButton(
                  compact: true,
                  primary: false,
                  label: s(mine ? 'cancel' : 'decline'),
                  onPressed: () => ctrl.answer(battle['id'] as String, false),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A table on a whole screen.
class GameScreen extends ConsumerWidget {
  const GameScreen(this.roomId, this.gameId, {super.key});
  final String roomId, gameId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final space = ref
        .watch(spaceProvider((kind: 'room', id: roomId)))
        .valueOrNull
        ?.space;
    final games = ref.watch(gamesProvider(roomId)).valueOrNull?.games;
    final game = games?.where((g) => g.id == gameId).firstOrNull;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          game == null ? context.s('games') : context.s('game.${game.game}'),
        ),
      ),
      body: Ambient(
        child: games == null || space == null
            ? loader
            : game == null
            ? EmptyState(context.s('gameOver'))
            : LayoutBuilder(
                builder: (context, box) => SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: GameTable(game, space, room: box.maxHeight - 70),
                ),
              ),
      ),
    );
  }
}

// ---------- Choosing a game ----------
Future<void> showGames(BuildContext context, WidgetRef ref, Space space) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _GameSheet(space),
    );

class _GameSheet extends ConsumerWidget {
  const _GameSheet(this.space);
  final Space space;

  Future<void> _start(BuildContext context, WidgetRef ref, Json g) async {
    final options = await _askOptions(context, g);
    if (options == null || !context.mounted) return;
    final ok = await attempt(
      context,
      () => ref
          .read(gamesProvider(space.id).notifier)
          .open(g['key'] as String, options),
    );
    if (ok && context.mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final st = ref.watch(gamesProvider(space.id)).valueOrNull;
    final list = ref.watch(gameListProvider).valueOrNull ?? const <Json>[];
    final off = (st?.rules['off'] as List? ?? const []).cast<String>();
    final ctrl = ref.read(gamesProvider(space.id).notifier);
    if (st == null) return loader;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .8,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                children: [
                  Expanded(
                    child: Text(s('games'), style: context.text.titleLarge),
                  ),
                  // The cards of the arena: chest, deck, buying and levels.
                  TextButton.icon(
                    icon: const Text('🃏'),
                    label: Text(s('arena.myCards')),
                    onPressed: () => context.push('/arena'),
                  ),
                ],
              ),
            ),
            if (!st.open)
              EmptyState(s('gamesClosed'))
            else if (!st.mayStart)
              EmptyState(s('gamesStaffOnly'))
            else
              GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 2,
                childAspectRatio: 1.75,
                padding: const EdgeInsets.all(14),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                children: [
                  for (final (i, g)
                      in list.where((g) => !off.contains(g['key'])).indexed)
                    Appear(
                      index: i,
                      child: _GameCard(g, onTap: () => _start(context, ref, g)),
                    ),
                ],
              ),
            if (st.open && space.rank >= 4 && st.rules['battles'] == true)
              ListTile(
                leading: const Text('⚔️', style: TextStyle(fontSize: 24)),
                title: Text(s('challengeRoom')),
                subtitle: Text(s('challengeRoomBody')),
                trailing: st.wins > 0
                    ? Text('🏆 ${context.number(st.wins)}')
                    : const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/rooms/${space.id}/challenge');
                },
              ),
            ListTile(
              leading: const Icon(Icons.leaderboard_outlined),
              title: Text(s('bestPlayers')),
              onTap: () {
                Navigator.pop(context);
                context.push('/game-leaders?room=${space.id}');
              },
            ),
            ListTile(
              leading: const Icon(Icons.help_outline),
              title: Text(s('howToPlay')),
              onTap: () {
                Navigator.pop(context);
                context.push('/help?section=games');
              },
            ),
            if (st.mayChange) ...[
              const Divider(),
              SwitchListTile(
                title: Text(s('gamesAllowed')),
                subtitle: Text(s('creatorOnly')),
                value: st.rules['enabled'] == true,
                onChanged: (v) =>
                    attempt(context, () => ctrl.rules({'enabled': v})),
              ),
              if (st.rules['enabled'] == true) ...[
                SwitchListTile(
                  title: Text(s('gamesByStaff')),
                  value: st.rules['who'] == 'staff',
                  onChanged: (v) => attempt(
                    context,
                    () => ctrl.rules({'who': v ? 'staff' : 'everyone'}),
                  ),
                ),
                SwitchListTile(
                  title: Text(s('battlesAllowed')),
                  value: st.rules['battles'] == true,
                  onChanged: (v) =>
                      attempt(context, () => ctrl.rules({'battles': v})),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 2,
                    children: [
                      for (final g in list)
                        FilterChip(
                          label: Text(s('game.${g['key']}')),
                          selected: !off.contains(g['key']),
                          onSelected: (on) => attempt(
                            context,
                            () => ctrl.rules({
                              'off': [
                                ...off.where((k) => k != g['key']),
                                if (!on) g['key'],
                              ],
                            }),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// A small living picture of each game.
class _GameCard extends StatelessWidget {
  const _GameCard(this.game, {required this.onTap});
  final Json game;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final key = game['key'] as String;
    return Precious(
      padding: EdgeInsets.zero,
      radius: 18,
      child: InkWell(
        onTap: onTap,
        child: Stack(
          children: [
            PositionedDirectional(
              end: 8,
              top: 6,
              child: FxPaint((c, box, t) {
                final m = box.width / 2;
                switch (key) {
                  case 'arena':
                    paintArenaPreview(c, m, t);
                  case 'ludo':
                    paintDice(c, m, m + 2, 30, 1 + t.floor() % 6, t, t % 1);
                  case 'snakes':
                    // A small snake that never stops moving.
                    for (var i = 8; i >= 0; i--) {
                      final s = i / 8;
                      c.dot(
                        m - 22 + s * 44,
                        m + math.sin(s * 6 + t * 4) * 8,
                        7 - s * 4,
                        i.isEven ? 0x2FA36B : 0x7FD8A6,
                        1,
                      );
                    }
                    c.dot(m - 24, m + math.sin(t * 4) * 8, 2, 0xFFFFFF, 1);
                  case 'domino':
                    paintTile(
                      c,
                      m,
                      m,
                      19,
                      t * .6, //
                      1 + t.floor() % 6,
                      6 - t.floor() % 6,
                    );
                  case 'quiz':
                    paintClock(c, m, m, 20, 1 - t / 6 % 1, t);
                  case 'pool':
                    // The white rolls into the eight again and again.
                    final k = t / 1.6 % 1;
                    final hit = k > .5;
                    c.box(m, m, 52, 34, 6, 0, 0x138A4E, 1);
                    c.dot(
                      m - 18 + (hit ? 18 : k * 2 * 18),
                      m + 4,
                      5,
                      0xF7F3E8,
                      1,
                    );
                    c.dot(
                      m + 6 + (hit ? (k - .5) * 2 * 14 : 0),
                      m - 2,
                      5,
                      0x151515,
                      1,
                    );
                    c.dot(
                      m + 6 + (hit ? (k - .5) * 2 * 14 : 0),
                      m - 2,
                      2.2,
                      0xFFFFFF,
                      1,
                    );
                  case 'hop':
                    for (var i = 0; i < 3; i++) {
                      c.box(m, m + 14 - i * 13, 14, 12, 2, 0, 0xFFFFFF, .25);
                    }
                    final k = t / 1.2 % 1;
                    c.dot(
                      m,
                      m + 14 - k * 26 - math.sin(k * math.pi) * 8,
                      3.5,
                      0x8C8C8C,
                      1,
                    );
                  case 'connect4':
                    for (var i = 0; i < 3; i++) {
                      c.dot(
                        m - 15 + i * 15,
                        m + 14 - (math.sin(t * 2.4 - i * .7).abs() * 22),
                        7,
                        dropColors[i % 2],
                        1,
                      );
                    }
                  case 'race':
                    paintRace(
                      c,
                      box.width,
                      box.height,
                      [
                        Runner('', 0, 10, since: t / 5 % 1),
                        Runner('', 0, 10, color: 1, since: t / 4.2 % 1),
                      ],
                      10,
                      t,
                    );
                  case 'word':
                    c.shape(
                      FxShape.moon,
                      m,
                      m,
                      17,
                      math.sin(t) * .2,
                      1,
                      0xE9C765,
                      1,
                    );
                    c.shape(
                      FxShape.spark,
                      m + 13,
                      m - 12,
                      7 * math.sin(t * 3).abs(),
                      t,
                      1,
                      0xFFFFFF,
                      1,
                    );
                  default:
                    paintTheatre(c, box.width, box.height, t, 9);
                }
              }, size: const Size.square(56)),
            ),
            PositionedDirectional(
              start: 12,
              bottom: 8,
              end: 8,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    s('game.$key'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.titleMedium?.copyWith(
                      color: Precious.light,
                    ),
                  ),
                  Text(
                    game['open'] == true
                        ? s('wholeRoom')
                        : game['min'] == game['max']
                        ? s('playersN', {
                            'n': context.number(game['min'] as int),
                          })
                        : s('playersRange', {
                            'a': context.number(game['min'] as int),
                            'b': context.number(game['max'] as int),
                          }),
                    style: context.text.labelSmall?.copyWith(
                      color: Precious.light.withValues(alpha: .75),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The choices of a game, such as how many questions. null when the person went back.
Future<Map<String, int>?> _askOptions(BuildContext context, Json game) async {
  final options = asJson(game['options']);
  final pick = Map<String, int>.from(game['defaults'] as Map);
  if (options.isEmpty) return pick;
  return showDialog<Map<String, int>>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, set) => AlertDialog(
        title: Text(context.s('game.${game['key']}')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final e in options.entries) ...[
              Text(context.s('option.${e.key}')),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                children: [
                  for (final v in (e.value as List).cast<int>())
                    ChoiceChip(
                      label: Text(
                        e.key == 'target' && v == 0
                            ? context.s('oneRound')
                            : context.number(v),
                      ),
                      selected: pick[e.key] == v,
                      onSelected: (_) => set(() => pick[e.key] = v),
                    ),
                ],
              ),
              const SizedBox(height: 10),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.s('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, pick),
            child: Text(context.s('openTable')),
          ),
        ],
      ),
    ),
  );
}

// ---------- Challenging another room ----------
class ChallengeScreen extends ConsumerStatefulWidget {
  const ChallengeScreen(this.roomId, {super.key});
  final String roomId;
  @override
  ConsumerState<ChallengeScreen> createState() => _ChallengeScreenState();
}

class _ChallengeScreenState extends ConsumerState<ChallengeScreen> {
  String _kind = 'pk', _query = '';
  int _minutes = 10;
  late Future<List<Json>> _rooms = _find();

  Future<List<Json>> _find() async => mapList(
    await ref
        .read(apiProvider)
        .get(
          '/battles/rivals',
          query: {'roomId': widget.roomId, if (_query.isNotEmpty) 'q': _query},
        ),
    (j) => j,
  );

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final games = ref.watch(gameListProvider).valueOrNull ?? const <Json>[];
    return Scaffold(
      appBar: AppBar(title: Text(s('challengeRoom'))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
            child: Wrap(
              spacing: 6,
              children: [
                for (final k in [
                  'pk',
                  for (final g in games)
                    if (g['teams'] == true) g['key'] as String,
                ])
                  ChoiceChip(
                    label: Text('${gameIcons[k]} ${s('game.$k')}'),
                    selected: _kind == k,
                    onSelected: (_) => setState(() => _kind = k),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Text(s('battle.$_kind'), style: context.text.bodySmall),
          ),
          if (_kind == 'pk')
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
              child: Wrap(
                spacing: 6,
                children: [
                  for (final m in const [5, 10, 20, 30])
                    ChoiceChip(
                      label: Text(s('minutes', {'n': context.number(m)})),
                      selected: _minutes == m,
                      onSelected: (_) => setState(() => _minutes = m),
                    ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: TextField(
              decoration: InputDecoration(
                hintText: s('findRoom'),
                prefixIcon: const Icon(Icons.search),
              ),
              onSubmitted: (v) => setState(() {
                _query = v.trim();
                _rooms = _find();
              }),
            ),
          ),
          FutureBuilder<List<Json>>(
            future: _rooms,
            builder: (context, snap) {
              if (snap.hasError) {
                return ErrorState(
                  snap.error!,
                  onRetry: () => setState(() => _rooms = _find()),
                );
              }
              if (!snap.hasData) return loader;
              if (snap.data!.isEmpty) return EmptyState(s('noRivals'));
              return Panel(
                children: [
                  for (final r in snap.data!)
                    ListTile(
                      leading: Avatar(
                        name: r['name'] as String,
                        url: r['imageUrl'] as String?,
                        size: 42,
                      ),
                      title: Text(r['name'] as String),
                      subtitle: Text(
                        s('members', {
                          'n': context.number(r['memberCount'] as int),
                        }),
                      ),
                      trailing: BusyButton(
                        compact: true,
                        label: s('challenge'),
                        onPressed: () async {
                          await ref
                              .read(gamesProvider(widget.roomId).notifier)
                              .challenge({
                                'rivalId': r['id'],
                                'kind': _kind,
                                if (_kind == 'pk') 'minutes': _minutes,
                              });
                          if (context.mounted) {
                            toast(context, s('challengeSent'));
                            context.pop();
                          }
                        },
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class GameLeadersScreen extends ConsumerStatefulWidget {
  const GameLeadersScreen({super.key, this.roomId});
  final String? roomId;
  @override
  ConsumerState<GameLeadersScreen> createState() => _GameLeadersState();
}

class _GameLeadersState extends ConsumerState<GameLeadersScreen> {
  String? _game;
  late Future<List<Json>> _list = _load();
  Future<List<Json>> _load() async => mapList(
    await ref
        .read(apiProvider)
        .get('/games/leaders', query: {'game': _game, 'roomId': widget.roomId}),
    (j) => j,
  );

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final games = ref.watch(gameListProvider).valueOrNull ?? const <Json>[];
    return Scaffold(
      appBar: AppBar(title: Text(s('bestPlayers'))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              children: [
                for (final k in [
                  null,
                  for (final g in games) g['key'] as String,
                ])
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 6),
                    child: ChoiceChip(
                      label: Text(k == null ? s('all') : s('game.$k')),
                      selected: _game == k,
                      onSelected: (_) => setState(() {
                        _game = k;
                        _list = _load();
                      }),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
            child: Text(s('lastWeek'), style: context.text.bodySmall),
          ),
          FutureBuilder<List<Json>>(
            future: _list,
            builder: (context, snap) => snap.hasError
                ? ErrorState(
                    snap.error!,
                    onRetry: () => setState(() => _list = _load()),
                  )
                : !snap.hasData
                ? loader
                : snap.data!.isEmpty
                ? EmptyState(s('noWinners'))
                : Panel(
                    children: [
                      for (final (i, r) in snap.data!.indexed)
                        Appear(
                          index: i,
                          child: PersonTile(
                            UserCard.fromJson(asJson(r['user'])),
                            subtitle: s('playedN', {
                              'n': context.number(r['played'] as int),
                            }),
                            trailing: Text(
                              '🏆 ${context.number(r['wins'] as int)}',
                              style: context.text.titleMedium,
                            ),
                            onTap: () => context.push(
                              '/users/${asJson(r['user'])['id']}',
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

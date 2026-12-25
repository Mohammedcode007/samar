import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/socket.dart';

/// One game as the server shows it. The server decides every move; this only holds the last picture.
class Game {
  Game(this.json, {this.mine, this.people = const {}, required this.skew});

  /// [before] fills in what a broadcast leaves out: the cards of the players, and what only I may see.
  factory Game.fromJson(Json j, [Game? before]) {
    final people = {...?before?.people};
    for (final p in mapList(j['players'], (p) => p)) {
      if (p['user'] != null) {
        people[p['userId'] as String] = UserCard.fromJson(asJson(p['user']));
      }
    }
    final mine = j['mine'] == null ? null : asJson(j['mine']);
    // A new question forgets the answer to the last one.
    final fresh =
        before?.view['round'] != (j['view'] as Map?)?['round'] ||
        before?.phase != (j['view'] as Map?)?['phase'];
    final keep = j['game'] == 'quiz' || j['game'] == 'talent' ? !fresh : true;
    return Game(
      j,
      mine: mine ?? (keep ? before?.mine : null),
      people: people,
      skew: (j['now'] as int) - DateTime.now().millisecondsSinceEpoch,
    );
  }

  final Json json;
  final Json? mine;
  final Map<String, UserCard> people;

  /// How far the clock of the server is ahead of this phone, in milliseconds.
  final int skew;

  String get id => json['id'] as String;
  String get game => json['game'] as String;
  String get status => json['status'] as String;
  String get hostId => json['hostId'] as String? ?? '';
  int get rev => json['rev'] as int;
  bool get lobby => status == 'lobby';
  bool get live => status == 'live';
  bool get ended => status == 'ended';
  bool get battle => json['battleId'] != null;
  Json get view => json['view'] == null ? const {} : asJson(json['view']);
  String get phase => view['phase'] as String? ?? '';
  Json? get last => json['last'] == null ? null : asJson(json['last']);
  int get move => last?['n'] as int? ?? 0;
  List<Json> get players => mapList(
    json['players'],
    (p) => p,
  ).where((p) => p['left'] != true).toList();
  List<Json> get result => mapList(json['result'], (r) => r);
  List<int> get teams => (json['teams'] as List? ?? const []).cast<int>();
  bool has(String userId) => players.any((p) => p['userId'] == userId);
  String name(String? userId) => people[userId]?.displayName ?? '…';
  Map<String, int> scores([String key = 'scores']) =>
      Map<String, int>.from(view[key] as Map? ?? const {});

  /// What is left of this step.
  Duration get left {
    final due = json['due'] as int?;
    if (due == null) return Duration.zero;
    final ms = due - DateTime.now().millisecondsSinceEpoch - skew;
    return Duration(milliseconds: ms < 0 ? 0 : ms);
  }

  Game withMine(Json? mine) =>
      Game(json, mine: mine, people: people, skew: skew);
}

class RoomGames {
  const RoomGames({
    required this.rules,
    required this.mayChange,
    required this.mayStart,
    required this.open,
    required this.games,
    this.battle,
    this.invitations = const [],
    this.wins = 0,
    this.hit,
  });
  final Json rules;
  final bool mayChange, mayStart, open;
  final List<Game> games;
  final Json? battle;
  final List<Json> invitations;
  final int wins;

  /// The side that scored last, and when.
  final ({int side, DateTime at})? hit;

  RoomGames copyWith({
    List<Game>? games,
    Json? Function()? battle,
    List<Json>? invitations,
    ({int side, DateTime at})? hit,
  }) => RoomGames(
    rules: rules,
    mayChange: mayChange,
    mayStart: mayStart,
    open: open,
    games: games ?? this.games,
    battle: battle == null ? this.battle : battle(),
    invitations: invitations ?? this.invitations,
    wins: wins,
    hit: hit ?? this.hit,
  );
}

/// The games and the challenge of one open room.
class GamesController
    extends AutoDisposeFamilyAsyncNotifier<RoomGames, String> {
  Api get _api => ref.read(apiProvider);
  final _gone = <String, Timer>{};
  Timer? _reload;

  @override
  Future<RoomGames> build(String arg) async {
    listenLive(ref, _onEvent, onReconnect: _refresh);
    ref.onDispose(() {
      _reload?.cancel();
      for (final t in _gone.values) {
        t.cancel();
      }
    });
    return _fetch();
  }

  Future<RoomGames> _fetch() async {
    final battles = _api.get('/battles/room/$arg');
    battles.ignore();
    final j = asJson(await _api.get('/games/room/$arg'));
    final b = asJson(await battles);
    final old = {
      for (final g in state.valueOrNull?.games ?? const <Game>[]) g.id: g,
    };
    return RoomGames(
      rules: asJson(j['rules']),
      mayChange: j['mayChange'] as bool,
      mayStart: j['mayStart'] as bool,
      open: j['open'] as bool,
      games: mapList(j['items'], (g) => Game.fromJson(g, old[g['id']])),
      battle: b['now'] == null ? null : asJson(b['now']),
      invitations: mapList(b['invitations'], (x) => x),
      wins: b['wins'] as int,
    );
  }

  Future<void> _refresh() async {
    try {
      state = AsyncData(await _fetch());
    } catch (e, st) {
      if (!state.hasValue) state = AsyncError(e, st);
    }
  }

  void put(Json j) {
    final s = state.valueOrNull;
    if (s == null) return;
    final id = j['id'];
    final before = s.games.where((g) => g.id == id).firstOrNull;
    if (before != null && before.rev > (j['rev'] as int)) return;
    final now = Game.fromJson(j, before);
    if (now.status == 'cancelled') return remove(now.id);
    state = AsyncData(
      s.copyWith(
        games: [
          for (final g in s.games) g.id == id ? now : g,
          if (before == null) now,
        ],
      ),
    );
    // The winners stay for a while, then the table is cleared.
    if (now.ended) {
      _gone[now.id] ??= Timer(
        const Duration(seconds: 25),
        () => remove(now.id),
      );
    }
  }

  void remove(String id) {
    final s = state.valueOrNull;
    if (s == null) return;
    state = AsyncData(
      s.copyWith(games: s.games.where((g) => g.id != id).toList()),
    );
  }

  Future<void> open(String game, Map<String, int> options) async => put(
    asJson(
      await _api.post('/games/room/$arg', {'game': game, 'options': options}),
    ),
  );
  Future<void> join(String id) async =>
      put(asJson(await _api.post('/games/$id/join')));
  Future<void> start(String id) async =>
      put(asJson(await _api.post('/games/$id/start')));
  Future<void> leave(String id) => _api.post('/games/$id/leave');
  Future<void> stop(String id) => _api.post('/games/$id/stop');
  Future<void> act(String id, Json action) async =>
      put(asJson(await _api.post('/games/$id/act', action)));

  Future<void> rules(Json change) async {
    await _api.patch('/games/room/$arg', change);
    await _refresh();
  }

  Future<void> challenge(Json body) async {
    await _api.post('/battles', {...body, 'roomId': arg});
    await _refresh();
  }

  Future<void> answer(String battleId, bool yes) async {
    await _api.post('/battles/$battleId/${yes ? 'accept' : 'end'}');
    await _refresh();
  }

  void _onEvent(ServerEvent e) {
    final s = state.valueOrNull;
    final d = e.data;
    if (s == null) return;
    switch (e.name) {
      case 'game:update' when (d['rooms'] as List).contains(arg):
        put(d);
      case 'game:mine':
        final g = s.games.where((g) => g.id == d['id']).firstOrNull;
        if (g == null || g.rev > (d['rev'] as int)) return;
        final mine = d['mine'] == null ? null : asJson(d['mine']);
        state = AsyncData(
          s.copyWith(
            games: [
              for (final x in s.games) x.id == g.id ? x.withMine(mine) : x,
            ],
          ),
        );
      case 'battle:update' when _ours(d):
        _refresh();
      case 'battle:score' when s.battle != null && d['id'] == s.battle!['id']:
        state = AsyncData(
          s.copyWith(
            battle: () => {...s.battle!, 'scores': d['scores']},
            hit: (side: d['side'] as int, at: DateTime.now()),
          ),
        );
      case 'room:update' when d['id'] == arg:
        _reload?.cancel();
        _reload = Timer(const Duration(milliseconds: 600), _refresh);
    }
  }

  bool _ours(Json b) =>
      [b['from'], b['to']].any((r) => r != null && asJson(r)['id'] == arg);
}

final gamesProvider = AsyncNotifierProvider.autoDispose
    .family<GamesController, RoomGames, String>(GamesController.new);

/// The games that the team left open.
final gameListProvider = FutureProvider.autoDispose<List<Json>>(
  (ref) async => mapList(await ref.read(apiProvider).get('/games'), (j) => j),
);

const gameIcons = {
  'arena': '🃏',
  'quiz': '❓',
  'ludo': '🎲',
  'snakes': '🐍',
  'domino': '🁫',
  'word': '🤫',
  'connect4': '🔴',
  'race': '🏎️',
  'talent': '🎤',
  'pool': '🎱',
  'hop': '🪨',
  'pk': '⚔️',
};

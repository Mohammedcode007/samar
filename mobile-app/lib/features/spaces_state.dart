import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/message_log.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/socket.dart';
import '../core/store.dart';
import '../fx/engine.dart';
import 'unseen.dart';

typedef SpaceKey = ({String kind, String id});

/// Rooms or groups I joined, newest activity first.
final mySpacesProvider = FutureProvider.family<List<Space>, String>((
  ref,
  kind,
) async {
  if (ref.watch(myIdProvider).isEmpty) return const [];
  Timer? wait;
  ref.onDispose(() => wait?.cancel());
  listenLive(ref, (e) {
    if (!e.name.startsWith('$kind:')) return;
    // A busy group sends many events; one refresh covers them all.
    wait ??= Timer(const Duration(seconds: 2), ref.invalidateSelf);
  }, onReconnect: ref.invalidateSelf);
  final page = asJson(
    await ref.read(apiProvider).get('/${kind}s/mine', query: {'limit': 50}),
  );
  return mapList(page['items'], (j) => Space(kind, j));
});

final groupUnreadProvider = Provider<int>(
  (ref) =>
      ref
          .watch(mySpacesProvider('group'))
          .valueOrNull
          ?.where((g) => !g.silent && g.unread > 0)
          .length ??
      0,
);

class SpaceState {
  const SpaceState({
    required this.space,
    required this.log,
    this.typing = const {},
    this.entrance,
    this.gift,
    this.boost,
  });
  final Space space;
  final MessageLog log;

  /// user id → name
  final Map<String, String> typing;

  /// Shown for a few seconds, then cleared. An entrance holds the person and their own words.
  final Json? entrance;
  final Json? gift;

  /// Who lifted the room just now: plays the big effect once.
  final Json? boost;

  SpaceState copyWith({
    Space? space,
    MessageLog? log,
    Map<String, String>? typing,
    Json? Function()? entrance,
    Json? Function()? gift,
    Json? Function()? boost,
  }) => SpaceState(
    space: space ?? this.space,
    log: log ?? this.log,
    typing: typing ?? this.typing,
    entrance: entrance == null ? this.entrance : entrance(),
    gift: gift == null ? this.gift : gift(),
    boost: boost == null ? this.boost : boost(),
  );
}

/// One open room or group. The server decides everything; this only shows it and asks.
/// What the list knew about a place, kept when it is tapped, so the place opens at once.
final spaceHints = <String, Json>{};

class SpaceController
    extends AutoDisposeFamilyAsyncNotifier<SpaceState, SpaceKey> {
  Api get _api => ref.read(apiProvider);
  String get path => '/${arg.kind}s/${arg.id}';
  final _timers = <String, Timer>{};
  bool _loadingOlder = false;
  int _readSeq = 0;

  @override
  Future<SpaceState> build(SpaceKey arg) async {
    final socket = ref.read(socketProvider);
    void enter() =>
        socket.ask('space:enter', {'kind': arg.kind, 'id': arg.id}).ignore();
    listenLive(
      ref,
      _onEvent,
      onReconnect: () {
        enter();
        reload();
      },
    );
    ref.onDispose(() {
      for (final t in _timers.values) {
        t.cancel();
      }
      // The back button only hides a room: I stay inside, and counted, until I choose to exit.
      if (arg.kind == 'room' && !socket.insideRooms.contains(arg.id)) {
        socket.ask('space:leave', {'kind': arg.kind, 'id': arg.id}).ignore();
      }
    });
    // Seen before: it opens at once as it was, and the fresh copy follows in the background.
    final kept = _kept();
    final s = kept ?? await _fetch();
    if (kept != null) Future.microtask(reload);
    // Only members open the door: a guest never receives what is said inside.
    if (s.space.joined) {
      enter();
      if (arg.kind == 'room') _stayInside(socket);
    }
    return s;
  }

  /// A room I am inside stays loaded after I go back, so coming in again is instant.
  KeepAliveLink? _alive;
  void _stayInside(SocketService socket) {
    socket.insideRooms.add(arg.id);
    _alive ??= ref.keepAlive();
  }

  void _letGo() {
    ref.read(socketProvider).insideRooms.remove(arg.id);
    _alive?.close();
    _alive = null;
  }

  /// The place as it was last seen, from the pages kept on the phone, or from the list it was opened from.
  SpaceState? _kept() {
    final space = _api.seen(path) ?? spaceHints[path];
    if (space is! Map) return null;
    final s = Space(arg.kind, asJson(space));
    if (!s.joined) return null;
    // A room I went out of starts clean when I come back (the server drops what was said before),
    // so old messages are not shown for a moment and then taken away.
    final inside = ref.read(socketProvider).insideRooms.contains(arg.id);
    final page = arg.kind == 'room' && !inside
        ? null
        : _api.seen('$path/messages', {'limit': 40});
    if (page is! Map) {
      return SpaceState(
        space: s,
        log: const MessageLog.empty().merge(const [], hasOlder: false),
      );
    }
    try {
      final data = asJson(page);
      return SpaceState(
        space: s,
        log: const MessageLog.empty().merge(
          mapList(data['items'], Message.fromSpace),
          hasOlder: data['hasMore'] as bool,
        ),
      );
    } catch (_) {
      return null; // kept by an older version
    }
  }

  Future<SpaceState> _fetch() async {
    // Both at once: the answer about the messages is simply not used when this place is closed to me.
    final waiting = _api.get('$path/messages', query: {'limit': 40});
    waiting.ignore();
    var space = Space(arg.kind, asJson(await _api.get(path)));
    if (!space.joined) {
      return SpaceState(space: space, log: const MessageLog.empty());
    }
    final Json page;
    try {
      page = asJson(await waiting);
    } on ApiException catch (e) {
      if (e.code != 'ROOM_PASSWORD') rethrow;
      // The password changed since I typed it: shown as outside, so the join button asks for it.
      space = Space(arg.kind, {
        ...space.json,
        'me': {...space.me, 'state': null, 'role': null},
      });
      return SpaceState(space: space, log: const MessageLog.empty());
    }
    return SpaceState(
      space: space,
      log: const MessageLog.empty().merge(
        mapList(page['items'], Message.fromSpace),
        hasOlder: page['hasMore'] as bool,
      ),
    );
  }

  Future<void> reload() async {
    try {
      state = AsyncData(await _fetch());
    } catch (e, st) {
      if (!state.hasValue || (e is ApiException && !e.offline)) {
        state = AsyncError(e, st);
      }
    }
  }

  void _set(SpaceState Function(SpaceState) change) {
    final s = state.valueOrNull;
    if (s != null) state = AsyncData(change(s));
  }

  void receive(Iterable<Message> messages) =>
      _set((s) => s.copyWith(log: s.log.merge(messages)));

  Future<void> loadOlder() async {
    final s = state.valueOrNull;
    if (s == null || !s.log.hasOlder || _loadingOlder || s.log.firstSeq == 0) {
      return;
    }
    _loadingOlder = true;
    try {
      final page = asJson(
        await _api.get(
          '$path/messages',
          query: {'before': s.log.firstSeq, 'limit': 40},
        ),
      );
      _set(
        (s) => s.copyWith(
          log: s.log.merge(
            mapList(page['items'], Message.fromSpace),
            hasOlder: page['hasMore'] as bool,
          ),
        ),
      );
    } on ApiException {
      // Scrolling again retries.
    } finally {
      _loadingOlder = false;
    }
  }

  void markRead() {
    final s = state.valueOrNull;
    if (s == null || !s.space.joined || s.log.lastSeq <= _readSeq) return;
    _readSeq = s.log.lastSeq;
    _api
        .post('$path/read', {'seq': _readSeq})
        .then<void>(
          (_) {},
          onError: (_) {
            _readSeq = 0;
          },
        );
  }

  /// Join, leave, moderation and settings all end with fresh data from the server.
  Future<dynamic> act(String method, String tail, [Object? body]) async {
    final answer = await _api.call(method, '$path$tail', body: body);
    final was = state.valueOrNull?.space.joined ?? false;
    await reload();
    // Just joined: now the room is open on this screen.
    final now = state.valueOrNull?.space.joined ?? false;
    final socket = ref.read(socketProvider);
    if (!was && now) {
      socket.ask('space:enter', {'kind': arg.kind, 'id': arg.id}).ignore();
      if (arg.kind == 'room') _stayInside(socket);
    }
    // Left, removed or banned: out for real.
    if (was && !now) _letGo();
    ref.invalidate(mySpacesProvider(arg.kind));
    return answer;
  }

  Future<void> edit(String id, String text) async => receive([
    Message.fromSpace(
      asJson(await _api.patch('$path/messages/$id', {'text': text})),
    ),
  ]);
  Future<void> react(String id, String? emoji) async => receive([
    Message.fromSpace(
      asJson(await _api.put('$path/messages/$id/reaction', {'emoji': emoji})),
    ),
  ]);
  Future<void> pin(String id, bool pinned) async => receive([
    Message.fromSpace(
      asJson(await _api.put('$path/messages/$id/pin', {'pinned': pinned})),
    ),
  ]);
  Future<void> delete(List<String> ids) =>
      _api.post('$path/messages/delete', {'messageIds': ids});

  DateTime _typingSent = DateTime(0);
  void typing() {
    final now = DateTime.now();
    if (now.difference(_typingSent) < const Duration(seconds: 3)) return;
    _typingSent = now;
    ref.read(socketProvider).ask('space:typing', {
      'kind': arg.kind,
      'id': arg.id,
    }).ignore();
  }

  /// Gifts that arrive together are shown one after the other, so nobody's gift is missed.
  final _gifts = <Json>[];
  void _nextGift() {
    final next = _gifts.isEmpty ? null : _gifts.removeAt(0);
    _set((s) => s.copyWith(gift: () => next));
    if (next != null) {
      _later(
        'gift',
        Duration(
          milliseconds:
              (giftSeconds(
                        asJson(next['gift'])['effect'] as String?,
                        asJson(next['gift'])['seconds'],
                      ) *
                      1000)
                  .round(),
        ),
        _nextGift,
      );
    }
  }

  /// Goes out of the room. My place stays; messages from before are gone for me when I come back.
  Future<void> exit() async {
    await _api.post('$path/exit');
    _letGo();
    ref.invalidate(mySpacesProvider(arg.kind));
  }

  void _later(String key, Duration wait, VoidCallback run) {
    _timers[key]?.cancel();
    _timers[key] = Timer(wait, run);
  }

  void _onEvent(ServerEvent e) {
    final d = e.data;
    final mine = d['id'] == arg.id;
    final unseen = ref.read(unseenProvider);
    // Someone I do not want to see neither enters, types nor gives gifts on my screen.
    if (unseen.contains(
      '${d['userId'] ?? d['fromId'] ?? (d['user'] is Map ? d['user']['id'] : '')}',
    )) {
      return;
    }
    switch (e.name) {
      case 'room:message:new' || 'group:message:new' when mine:
        final m = Message.fromSpace(asJson(d['message']));
        // The broadcast is the same for everyone, so my vote and reaction are not in it.
        receive([m]);
        _set((s) => s.copyWith(typing: {...s.typing}..remove(m.senderId)));
      case 'room:message:update' || 'group:message:update' when mine:
        final raw = asJson(d['message']);
        final old = state.valueOrNull?.log.messages
            .where((m) => m.id == raw['id'])
            .firstOrNull;
        if (old == null) return;
        receive([
          Message.fromSpace({...raw, 'myReaction': old.myReaction}),
        ]);
      case 'poll:update':
        _set((s) => s.copyWith(log: s.log.mergePoll(asJson(d['poll']))));
      case 'space:typing' when mine:
        final id = d['userId'] as String;
        _set((s) => s.copyWith(typing: {...s.typing, id: d['name'] as String}));
        _later(
          'typing:$id',
          const Duration(seconds: 5),
          () => _set((s) => s.copyWith(typing: {...s.typing}..remove(id))),
        );
      case 'room:entrance' when mine:
        _set((s) => s.copyWith(entrance: () => d));
        _later(
          'entrance',
          const Duration(seconds: 5),
          () => _set((s) => s.copyWith(entrance: () => null)),
        );
      case 'room:here' when mine:
        _set(
          (s) => s.copyWith(
            space: Space(arg.kind, {...s.space.json, 'here': d['count']}),
          ),
        );
      // "… came in / went out" now comes as a stored line from the room itself (room:message:new).
      case 'room:boosted' when mine:
        _set((s) => s.copyWith(boost: () => d));
        _later(
          'boost',
          const Duration(milliseconds: 5400),
          () => _set((s) => s.copyWith(boost: () => null)),
        );
      case 'gift:effect' when d['roomId'] == arg.id:
        if (_gifts.length < 12) _gifts.add(d);
        if (state.valueOrNull?.gift == null) _nextGift();
      case 'room:update' ||
              'group:update' ||
              'boost:update' ||
              'room:member' ||
              'group:member' ||
              'room:removed' ||
              'group:removed' ||
              'room:purged' ||
              'group:purged'
          when mine:
        _later('reload', const Duration(milliseconds: 400), reload);
    }
  }
}

final spaceProvider = AsyncNotifierProvider.autoDispose
    .family<SpaceController, SpaceState, SpaceKey>(SpaceController.new);

/// Keeps the draft of a room or group apart from private chats.
String spaceDraft(SpaceKey k) => 'draft:${k.kind}:${k.id}';
void forgetSpace(Store store, SpaceKey k) => store.write(spaceDraft(k), null);

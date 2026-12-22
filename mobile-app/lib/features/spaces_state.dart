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
    final s = await _fetch();
    // Only members open the door: a guest never receives what is said inside.
    if (s.space.joined) {
      enter();
      if (arg.kind == 'room') socket.insideRooms.add(arg.id);
    }
    return s;
  }

  Future<SpaceState> _fetch() async {
    // Both at once: the answer about the messages is simply not used when this place is closed to me.
    final waiting = _api.get('$path/messages', query: {'limit': 40});
    waiting.ignore();
    final space = Space(arg.kind, asJson(await _api.get(path)));
    if (!space.joined) {
      return SpaceState(space: space, log: const MessageLog.empty());
    }
    final page = asJson(await waiting);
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
      if (arg.kind == 'room') socket.insideRooms.add(arg.id);
    }
    // Left, removed or banned: out for real.
    if (was && !now) socket.insideRooms.remove(arg.id);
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
    ref.read(socketProvider).insideRooms.remove(arg.id);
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
      case 'room:presence' when mine:
        final user = asJson(d['user']);
        if (user['id'] == ref.read(myIdProvider)) return;
        _set((s) => s.copyWith(log: s.log.merge([_presenceLine(s, d, user)])));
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

int _presenceNumber = 0;

/// "… came in" or "… went out": a line for the people inside now, never stored on the server. It stands after
/// the newest message, so it never moves older ones.
Message _presenceLine(SpaceState s, Json d, Json user) {
  final now = DateTime.now();
  final id = 'here:${_presenceNumber += 1}';
  return Message.fromSpace({
    'id': id,
    'spaceId': d['id'],
    'seq': s.log.lastSeq,
    'clientId': id,
    'sender': null,
    'type': 'system',
    'text': '',
    'system': {
      'key': d['in'] == true ? 'here_in' : 'here_out',
      'targetId': user['id'],
      'targetName': user['displayName'],
    },
    'pinned': false,
    'edited': false,
    'deleted': false,
    'reactions': const <String, int>{},
    'createdAt': now.toUtc().toIso8601String(),
  });
}

final spaceProvider = AsyncNotifierProvider.autoDispose
    .family<SpaceController, SpaceState, SpaceKey>(SpaceController.new);

/// Keeps the draft of a room or group apart from private chats.
String spaceDraft(SpaceKey k) => 'draft:${k.kind}:${k.id}';
void forgetSpace(Store store, SpaceKey k) => store.write(spaceDraft(k), null);

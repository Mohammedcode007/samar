import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/message_log.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/socket.dart';
import '../core/store.dart';
import 'spaces_state.dart';

// ---------- Chat list ----------

class ChatsController extends AsyncNotifier<List<Conversation>> {
  Api get _api => ref.read(apiProvider);
  Store get _store => ref.read(storeProvider);
  String? _cursor;
  bool _loadingMore = false;
  bool get hasMore => _cursor != null;

  @override
  Future<List<Conversation>> build() async {
    // A different account means a different list.
    if (ref.watch(myIdProvider).isEmpty) return const [];
    listenLive(ref, _onEvent, onReconnect: refresh);
    final saved = _store.read<List<dynamic>>('chats');
    if (saved != null) {
      Future.microtask(refresh);
      return mapList(saved, Conversation.fromJson);
    }
    return _fetch();
  }

  Future<List<Conversation>> _fetch() async {
    final pages = await Future.wait([
      _api.get('/chats', query: {'view': 'pinned', 'limit': 50}),
      _api.get('/chats', query: {'limit': 30}),
    ]);
    _cursor = asJson(pages[1])['nextCursor'] as String?;
    final byId = <String, Conversation>{
      for (final p in pages)
        for (final c in mapList(asJson(p)['items'], Conversation.fromJson))
          c.id: c,
    };
    final list = byId.values.toList()..sort(compareConversations);
    _save(list);
    _watch(list);
    _confirmDelivery(list);
    return list;
  }

  Future<void> refresh() async {
    try {
      state = AsyncData(await _fetch());
    } catch (e, st) {
      // Keep the saved copy on screen when offline.
      if (!state.hasValue) state = AsyncError(e, st);
    }
  }

  Future<void> loadMore() async {
    final cursor = _cursor, current = state.valueOrNull;
    if (cursor == null || current == null || _loadingMore) return;
    _loadingMore = true;
    try {
      final page = asJson(
        await _api.get('/chats', query: {'limit': 30, 'cursor': cursor}),
      );
      _cursor = page['nextCursor'] as String?;
      final known = {for (final c in state.valueOrNull ?? current) c.id};
      _set([
        ...state.valueOrNull ?? current,
        ...mapList(
          page['items'],
          Conversation.fromJson,
        ).where((c) => !known.contains(c.id)),
      ]);
    } on ApiException {
      // Scrolling again retries.
    } finally {
      _loadingMore = false;
    }
  }

  void _save(List<Conversation> list) =>
      _store.write('chats', list.take(50).map((c) => c.toJson()).toList());

  void _set(List<Conversation> list) {
    final visible = list.where((c) => !c.archived).toList()
      ..sort(compareConversations);
    state = AsyncData(visible);
    _save(visible);
    _watch(visible);
  }

  void _watch(List<Conversation> list) =>
      ref.read(socketProvider).watch('list', {for (final c in list) c.peer.id});

  /// Puts a conversation the server just returned into the list, or takes it out.
  void put(Conversation c) => _set([
    ...?state.valueOrNull?.where((x) => x.id != c.id),
    if (!c.archived && c.lastMessage != null) c,
  ]);

  void removeLocal(String id) =>
      _set([...?state.valueOrNull?.where((c) => c.id != id)]);

  void _edit(String id, Conversation Function(Conversation) change) {
    final list = state.valueOrNull;
    if (list == null || !list.any((c) => c.id == id)) return;
    _set([for (final c in list) c.id == id ? change(c) : c]);
  }

  /// Tells the other side that messages reached this phone, even with the chat closed.
  void _confirmDelivery(List<Conversation> list) {
    final me = ref.read(myIdProvider);
    for (final c in list) {
      final last = c.lastMessage;
      if (c.unread > 0 && last != null && last.senderId != me) {
        _delivered(c.id, last.seq);
      }
    }
  }

  void _delivered(String id, int seq) => ref.read(socketProvider).ask(
    'message:delivered',
    {'conversationId': id, 'seq': seq},
  ).ignore();

  void _onEvent(ServerEvent e) {
    final id = e.data['conversationId'] as String?;
    switch (e.name) {
      case 'message:new':
        final m = Message.fromJson(asJson(e.data['message']));
        final mine = m.senderId == ref.read(myIdProvider);
        if (!mine) _delivered(m.conversationId, m.seq);
        final known =
            state.valueOrNull?.any((c) => c.id == m.conversationId) ?? false;
        if (!known) {
          refresh(); // new chat, or one that was archived
        } else {
          _edit(
            m.conversationId,
            (c) => c.lastMessage != null && c.lastMessage!.seq >= m.seq
                ? c
                : c.copyWith(
                    lastMessage: m,
                    unread: mine || m.type == 'system'
                        ? c.unread
                        : c.unread + 1,
                  ),
          );
        }
      case 'message:update':
        final m = Message.fromJson(asJson(e.data['message']));
        _edit(
          m.conversationId,
          (c) => c.lastMessage?.id == m.id ? c.copyWith(lastMessage: m) : c,
        );
      case 'message:hidden':
        refresh();
      case 'conversation:update':
        if (id != null) {
          _edit(id, (c) => c.copyWith(unread: e.data['unread'] as int?));
        }
      case 'message:receipt':
        if (id != null) _edit(id, (c) => applyReceipt(c, e.data));
      case 'presence:update':
        final user = e.data['userId'];
        final online = e.data['online'] as bool? ?? false;
        final list = state.valueOrNull ?? const <Conversation>[];
        for (final c in list.where((c) => c.peer.id == user)) {
          if (c.peer.online != online) {
            _edit(c.id, (c) => c.copyWith(peer: c.peer.withPresence(online)));
          }
        }
    }
  }
}

Conversation applyReceipt(Conversation c, Json data) {
  if (data['userId'] != c.peer.id) return c;
  final seq = data['seq'] as int;
  final read = data['kind'] == 'read';
  return c.copyWith(
    peerReadSeq: read ? seq : null,
    peerDeliveredSeq: seq > c.peerDeliveredSeq ? seq : null,
  );
}

final chatsProvider =
    AsyncNotifierProvider<ChatsController, List<Conversation>>(
      ChatsController.new,
    );

final unreadProvider = Provider<int>(
  (ref) =>
      ref
          .watch(chatsProvider)
          .valueOrNull
          ?.where((c) => !c.muted)
          .fold<int>(0, (n, c) => n + c.unread) ??
      0,
);

// ---------- Outbox ----------

/// Sends messages in order, one at a time, and survives closing the app. Each message has a
/// clientId, so a retry after a lost answer cannot deliver it twice.
class Outbox extends Notifier<List<OutboxItem>> {
  bool _running = false;
  int _attempt = 0;
  Timer? _timer;
  final progress = ValueNotifier<Map<String, double>>({});

  @override
  List<OutboxItem> build() {
    ref.watch(myIdProvider);
    final socket = ref.read(socketProvider);
    void online() {
      if (!socket.connected.value) return;
      _attempt = 0;
      _timer?.cancel();
      _flush();
    }

    socket.connected.addListener(online);
    ref.onDispose(() {
      _timer?.cancel();
      socket.connected.removeListener(online);
    });
    Future.microtask(_flush);
    return mapList(
      ref.read(storeProvider).read<List<dynamic>>('outbox'),
      OutboxItem.fromJson,
    );
  }

  void _set(List<OutboxItem> items) {
    state = items;
    ref
        .read(storeProvider)
        .write('outbox', items.map((i) => i.toJson()).toList());
  }

  void add(OutboxItem item) {
    _set([...state, item]);
    _flush();
  }

  void retry(String clientId) {
    _set([
      for (final i in state)
        i.clientId == clientId ? i.copyWith(failed: () => null) : i,
    ]);
    _flush();
  }

  void discard(String clientId) =>
      _set(state.where((i) => i.clientId != clientId).toList());

  void _replace(OutboxItem item) =>
      _set([for (final i in state) i.clientId == item.clientId ? item : i]);

  Future<void> _flush() async {
    if (_running) return;
    _running = true;
    try {
      while (true) {
        final item = state.where((i) => i.failed == null).firstOrNull;
        if (item == null) return;
        try {
          await _send(item);
          _attempt = 0;
        } on ApiException catch (e) {
          if (isTemporary(e.status)) {
            _timer?.cancel();
            _timer = Timer(backoff(_attempt++), _flush);
            return;
          }
          _replace(item.copyWith(failed: () => e.message));
        } on FileSystemException {
          // The photo was removed from the phone meanwhile.
          _replace(item.copyWith(failed: () => 'file'));
        }
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _send(OutboxItem item) async {
    final api = ref.read(apiProvider);
    var current = item;
    if (current.localPath != null && current.payload['mediaId'] == null) {
      final id = current.clientId;
      final mediaId = await api.upload(
        File(current.localPath!),
        purpose: 'chat',
        mime: imageMime(current.localPath!),
        onProgress: (p) => progress.value = {...progress.value, id: p},
      );
      // Remember it: a later retry must not upload the photo again.
      current = current.copyWith(
        payload: {...current.payload, 'mediaId': mediaId},
      );
      _replace(current);
      progress.value = {...progress.value}..remove(id);
    }
    // Keys with an underscore are for this phone only.
    final answer = asJson(
      await api.post(current.path, {
        for (final e in current.payload.entries)
          if (!e.key.startsWith('_')) e.key: e.value,
      }),
    );
    if (current.place == 'chat') {
      final sent = Message.fromJson(answer);
      if (ref.exists(chatProvider(sent.conversationId))) {
        ref.read(chatProvider(sent.conversationId).notifier).receive([sent]);
      }
    } else {
      final sent = Message.fromSpace(answer);
      final key = (kind: current.place, id: sent.conversationId);
      if (ref.exists(spaceProvider(key))) {
        ref.read(spaceProvider(key).notifier).receive([sent]);
      }
    }
    discard(current.clientId);
  }
}

final outboxProvider = NotifierProvider<Outbox, List<OutboxItem>>(Outbox.new);

// ---------- One chat ----------

class ChatState {
  const ChatState({
    required this.conversation,
    required this.log,
    this.typing = false,
  });
  final Conversation conversation;
  final MessageLog log;
  final bool typing;

  ChatState copyWith({
    Conversation? conversation,
    MessageLog? log,
    bool? typing,
  }) => ChatState(
    conversation: conversation ?? this.conversation,
    log: log ?? this.log,
    typing: typing ?? this.typing,
  );
}

class ChatController extends AutoDisposeFamilyAsyncNotifier<ChatState, String> {
  Api get _api => ref.read(apiProvider);
  Store get _store => ref.read(storeProvider);
  String get id => arg;
  bool _loadingOlder = false;
  Timer? _typingTimer, _expiryTimer;

  @override
  Future<ChatState> build(String arg) async {
    listenLive(ref, _onEvent, onReconnect: _catchUp);
    ref.onDispose(() {
      _typingTimer?.cancel();
      _expiryTimer?.cancel();
    });
    final saved = _store.read<Map<String, dynamic>>('chat:$arg');
    if (saved != null) {
      final log = const MessageLog.empty()
          .merge(mapList(saved['messages'], Message.fromJson))
          .withoutExpired(DateTime.now());
      Future.microtask(_reload);
      return ChatState(
        conversation: Conversation.fromJson(asJson(saved['conversation'])),
        log: log,
      );
    }
    final fresh = await _fetch();
    Future.microtask(() => _set(fresh));
    return fresh;
  }

  Future<ChatState> _fetch() async {
    final res = await Future.wait([
      _api.get('/chats/$id'),
      _api.get('/chats/$id/messages', query: {'limit': 40}),
    ]);
    final page = asJson(res[1]);
    return ChatState(
      conversation: Conversation.fromJson(asJson(res[0])),
      log: const MessageLog.empty().merge(
        mapList(page['items'], Message.fromJson),
        hasOlder: page['hasMore'] as bool,
      ),
    );
  }

  /// Replaces the saved copy, so edits and deletions made while away are not missed.
  Future<void> _reload() async {
    try {
      _set(await _fetch());
    } catch (e, st) {
      if (!state.hasValue) state = AsyncError(e, st);
    }
  }

  Future<void> _catchUp() => state.hasValue ? _reload() : Future.value();

  void _set(ChatState s) {
    state = AsyncData(s);
    ref.read(socketProvider).watch('chat', {s.conversation.peer.id});
    _store.write('chat:$id', {
      'conversation': s.conversation.toJson(),
      'messages': [for (final m in s.log.messages.take(40)) m.raw],
    });
    _scheduleExpiry(s.log);
  }

  void _scheduleExpiry(MessageLog log) {
    _expiryTimer?.cancel();
    final times = [
      for (final m in log.messages)
        if (m.expiresAt != null) m.expiresAt!,
    ]..sort();
    if (times.isEmpty) return;
    final wait = times.first.difference(DateTime.now());
    // A phone timer cannot be trusted for months; check at least once an hour.
    final safe = wait > const Duration(hours: 1)
        ? const Duration(hours: 1)
        : wait.isNegative
        ? Duration.zero
        : wait;
    _expiryTimer = Timer(safe, () {
      final s = state.valueOrNull;
      if (s != null) {
        _set(s.copyWith(log: s.log.withoutExpired(DateTime.now())));
      }
    });
  }

  void receive(Iterable<Message> messages) {
    final s = state.valueOrNull;
    if (s != null) _set(s.copyWith(log: s.log.merge(messages)));
  }

  Future<void> loadOlder() async {
    final s = state.valueOrNull;
    if (s == null || !s.log.hasOlder || _loadingOlder || s.log.firstSeq == 0) {
      return;
    }
    _loadingOlder = true;
    try {
      final page = asJson(
        await _api.get(
          '/chats/$id/messages',
          query: {'before': s.log.firstSeq, 'limit': 40},
        ),
      );
      final now = state.valueOrNull;
      if (now != null) {
        _set(
          now.copyWith(
            log: now.log.merge(
              mapList(page['items'], Message.fromJson),
              hasOlder: page['hasMore'] as bool,
            ),
          ),
        );
      }
    } on ApiException {
      // Scrolling again retries.
    } finally {
      _loadingOlder = false;
    }
  }

  int _readSeq = 0;

  /// Called while the newest message is really on the screen.
  void markRead() {
    final s = state.valueOrNull;
    final seq = s?.log.lastSeq ?? 0;
    if (s == null || seq <= _readSeq) return;
    _readSeq = seq;
    _api
        .post('/chats/$id/read', {'seq': seq})
        .then<void>(
          (_) {},
          onError: (_) {
            _readSeq = 0; // tried again with the next message or visit
          },
        );
  }

  Future<void> edit(String messageId, String text) async => receive([
    Message.fromJson(
      asJson(
        await _api.patch('/chats/$id/messages/$messageId', {'text': text}),
      ),
    ),
  ]);

  Future<void> react(String messageId, String? emoji) async => receive([
    Message.fromJson(
      asJson(
        await _api.put('/chats/$id/messages/$messageId/reaction', {
          'emoji': emoji,
        }),
      ),
    ),
  ]);

  Future<void> pin(String messageId, bool pinned) async => receive([
    Message.fromJson(
      asJson(
        await _api.put('/chats/$id/messages/$messageId/pin', {
          'pinned': pinned,
        }),
      ),
    ),
  ]);

  Future<void> remove(List<String> ids, {required bool everyone}) async {
    await _api.post('/chats/$id/messages/delete', {
      'messageIds': ids,
      'scope': everyone ? 'everyone' : 'me',
    });
    if (!everyone) _hide(ids);
  }

  void _hide(Iterable<String> ids) {
    final s = state.valueOrNull;
    if (s != null) _set(s.copyWith(log: s.log.remove(ids)));
  }

  Future<void> setDisappearing(int seconds) async {
    final c = Conversation.fromJson(
      asJson(await _api.put('/chats/$id/disappearing', {'seconds': seconds})),
    );
    final s = state.valueOrNull;
    if (s != null) _set(s.copyWith(conversation: c));
  }

  DateTime _typingSent = DateTime(0);

  /// At most one event every three seconds while typing.
  void typing() {
    final now = DateTime.now();
    if (now.difference(_typingSent) < const Duration(seconds: 3)) return;
    _typingSent = now;
    ref.read(socketProvider).ask('typing:set', {
      'conversationId': id,
      'typing': true,
    }).ignore();
  }

  void _setTyping(bool on) {
    final s = state.valueOrNull;
    if (s != null && s.typing != on) {
      state = AsyncData(s.copyWith(typing: on));
    }
  }

  void _onEvent(ServerEvent e) {
    final s = state.valueOrNull;
    if (s == null) return;
    if (e.name == 'presence:update') {
      if (e.data['userId'] != s.conversation.peer.id) return;
      final online = e.data['online'] as bool? ?? false;
      state = AsyncData(
        s.copyWith(
          conversation: s.conversation.copyWith(
            peer: s.conversation.peer.withPresence(online),
          ),
        ),
      );
      return;
    }
    if (e.name == 'poll:update') {
      _set(s.copyWith(log: s.log.mergePoll(asJson(e.data['poll']))));
      return;
    }
    if (e.data['conversationId'] != id) return;
    switch (e.name) {
      case 'message:new':
        final m = Message.fromJson(asJson(e.data['message']));
        receive([m]);
        if (m.type == 'system') _catchUp(); // the timer changed
        if (m.senderId == s.conversation.peer.id) _setTyping(false);
      case 'message:update':
        final m = Message.fromJson(asJson(e.data['message']));
        _set(s.copyWith(log: s.log.update(m)));
      case 'conversation:erased':
        _catchUp();
      case 'message:hidden':
        _hide((e.data['messageIds'] as List).cast<String>());
      case 'message:receipt':
        _set(s.copyWith(conversation: applyReceipt(s.conversation, e.data)));
      case 'typing:update':
        final on = e.data['typing'] == true;
        _setTyping(on);
        _typingTimer?.cancel();
        // If "stopped typing" is lost, the sign still goes away.
        if (on) {
          _typingTimer = Timer(
            const Duration(seconds: 5),
            () => _setTyping(false),
          );
        }
    }
  }
}

final chatProvider = AsyncNotifierProvider.autoDispose
    .family<ChatController, ChatState, String>(ChatController.new);

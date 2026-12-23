import 'models.dart';

/// Messages of one chat. The same message can arrive as a send answer, a live event and a
/// history page, in any order; the id and the order number keep exactly one copy.
class MessageLog {
  const MessageLog._(this._bySeq, this.hasOlder);
  const MessageLog.empty() : _bySeq = const [], hasOlder = true;

  /// Newest first.
  final List<Message> _bySeq;
  final bool hasOlder;

  List<Message> get messages => _bySeq;
  int get lastSeq => _bySeq.isEmpty ? 0 : _bySeq.first.seq;
  int get firstSeq => _bySeq.isEmpty ? 0 : _bySeq.last.seq;
  Set<String> get clientIds => {for (final m in _bySeq) m.clientId};

  MessageLog merge(Iterable<Message> incoming, {bool? hasOlder}) {
    final byId = {for (final m in _bySeq) m.id: m};
    for (final m in incoming) {
      byId[m.id] = m;
    }
    // Lines that exist only on this phone share the number of the message before them; time orders them.
    final list = byId.values.toList()
      ..sort((a, b) {
        final bySeq = b.seq.compareTo(a.seq);
        return bySeq != 0 ? bySeq : b.createdAt.compareTo(a.createdAt);
      });
    return MessageLog._(List.unmodifiable(list), hasOlder ?? this.hasOlder);
  }

  /// New numbers for a poll. My own choice is not in the broadcast, so it is kept.
  MessageLog mergePoll(Json poll) => merge([
    for (final m in _bySeq)
      if (m.poll?['id'] == poll['id'])
        _reparse(m, {
          ...poll,
          'mine': (poll['mine'] as List? ?? const []).isEmpty
              ? m.poll!['mine']
              : poll['mine'],
        }),
  ]);

  /// An update for a message that is not loaded is ignored: adding it would leave a hole.
  MessageLog update(Message m) =>
      _bySeq.any((x) => x.id == m.id) ? merge([m]) : this;

  MessageLog remove(Iterable<String> ids) {
    final gone = ids.toSet();
    return MessageLog._(
      List.unmodifiable(_bySeq.where((m) => !gone.contains(m.id))),
      hasOlder,
    );
  }

  MessageLog withoutExpired(DateTime now) => _bySeq.any((m) => m.expired(now))
      ? remove(_bySeq.where((m) => m.expired(now)).map((m) => m.id))
      : this;
}

/// Messages waiting to leave the phone, kept on disk until the server answers.
class OutboxItem {
  const OutboxItem({
    required this.conversationId,
    required this.payload,
    required this.createdAt,
    this.localPath,
    this.failed,
    this.place = 'chat',
  });

  factory OutboxItem.fromJson(Json j) => OutboxItem(
    conversationId: j['conversationId'] as String,
    payload: asJson(j['payload']),
    createdAt: DateTime.parse(j['createdAt'] as String),
    localPath: j['localPath'] as String?,
    failed: j['failed'] as String?,
    place: j['place'] as String? ?? 'chat',
  );

  /// chat, room or group: decides where the message is sent.
  final String place;
  String get path => switch (place) {
    'room' => '/rooms/$conversationId/messages',
    'group' => '/groups/$conversationId/messages',
    _ => '/chats/$conversationId/messages',
  };

  final String conversationId;

  /// Exactly what is sent to the server, with the clientId that makes a retry safe.
  final Json payload;
  final DateTime createdAt;
  final String? localPath;

  /// Shown to the person; set only when trying again cannot help by itself.
  final String? failed;

  String get clientId => payload['clientId'] as String;

  OutboxItem copyWith({Json? payload, String? Function()? failed}) =>
      OutboxItem(
        conversationId: conversationId,
        payload: payload ?? this.payload,
        createdAt: createdAt,
        localPath: localPath,
        failed: failed == null ? this.failed : failed(),
        place: place,
      );

  Json toJson() => {
    'conversationId': conversationId,
    'payload': payload,
    'createdAt': createdAt.toIso8601String(),
    'localPath': localPath,
    'failed': failed,
    'place': place,
  };

  /// [me] and [role]: in a room the waiting message already stands under my own name and picture.
  Message toMessage(
    String myId,
    Json? replyPreview, {
    UserCard? me,
    String? role,
  }) => Message(
    id: 'local:$clientId',
    conversationId: conversationId,
    clientId: clientId,
    senderId: myId,
    type: payload['type'] as String,
    text: payload['text'] as String? ?? '',
    style: payload['style'] == null ? null : asJson(payload['style']),
    createdAt: createdAt.toLocal(),
    replyTo: replyPreview,
    localPath: localPath,
    viewOnce: payload['viewOnce'] == true,
    sticker: payload['_sticker'] as String?,
    state: failed == null ? SendState.sending : SendState.failed,
    error: failed,
    sender: me,
    role: role,
  );
}

/// Whether to keep trying later. Network trouble, limits and server faults pass by themselves.
bool isTemporary(int? status) =>
    status == null || status == 408 || status == 429 || status >= 500;

/// 1, 2, 4 … up to 30 seconds.
Duration backoff(int attempt) =>
    Duration(seconds: attempt >= 5 ? 30 : 1 << attempt);

bool sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

Message _reparse(Message m, Json poll) {
  final raw = {...m.raw!, 'poll': poll};
  return raw.containsKey('spaceId')
      ? Message.fromSpace(raw)
      : Message.fromJson(raw);
}

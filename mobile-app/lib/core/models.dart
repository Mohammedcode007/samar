// Plain Dart: no Flutter import, so these can be tested anywhere.

typedef Json = Map<String, dynamic>;

Json asJson(Object? v) => Map<String, dynamic>.from(v as Map);
List<T> mapList<T>(Object? v, T Function(Json) f) =>
    (v as List? ?? const []).map((e) => f(asJson(e))).toList();
DateTime? _date(Object? v) =>
    v == null ? null : DateTime.parse(v as String).toLocal();

class UserCard {
  const UserCard({
    required this.id,
    required this.publicId,
    required this.username,
    required this.displayName,
    this.avatarUrl,
    this.verified = false,
    this.deleted = false,
    this.online,
    this.lastSeenAt,
    this.look = const Look(),
    this.bot = false,
  });

  factory UserCard.fromJson(Json j) => UserCard(
    id: j['id'] as String,
    publicId: j['publicId'] as String,
    username: j['username'] as String,
    displayName: j['displayName'] as String,
    avatarUrl: j['avatarUrl'] as String?,
    verified: j['verified'] as bool? ?? false,
    deleted: j['deleted'] as bool? ?? false,
    online: j['online'] as bool?,
    lastSeenAt: _date(j['lastSeenAt']),
    look: j['look'] == null ? const Look() : Look.fromJson(asJson(j['look'])),
    bot: j['bot'] as bool? ?? false,
  );

  final Look look;

  /// An account the server runs (the bot, or one that fills a room), shown with 🤖.
  final bool bot;
  final String id, publicId, username, displayName;
  final String? avatarUrl;
  final bool verified, deleted;

  /// null means hidden by that person's privacy, not offline.
  final bool? online;
  final DateTime? lastSeenAt;

  UserCard withPresence(bool isOnline) => UserCard(
    id: id,
    publicId: publicId,
    username: username,
    displayName: displayName,
    avatarUrl: avatarUrl,
    verified: verified,
    deleted: deleted,
    look: look,
    bot: bot,
    online: isOnline,
    lastSeenAt: isOnline ? lastSeenAt : DateTime.now(),
  );

  Json toJson() => {
    'id': id,
    'publicId': publicId,
    'username': username,
    'displayName': displayName,
    'avatarUrl': avatarUrl,
    'verified': verified,
    'deleted': deleted,
    'look': look.json,
  };
}

class Me {
  Me(this.json);
  final Json json;

  String get id => json['id'] as String;
  String get publicId => json['publicId'] as String;
  String get username => json['username'] as String;
  String get displayName => json['displayName'] as String;
  String? get avatarUrl => json['avatarUrl'] as String?;
  String? get coverUrl => json['coverUrl'] as String?;
  String get bio => json['bio'] as String? ?? '';
  String? get country => json['country'] as String?;
  String? get city => json['city'] as String?;
  String? get gender => json['gender'] as String?;
  bool get verified => json['verified'] as bool? ?? false;
  bool get readReceipts => json['readReceipts'] as bool? ?? true;
  bool get showTyping => json['showTyping'] as bool? ?? true;
  String get lang => json['lang'] as String? ?? 'ar';
  bool get roomPresence => json['roomPresence'] as bool? ?? true;
  bool get hasPassword => json['hasPassword'] as bool? ?? true;
  bool get hasRecoveryCode => json['hasRecoveryCode'] as bool? ?? false;
  Map<String, String> get privacy =>
      Map<String, String>.from(json['privacy'] as Map);
  Json get notifications => asJson(json['notifications']);

  /// What the team switched off for this account: feature, until and reason.
  List<Json> get limits => mapList(json['limits'], (l) => l);
}

class Relation {
  Relation.fromJson(Json j)
    : self = j['self'] as bool,
      friend = j['friend'] as bool,
      blockedByMe = j['blockedByMe'] as bool,
      request = j['request'] as String?,
      following = j['following'] as bool,
      canMessage = j['canMessage'] as bool;
  final bool self, friend, blockedByMe, following, canMessage;
  final String? request;
}

class Profile {
  Profile.fromJson(Json j)
    : user = UserCard.fromJson(j),
      limited = j['limited'] as bool,
      relation = Relation.fromJson(asJson(j['relation'])),
      coverUrl = j['coverUrl'] as String?,
      bio = j['bio'] as String,
      country = j['country'] as String?,
      city = j['city'] as String?,
      joinedAt = _date(j['joinedAt']),
      rank = j['rank'] == null ? null : asJson(j['rank']),
      stats = j['stats'] == null ? null : asJson(j['stats']);
  final UserCard user;

  /// Given by the team: nameAr, nameEn, animationUrl (Lottie), imageUrl, color.
  final Json? rank;
  final bool limited;
  final Relation relation;
  final String? coverUrl, country, city;
  final String bio;
  final DateTime? joinedAt;

  /// friends (null when hidden), followers, following, visits
  final Json? stats;
}

class MediaFile {
  MediaFile.fromJson(this.json);
  final Json json;
  String get id => json['id'] as String;
  String get kind => json['kind'] as String;
  String get url => json['url'] as String;
  String? get thumbUrl => json['thumbUrl'] as String?;
  double? get duration => (json['duration'] as num?)?.toDouble();
  String? get name => json['name'] as String?;
  double? get aspect {
    final w = json['width'] as num?, h = json['height'] as num?;
    return w == null || h == null || h == 0 ? null : w / h;
  }
}

enum SendState { sent, sending, failed }

class Message {
  const Message({
    required this.id,
    required this.conversationId,
    required this.clientId,
    required this.senderId,
    required this.type,
    required this.createdAt,
    this.seq = 0,
    this.text = '',
    this.style,
    this.media,
    this.location,
    this.contact,
    this.replyTo,
    this.system,
    this.reactions = const [],
    this.forwarded = false,
    this.pinned = false,
    this.edited = false,
    this.deleted = false,
    this.expiresAt,
    this.state = SendState.sent,
    this.localPath,
    this.error,
    this.raw,
    this.sticker,
    this.poll,
    this.gift,
    this.viewOnce = false,
    this.viewed = false,
    this.sender,
    this.role,
    this.localBadges = const [],
    this.counts = const {},
    this.myReaction,
    this.announcement = false,
  });

  /// A message of a room or a group: many senders, and reactions as numbers.
  factory Message.fromSpace(Json j) {
    final sender = j['sender'] == null ? null : asJson(j['sender']);
    return Message(
      id: j['id'] as String,
      conversationId: j['spaceId'] as String,
      clientId: j['clientId'] as String,
      senderId: sender?['id'] as String? ?? '',
      type: j['type'] as String,
      createdAt: _date(j['createdAt'])!,
      seq: j['seq'] as int,
      text: j['text'] as String,
      style: j['style'] == null ? null : asJson(j['style']),
      media: j['media'] == null ? null : MediaFile.fromJson(asJson(j['media'])),
      location: j['location'] == null ? null : asJson(j['location']),
      contact: j['contact'] == null
          ? null
          : UserCard.fromJson(asJson(j['contact'])),
      replyTo: j['replyTo'] == null ? null : asJson(j['replyTo']),
      system: j['system'] == null ? null : asJson(j['system']),
      pinned: j['pinned'] as bool,
      edited: j['edited'] as bool,
      deleted: j['deleted'] as bool,
      raw: j,
      sticker: j['sticker'] as String?,
      poll: j['poll'] == null ? null : asJson(j['poll']),
      gift: j['gift'] == null ? null : asJson(j['gift']),
      sender: sender == null ? null : UserCard.fromJson(sender),
      role: sender?['role'] as String?,
      localBadges: mapList(sender?['localBadges'], (b) => b),
      counts: Map<String, int>.from(j['reactions'] as Map? ?? const {}),
      myReaction: j['myReaction'] as String?,
      announcement: j['announcement'] as bool? ?? false,
    );
  }

  factory Message.fromJson(Json j) => Message(
    id: j['id'] as String,
    conversationId: j['conversationId'] as String,
    clientId: j['clientId'] as String,
    senderId: j['senderId'] as String,
    type: j['type'] as String,
    createdAt: _date(j['createdAt'])!,
    seq: j['seq'] as int,
    text: j['text'] as String,
    style: j['style'] == null ? null : asJson(j['style']),
    media: j['media'] == null ? null : MediaFile.fromJson(asJson(j['media'])),
    location: j['location'] == null ? null : asJson(j['location']),
    contact: j['contact'] == null
        ? null
        : UserCard.fromJson(asJson(j['contact'])),
    replyTo: j['replyTo'] == null ? null : asJson(j['replyTo']),
    system: j['system'] == null ? null : asJson(j['system']),
    reactions: mapList(
      j['reactions'],
      (r) => (userId: r['userId'] as String, emoji: r['emoji'] as String),
    ),
    forwarded: j['forwarded'] as bool,
    pinned: j['pinned'] as bool,
    edited: j['edited'] as bool,
    deleted: j['deleted'] as bool,
    expiresAt: _date(j['expiresAt']),
    raw: j,
    sticker: j['sticker'] as String?,
    poll: j['poll'] == null ? null : asJson(j['poll']),
    gift: j['gift'] == null ? null : asJson(j['gift']),
    viewOnce: j['viewOnce'] as bool? ?? false,
    viewed: j['viewed'] as bool? ?? false,
  );

  final String? sticker, role, myReaction;
  final Json? poll, gift;
  final bool viewOnce, viewed, announcement;
  final UserCard? sender;
  final List<Json> localBadges;
  final Map<String, int> counts;
  final String id, conversationId, clientId, senderId, type, text;
  final int seq;
  final DateTime createdAt;
  final Json? style, location, replyTo, system;
  final MediaFile? media;
  final UserCard? contact;
  final List<({String userId, String emoji})> reactions;
  final bool forwarded, pinned, edited, deleted;
  final DateTime? expiresAt;
  final SendState state;
  final String? localPath, error;

  /// The server JSON, kept for the offline cache.
  final Json? raw;

  /// An invitation into a room or a group, for a message of the kind 'invite'.
  Json? get invite => raw?['invite'] == null ? null : asJson(raw!['invite']);

  /// A song asked for in a room: the room's player plays it from YouTube.
  Json? get song => raw?['song'] == null ? null : asJson(raw!['song']);

  /// A post shared here, for a message of the kind 'tweet'.
  Json? get tweet => raw?['tweet'] == null ? null : asJson(raw!['tweet']);

  bool expired(DateTime now) => expiresAt != null && !expiresAt!.isAfter(now);
}

class Conversation {
  const Conversation({
    required this.id,
    required this.peer,
    required this.lastMessageAt,
    this.lastMessage,
    this.unread = 0,
    this.archived = false,
    this.pinned = false,
    this.mutedUntil,
    this.disappearingSeconds = 0,
    this.peerReadSeq,
    this.peerDeliveredSeq = 0,
  });

  factory Conversation.fromJson(Json j) => Conversation(
    id: j['id'] as String,
    peer: UserCard.fromJson(asJson(j['peer'])),
    lastMessage: j['lastMessage'] == null
        ? null
        : Message.fromJson(asJson(j['lastMessage'])),
    lastMessageAt: _date(j['lastMessageAt'])!,
    unread: j['unread'] as int,
    archived: j['archived'] as bool,
    pinned: j['pinned'] as bool,
    mutedUntil: _date(j['mutedUntil']),
    disappearingSeconds: j['disappearingSeconds'] as int,
    peerReadSeq: j['peerReadSeq'] as int?,
    peerDeliveredSeq: j['peerDeliveredSeq'] as int,
  );

  final String id;
  final UserCard peer;
  final Message? lastMessage;
  final DateTime lastMessageAt;
  final int unread, disappearingSeconds, peerDeliveredSeq;
  final bool archived, pinned;
  final DateTime? mutedUntil;

  /// null when that person turned read receipts off.
  final int? peerReadSeq;

  bool get muted => mutedUntil != null && mutedUntil!.isAfter(DateTime.now());

  Conversation copyWith({
    UserCard? peer,
    Message? lastMessage,
    int? unread,
    int? peerReadSeq,
    int? peerDeliveredSeq,
    bool? archived,
  }) => Conversation(
    id: id,
    peer: peer ?? this.peer,
    lastMessage: lastMessage ?? this.lastMessage,
    lastMessageAt: lastMessage?.createdAt ?? lastMessageAt,
    unread: unread ?? this.unread,
    archived: archived ?? this.archived,
    pinned: pinned,
    mutedUntil: mutedUntil,
    disappearingSeconds: disappearingSeconds,
    peerReadSeq: peerReadSeq ?? this.peerReadSeq,
    peerDeliveredSeq: peerDeliveredSeq ?? this.peerDeliveredSeq,
  );

  Json toJson() => {
    'id': id,
    'peer': peer.toJson(),
    'lastMessage': lastMessage?.raw,
    'lastMessageAt': lastMessageAt.toUtc().toIso8601String(),
    'unread': unread,
    'archived': archived,
    'pinned': pinned,
    'mutedUntil': mutedUntil?.toUtc().toIso8601String(),
    'disappearingSeconds': disappearingSeconds,
    'peerReadSeq': peerReadSeq,
    'peerDeliveredSeq': peerDeliveredSeq,
  };
}

/// Order for the chat list: pinned first, then newest.
int compareConversations(Conversation a, Conversation b) {
  if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
  return b.lastMessageAt.compareTo(a.lastMessageAt);
}

/// How a person looks everywhere: equipped items, badges, VIP and level.
class Look {
  const Look({this.json = const {}});
  factory Look.fromJson(Json j) => Look(json: j);
  final Json json;

  Json? item(String slot) {
    final all = json['items'];
    final one = all is Map ? all[slot] : null;
    return one is Map ? asJson(one) : null;
  }

  /// The styled English name bought from the store, when one is worn.
  String? get styledName => item('name_style')?['text'] as String?;
  List<Json> get badges => mapList(json['badges'], (b) => b);
  String? get vip => json['vip'] as String?;
  int get level => json['level'] as int? ?? 1;

  /// The one thing shown beside the name: a pet, a badge, a status, the family or VIP. Null for nothing.
  Json? get mark => json['mark'] is Map ? asJson(json['mark']) : null;

  /// The family of this person: id, tag, emblem and colors.
  Json? get family => json['family'] == null ? null : asJson(json['family']);
}

/// A public room or a private group. They are separate on the server; only the shape is shared.
class Space {
  Space(this.kind, this.json);
  final String kind;
  final Json json;

  String get plural => kind == 'room' ? 'rooms' : 'groups';
  String get path => '/$plural/$id';
  bool get isRoom => kind == 'room';
  String get id => json['id'] as String;
  String get name => json['name'] as String;
  String get description => json['description'] as String? ?? '';
  String get rules => json['rules'] as String? ?? '';
  String get welcome => json['welcome'] as String? ?? '';
  String? get imageUrl => json['imageUrl'] as String?;
  String? get coverUrl => json['coverUrl'] as String?;

  /// A picture behind the whole room, chosen by its administrators.
  String? get backgroundUrl => json['backgroundUrl'] as String?;

  /// The room radio plays now.
  bool get radioOn => json['radio'] as bool? ?? false;

  /// A celebration going on now: {kind, name, byName, until}.
  Json? get party => json['party'] == null ? null : asJson(json['party']);
  String get joinMode => json['joinMode'] as String;
  int get memberCount => json['memberCount'] as int;

  /// People with the room open right now; a member who went out is not here.
  int get here => json['here'] as int? ?? 0;
  int get maxMembers => json['maxMembers'] as int;
  bool get locked => json['locked'] as bool;
  bool get readOnly => json['readOnly'] as bool;
  int get slowSeconds => json['slowSeconds'] as int;
  bool get blockLinks => json['blockLinks'] as bool;
  List<String> get blockedTypes => (json['blockedTypes'] as List).cast();
  Json get me => asJson(json['me']);
  bool get joined => me['state'] == 'active';
  String? get state => me['state'] as String?;
  String? get role => me['role'] as String?;
  int get unread => me['unread'] as int;
  bool get silent => me['silent'] as bool;
  DateTime? get mutedUntil => _date(me['mutedUntil']);

  /// I can act on people whose rank is lower than this.
  int get rank => me['rank'] as int? ?? 0;
  bool can(String action) => (me['can'] as List).contains(action);
  bool get staff => can('deleteMessages');
  bool get live => json['audioLive'] as bool? ?? false;
  bool get boosted => json['boostedUntil'] != null;

  /// Games running now, and a challenge with another room.
  int get playing => json['playing'] as int? ?? 0;
  bool get inBattle => json['battle'] as bool? ?? false;
  bool get featured => json['featured'] as bool? ?? false;
  bool get favorite => json['favorite'] as bool? ?? false;
  Json? get theme => json['theme'] == null ? null : asJson(json['theme']);
  String? get country => json['country'] as String?;

  /// Room looks from the store, shown in the list of rooms.
  Json? get frame => json['frame'] == null ? null : asJson(json['frame']);
  Json? get nameLook =>
      json['nameLook'] == null ? null : asJson(json['nameLook']);
  Json? get badge => json['badge'] == null ? null : asJson(json['badge']);
  String get creatorId => json['creatorId'] as String? ?? '';

  /// Closed with a password: only the creator enters without it.
  bool get hasPassword => json['hasPassword'] as bool? ?? false;
}

/// 'nameAr' or 'nameEn' of anything from the catalog.
String localName(Json j, bool arabic, [String field = 'name']) =>
    (j['$field${arabic ? 'Ar' : 'En'}'] ?? j['${field}En'] ?? '') as String;

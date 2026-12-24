import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:cryptography/dart.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'e2e.dart';
import 'local_chats.dart';
import 'models.dart';
import 'session.dart';
import 'store.dart';

/// What can be sent encrypted. Stickers, polls, contacts, gifts and invitations pass through the
/// server's own checks, so they stay as they were; documents too, because Android opens a file in
/// another app only from a public address.
const sealable = {'text', 'image', 'video', 'voice', 'audio'};

class NoPeerKey implements Exception {
  const NoPeerKey();
}

class _Keys {
  _Keys(this.current, this.byId, this.at);
  final String? current; // id
  final Map<String, String> byId; // id → public key
  final DateTime at;
  String? get currentKey => current == null ? null : byId[current];
}

typedef BackupInfo = ({DateTime at, int bytes, int parts, String upload});

/// The private-chat side of this account on this phone: its keys, the opened messages, the files,
/// and the backup.
class Vault {
  Vault(this.ref, this.account);
  final Ref ref;
  final String account;
  late final local = LocalChats(account);

  Api get _api => ref.read(apiProvider);
  Store get _store => ref.read(storeProvider);
  String get _seedsName => 'e2e_seeds:$account';
  String get _passwordName => 'e2e_backup:$account';

  /// key id → seed; the last one made is the one others encrypt to.
  final _mine = <String, List<int>>{};
  String _myId = '', _myPub = '';
  Future<void>? _ready;
  bool _registered = false;
  late String _files;

  final _keys = <String, _Keys>{};
  final _opened = <String, Json>{};
  final _peers = <String, String>{};
  final _downloading = <String>{};
  final _filesReady = StreamController<String>.broadcast();

  /// The id of a file that just arrived on the phone.
  Stream<String> get filesReady => _filesReady.stream;
  String get myKeyId => _myId;

  Future<void> ready() => _ready ??= _init().catchError((Object e) {
    _ready = null;
    throw e;
  });

  Future<List<List<int>>> _seeds() async {
    final saved = await _api.identity.secret(_seedsName);
    return saved == null
        ? <List<int>>[]
        : [for (final s in jsonDecode(saved) as List) E2e.unb64(s as String)];
  }

  Future<void> _saveSeeds(List<List<int>> seeds) => _api.identity.setSecret(
    _seedsName,
    jsonEncode([for (final s in seeds) E2e.b64(s)]),
  );

  Future<void> _init() async {
    _files = (await Directory(
      '${(await getApplicationSupportDirectory()).path}/e2e/$account',
    ).create(recursive: true)).path;
    var seeds = await _seeds();
    if (seeds.isEmpty) {
      seeds = [E2e.random(32)];
      await _saveSeeds(seeds);
    }
    await _learn(seeds);
  }

  Future<void> _learn(List<List<int>> seeds) async {
    for (final seed in seeds) {
      final pub = await E2e.publicOf(seed);
      final id = await E2e.idOf(pub);
      _mine[id] = seed;
      _myId = id;
      _myPub = pub;
    }
  }

  /// Tells the server which key to encrypt to. Done once per start, and again when it says so.
  Future<void> register({bool again = false}) async {
    await ready();
    if (_registered && !again) return;
    await _api.put('/e2e/key', {'key': _myPub});
    _registered = true;
  }

  /// Runs once a session starts: the key, then the history, what arrived while away, then the daily backup.
  Future<void> start() async {
    try {
      await register();
      await _moveHistory();
      await _catchUp();
      await autoBackup();
    } catch (_) {
      // Offline or the server is busy: the next start tries again.
    }
  }

  Future<_Keys> _keysOf(String userId, {bool fresh = false}) async {
    final known = _keys[userId];
    if (!fresh &&
        known != null &&
        DateTime.now().difference(known.at) < const Duration(minutes: 10)) {
      return known;
    }
    final j = asJson(await _api.get('/e2e/keys/$userId'));
    final keys = _Keys((j['current'] as Map?)?['id'] as String?, {
      ...?known?.byId,
      for (final k in (j['keys'] as List).map(asJson))
        k['id'] as String: k['key'] as String,
    }, DateTime.now());
    return _keys[userId] = keys;
  }

  void forgetKeys(String userId) => _keys.remove(userId);

  /// The other person of a private chat.
  Future<String> peerOf(String conversationId) async {
    final known = _peers[conversationId];
    if (known != null) return known;
    final c = asJson(await _api.get('/chats/$conversationId'));
    return _peers[conversationId] = asJson(c['peer'])['id'] as String;
  }

  void notePeer(String conversationId, String peerId) =>
      _peers[conversationId] = peerId;

  /// Whether a message to this person can be encrypted: their phone has a key.
  Future<bool> canSeal(String peerId) async {
    await register();
    return (await _keysOf(peerId)).current != null;
  }

  /// Encrypts for the other person and for me. Throws [NoPeerKey] for a phone with an older version.
  Future<Json> seal(String peerId, Json payload, {bool fresh = false}) async {
    await register();
    final peer = await _keysOf(peerId, fresh: fresh);
    final theirs = peer.currentKey;
    if (theirs == null) throw const NoPeerKey();
    final made = await E2e.seal(
      payload,
      mySeed: _mine[_myId]!,
      myId: _myId,
      readers: [theirs, _myPub],
    );
    _opened[_tag(made.sealed)] = {'p': payload, 'k': made.key};
    return made.sealed;
  }

  /// A message refused for an old key: learn the new keys before trying again.
  Future<void> keyChanged(Json? details) async {
    final who = details?['userId'] as String?;
    if (who == null || who == account) {
      await register(again: true);
    } else {
      forgetKeys(who);
    }
  }

  static String _tag(Json sealed) {
    final c = sealed['c'] as String;
    return c.length > 48 ? c.substring(c.length - 48) : c;
  }

  /// A private message as the server sent it, opened for the screen. Anything not encrypted comes back as it was.
  Future<Json> open(Json raw) async {
    final kept = raw['e2e'] is Map ? asJson(raw['e2e']) : null;
    // Kept unreadable on this phone: a restored backup may have brought its key since.
    final sealed = kept?['locked'] == true ? kept!['sealed'] : raw['sealed'];
    if ((raw['type'] != 'sealed' && kept?['locked'] != true) ||
        sealed is! Map) {
      return kept == null ? raw : withFiles(raw);
    }
    final s = asJson(sealed);
    final tag = _tag(s);
    var got = _opened[tag];
    if (got == null) {
      await ready(); // a phone that cannot read its own keys right now must not call messages unreadable
      try {
        got = await _openSealed(s, raw['senderId'] as String);
      } on ApiException {
        rethrow; // offline: try again later rather than call it unreadable
      } catch (_) {
        got = const {'locked': true};
      }
      if (_opened.length > 3000) _opened.clear();
      _opened[tag] = got;
    }
    return withFiles(_shape(raw, got, s));
  }

  Future<Json> _openSealed(Json s, String senderId) async {
    final mine = [
      for (final t in (s['to'] as List).map(asJson))
        if (_mine.containsKey(t['k'])) t['k'] as String,
    ];
    if (mine.isEmpty) return const {'locked': true};
    final senderKeyId = s['s'] as String;
    String? senderPub;
    if (senderId == account && _mine.containsKey(senderKeyId)) {
      senderPub = await E2e.publicOf(_mine[senderKeyId]!);
    } else {
      senderPub =
          (await _keysOf(senderId)).byId[senderKeyId] ??
          (await _keysOf(senderId, fresh: true)).byId[senderKeyId];
    }
    if (senderPub == null) return const {'locked': true};
    final key = await E2e.keyOf(
      s,
      mySeed: _mine[mine.first]!,
      myId: mine.first,
      senderPublic: senderPub,
    );
    if (key == null) return const {'locked': true};
    return {'p': await E2e.openWithKey(s, key), 'k': E2e.b64(key)};
  }

  Json _shape(Json raw, Json got, Json sealed) {
    if (got['locked'] == true) {
      return {
        ...raw,
        'type': 'text',
        'text': '',
        'sealed': null,
        'e2e': {'locked': true, 'sealed': sealed},
      };
    }
    final p = asJson(got['p']);
    final type = sealable.contains(p['type']) ? p['type'] as String : 'text';
    final pm = p['media'] is Map ? asJson(p['media']) : null;
    final server = raw['media'] is Map ? asJson(raw['media']) : null;
    return {
      ...raw,
      'type': type,
      'text': p['text'] is String ? p['text'] : '',
      'style': p['style'],
      'location': p['location'],
      'sealed': null,
      'media': null,
      'e2e': {
        'key': got['k'],
        if (pm != null)
          'file': {
            ...pm,
            'id': server?['id'] ?? raw['id'],
            'src': server?['url'],
          },
      },
    };
  }

  String _pathOf(String fileId) => '$_files/$fileId';

  /// Points the message to its file on this phone, and fetches the file when it is not here yet.
  Json withFiles(Json shaped) {
    final e2e = shaped['e2e'] is Map ? asJson(shaped['e2e']) : null;
    final f = e2e?['file'] is Map ? asJson(e2e!['file']) : null;
    if (f == null || shaped['deleted'] == true) return shaped;
    final id = f['id'] as String;
    final path = _pathOf(id);
    final here = File(path).existsSync();
    final seenOnce = shaped['viewOnce'] == true && shaped['viewed'] == true;
    if (!here &&
        !seenOnce &&
        f['src'] is String &&
        (f['src'] as String).isNotEmpty) {
      _fetch(id, f['src'] as String, f['k'] as String, f['n'] as String);
    }
    return {
      ...shaped,
      'media': {
        'id': id,
        'kind': switch (shaped['type']) {
          'image' => 'image',
          'video' => 'video',
          _ => 'audio',
        },
        'url': here ? path : '',
        'thumbUrl': null,
        'name': f['name'],
        'mime': f['mime'],
        'bytes': f['bytes'],
        'width': f['width'],
        'height': f['height'],
        'duration': f['duration'],
      },
    };
  }

  void _fetch(String id, String src, String key, String nonce) {
    if (!_downloading.add(id)) return;
    () async {
      try {
        final got = await Dio().get<List<int>>(
          src,
          options: Options(responseType: ResponseType.bytes),
        );
        final data = got.data ?? const <int>[];
        final plain = await _unlockFileOff(data, key, nonce);
        final tmp = File('${_pathOf(id)}.part');
        await tmp.writeAsBytes(plain, flush: true);
        await tmp.rename(_pathOf(id));
        _filesReady.add(id);
      } catch (_) {
        // Tried again the next time the message is shown.
      } finally {
        _downloading.remove(id);
      }
    }();
  }

  /// Encrypts a file for upload. Returns the encrypted copy and what the other phone needs to open it.
  Future<({File file, Json info})> lockFile(File source) async {
    final bytes = await source.readAsBytes();
    final locked = await _lockFileOff(bytes);
    final out = File(
      '${(await getTemporaryDirectory()).path}/${E2e.b64(E2e.random(9))}.bin',
    );
    await out.writeAsBytes(locked.data, flush: true);
    return (
      file: out,
      info: <String, dynamic>{
        'k': locked.key,
        'n': locked.nonce,
        'bytes': bytes.length,
        'name': source.uri.pathSegments.last,
      },
    );
  }

  /// My own photo stays on my phone under the id of the file the server keeps.
  Future<void> keepMine(String fileId, String localPath) async {
    await ready();
    try {
      await File(localPath).copy(_pathOf(fileId));
      _filesReady.add(fileId);
    } on FileSystemException {
      // The picture was removed from the gallery meanwhile.
    }
  }

  /// A view-once picture, after it was looked at.
  Future<void> forgetFile(String fileId) async {
    await ready();
    final f = File(_pathOf(fileId));
    if (await f.exists()) await f.delete();
  }

  /// Writes messages to the phone and remembers how far each chat got.
  Future<void> keep(String chat, List<Json> messages) async {
    if (messages.isEmpty) return;
    await local.put(chat, messages);
    final seqs = _seqs;
    final top = messages.fold<int>(0, (n, m) {
      final seq = m['seq'] as int? ?? 0;
      return seq > n ? seq : n;
    });
    if (top > (seqs[chat] ?? 0)) {
      seqs[chat] = top;
      await _store.write('seqs:$account', seqs);
    }
  }

  Map<String, int> get _seqs => {
    for (final e
        in (_store.read<Map<String, dynamic>>('seqs:$account') ?? const {})
            .entries)
      e.key: e.value as int,
  };

  /// Messages that came while the app was closed reach the phone even in chats that are not opened,
  /// so nothing is lost when the server lets them go.
  Future<void> _catchUp() async {
    String? cursor;
    final chats = <String>[];
    do {
      final page = asJson(
        await _api.get(
          '/chats',
          query: {'limit': 50, if (cursor != null) 'cursor': cursor},
        ),
      );
      for (final c in (page['items'] as List).map(asJson)) {
        final last = c['lastMessage'];
        final seq = last is Map ? last['seq'] as int? ?? 0 : 0;
        if (seq > (_seqs[c['id']] ?? 0)) chats.add(c['id'] as String);
      }
      cursor = page['nextCursor'] as String?;
    } while (cursor != null);
    for (final id in chats) {
      while (true) {
        final page = asJson(
          await _api.get(
            '/chats/$id/messages',
            query: {'limit': 100, 'after': _seqs[id] ?? 0},
          ),
        );
        final items = (page['items'] as List).map(asJson).toList();
        if (items.isEmpty) break;
        await keep(id, [for (final m in items) await open(m)]);
        if (page['hasMore'] != true) break;
      }
    }
  }

  // ---------- Moving the history to the phone ----------

  /// Once per account: every private message still on the server is copied to the phone.
  Future<void> _moveHistory() async {
    final flag = 'historyMoved:$account';
    if (_store.read<bool>(flag) == true) return;
    final ids = <String>{};
    for (final view in ['all', 'archived']) {
      String? cursor;
      do {
        final page = asJson(
          await _api.get(
            '/chats',
            query: {
              'view': view,
              'limit': 50,
              if (cursor != null) 'cursor': cursor,
            },
          ),
        );
        for (final c in (page['items'] as List).map(asJson)) {
          ids.add(c['id'] as String);
        }
        cursor = page['nextCursor'] as String?;
      } while (cursor != null);
    }
    for (final id in ids) {
      int? before;
      while (true) {
        final page = asJson(
          await _api.get(
            '/chats/$id/messages',
            query: {'limit': 100, if (before != null) 'before': before},
          ),
        );
        final items = (page['items'] as List).map(asJson).toList();
        if (items.isEmpty) break;
        final opened = <Json>[];
        for (final m in items) {
          opened.add(await open(m));
        }
        await keep(id, opened);
        if (page['hasMore'] != true) break;
        before = items.last['seq'] as int;
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    }
    await _store.write(flag, true);
  }

  // ---------- Backup ----------

  Future<bool> get hasPassword async =>
      await _api.identity.secret(_passwordName) != null;

  bool get autoOn => _store.read<bool>('backupAuto:$account') ?? true;
  Future<void> setAuto(bool on) => _store.write('backupAuto:$account', on);
  DateTime? get lastBackup {
    final at = _store.read<String>('backupAt:$account');
    return at == null ? null : DateTime.tryParse(at);
  }

  Future<BackupInfo?> serverBackup() async {
    final j = await _api.get('/e2e/backup');
    if (j == null) return null;
    final b = asJson(j);
    return (
      at: DateTime.parse(b['at'] as String),
      bytes: b['bytes'] as int,
      parts: b['parts'] as int,
      upload: b['upload'] as String,
    );
  }

  /// Saves everything to the server, encrypted with the password. The first time, the password is
  /// given here; after that the phone keeps it for the daily backup.
  Future<void> backupNow({String? password}) async {
    await ready();
    final pw = password ?? await _api.identity.secret(_passwordName);
    if (pw == null) throw const FormatException('no password');
    final data = {
      'v': 1,
      'account': account,
      'seeds': [for (final s in _mine.values) E2e.b64(s)],
      'chats': await local.exportAll(),
      'at': DateTime.now().toUtc().toIso8601String(),
    };
    final plain = gzip.encode(utf8.encode(jsonEncode(data)));
    final locked = await _lockBackupOff(plain, pw);
    final upload = E2e.b64(E2e.random(15));
    const size = 180 * 1024;
    var n = 0;
    for (var at = 0; at < locked.length; at += size, n++) {
      final end = at + size > locked.length ? locked.length : at + size;
      await _api.put('/e2e/backup/parts/$n', {
        'upload': upload,
        'data': E2e.b64(locked.sublist(at, end)),
      });
    }
    final hash = await DartSha256().hash(locked);
    await _api.post('/e2e/backup/commit', {
      'upload': upload,
      'parts': n,
      'sha256': [
        for (final b in hash.bytes) b.toRadixString(16).padLeft(2, '0'),
      ].join(),
    });
    if (password != null)
      await _api.identity.setSecret(_passwordName, password);
    await _store.write('backupAt:$account', DateTime.now().toIso8601String());
  }

  /// Once a day, if a password was set and the backup is on.
  Future<void> autoBackup() async {
    final last = lastBackup;
    if (!autoOn || !await hasPassword) return;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(hours: 20)) {
      return;
    }
    await backupNow();
  }

  /// Brings back the messages and the old keys. Throws [WrongPassword] for a wrong password.
  Future<int> restore(String password) async {
    await ready();
    final info = await serverBackup();
    if (info == null) return 0;
    final all = <int>[];
    for (var n = 0; n < info.parts; n++) {
      final part = asJson(await _api.get('/e2e/backup/parts/$n'));
      all.addAll(E2e.unb64(part['data'] as String));
    }
    final List<int> plain;
    try {
      plain = await _unlockBackupOff(all, password);
    } catch (_) {
      throw const WrongPassword();
    }
    final data = asJson(jsonDecode(utf8.decode(gzip.decode(plain))));
    // The key of this phone stays the current one; the old ones open the old messages.
    final old = [for (final s in data['seeds'] as List) E2e.unb64(s as String)];
    final current = _mine[_myId]!;
    final seeds = [
      ...old.where((s) => E2e.b64(s) != E2e.b64(current)),
      current,
    ];
    await _saveSeeds(seeds);
    _mine.clear();
    await _learn(seeds);
    final chats = asJson(data['chats']);
    await local.importAll(chats);
    await _api.identity.setSecret(_passwordName, password);
    _opened.clear();
    await _askedRestore();
    return chats.values.fold<int>(0, (n, l) => n + (l as List).length);
  }

  Future<void> deleteBackup() async {
    await _api.delete('/e2e/backup');
    await _api.identity.setSecret(_passwordName, null);
    await _store.write('backupAt:$account', null);
  }

  // Kept with the keys, not with the other settings: signing out and in again does not ask again.
  String get _askedName => 'e2e_restore_asked:$account';
  Future<void> _askedRestore() => _api.identity.setSecret(_askedName, '1');

  /// Whether to offer the backup on this phone: there is one, and it was not brought back or declined.
  Future<BackupInfo?> offerRestore() async {
    if (await _api.identity.secret(_askedName) != null) return null;
    final info = await serverBackup();
    if (info == null) await _askedRestore();
    return info;
  }

  Future<void> declineRestore() => _askedRestore();

  /// The account was deleted: its keys, messages and files leave this phone too.
  Future<void> wipe() async {
    for (final name in [_seedsName, _passwordName, _askedName]) {
      await _api.identity.setSecret(name, null);
    }
    try {
      await (await local.dir()).delete(recursive: true);
      final base = (await getApplicationSupportDirectory()).path;
      await Directory('$base/e2e/$account').delete(recursive: true);
    } on FileSystemException {
      // Nothing was kept.
    }
  }
}

// Heavy work runs on another thread so the screen does not stop. These are top-level functions on
// purpose: a closure made inside a method could carry the whole Vault with it, which cannot be sent.
Future<List<int>> _unlockFileOff(List<int> data, String key, String nonce) =>
    Isolate.run(() => E2e.unlockFile(data, key: key, nonce: nonce));
Future<({List<int> data, String key, String nonce})> _lockFileOff(
  List<int> bytes,
) => Isolate.run(() => E2e.lockFile(bytes));
Future<List<int>> _lockBackupOff(List<int> data, String password) =>
    Isolate.run(() => E2e.lockBackup(data, password));
Future<List<int>> _unlockBackupOff(List<int> data, String password) =>
    Isolate.run(() => E2e.unlockBackup(data, password));

class WrongPassword implements Exception {
  const WrongPassword();
}

final vaultProvider = Provider<Vault>(
  (ref) => Vault(ref, ref.watch(myIdProvider)),
);

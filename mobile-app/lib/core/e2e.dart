import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/dart.dart';
import 'package:cryptography/cryptography.dart';

/// Encryption of private chats, on the phone. The server gets only what it cannot read.
///
/// Version 1:
/// - each phone has an X25519 key; the server keeps the public halves;
/// - a message is AES-256-GCM with a fresh key `K`, the sender's key id as extra data;
/// - `K` is wrapped for each reader with HKDF-SHA256 over two X25519 results: a one-time key with
///   the reader's key, and the sender's own key with the reader's key (this proves who sent it);
/// - files are AES-256-GCM with a key of their own, given inside the message.
///
/// Everything uses the pure Dart code of the `cryptography` package, so it runs the same on every
/// phone; backend/tests/e2e-proto.js is the same thing written with Node's crypto, and the tests check
/// both against each other.
class E2e {
  E2e._();

  static final _x = DartX25519();
  static final _gcm = DartAesGcm.with256bits();
  static final _hkdf = DartHkdf(hmac: DartHmac.sha256(), outputLength: 32);
  static final _rand = Random.secure();

  static List<int> random(int n) =>
      List<int>.generate(n, (_) => _rand.nextInt(256));
  static String b64(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');
  static Uint8List unb64(String s) =>
      base64Url.decode(s.padRight((s.length + 3) ~/ 4 * 4, '='));

  static Future<SimpleKeyPair> keys(List<int> seed) =>
      _x.newKeyPairFromSeed(seed);

  static Future<String> publicOf(List<int> seed) async =>
      b64((await (await keys(seed)).extractPublicKey()).bytes);

  /// Short name of a public key: the first 16 letters of its SHA-256.
  static Future<String> idOf(String publicKey) async =>
      b64((await DartSha256().hash(unb64(publicKey))).bytes).substring(0, 16);

  static SimplePublicKey _pub(String b) =>
      SimplePublicKey(unb64(b), type: KeyPairType.x25519);

  static Future<List<int>> _dh(SimpleKeyPair mine, String theirs) async =>
      (await _x.sharedSecretKey(
        keyPair: mine,
        remotePublicKey: _pub(theirs),
      )).extractBytes();

  static Future<SecretKey> _wrapKey(
    List<int> s1,
    List<int> s2,
    String eph,
    String sender,
    String reader,
  ) => _hkdf.deriveKey(
    secretKey: SecretKey([...s1, ...s2]),
    nonce: unb64(eph),
    info: utf8.encode('samar-e2e-v1|$sender|$reader'),
  );

  static List<int> _aad(String sender) => utf8.encode('samar1|$sender');

  static Future<List<int>> _lock(
    List<int> key,
    List<int> nonce,
    List<int> data, [
    List<int> aad = const [],
  ]) async {
    final box = await _gcm.encrypt(
      data,
      secretKey: SecretKey(key),
      nonce: nonce,
      aad: aad,
    );
    return [...box.cipherText, ...box.mac.bytes];
  }

  static Future<List<int>> _unlock(
    List<int> key,
    List<int> nonce,
    List<int> all, [
    List<int> aad = const [],
  ]) {
    if (all.length < 16) throw const FormatException('too short');
    return _gcm.decrypt(
      SecretBox(
        all.sublist(0, all.length - 16),
        nonce: nonce,
        mac: Mac(all.sublist(all.length - 16)),
      ),
      secretKey: SecretKey(key),
      aad: aad,
    );
  }

  /// Encrypts `payload` for `readers` (public keys; include your own to read it back later).
  /// Returns the sealed message and its key; the key alone opens it, for a report.
  static Future<({Map<String, dynamic> sealed, String key})> seal(
    Map<String, dynamic> payload, {
    required List<int> mySeed,
    required String myId,
    required List<String> readers,
  }) async {
    final key = random(32), n = random(12);
    final c = await _lock(key, n, utf8.encode(jsonEncode(payload)), _aad(myId));
    final me = await keys(mySeed);
    final eph = await _x.newKeyPair();
    final ephPub = b64((await eph.extractPublicKey()).bytes);
    final to = <Map<String, dynamic>>[];
    for (final reader in readers.toSet()) {
      final readerId = await idOf(reader);
      final wk = await _wrapKey(
        await _dh(eph, reader),
        await _dh(me, reader),
        ephPub,
        myId,
        readerId,
      );
      final wn = random(12);
      to.add({
        'k': readerId,
        'n': b64(wn),
        'w': b64(await _lock(await wk.extractBytes(), wn, key)),
      });
    }
    return (
      sealed: {
        'v': 1,
        's': myId,
        'e': ephPub,
        'n': b64(n),
        'c': b64(c),
        'to': to,
      },
      key: b64(key),
    );
  }

  /// The key of a sealed message, if it was made for `myId`. Throws when it was changed on the way.
  static Future<List<int>?> keyOf(
    Map<String, dynamic> sealed, {
    required List<int> mySeed,
    required String myId,
    required String senderPublic,
  }) async {
    final entry = (sealed['to'] as List)
        .cast<Map<String, dynamic>>()
        .where((t) => t['k'] == myId)
        .firstOrNull;
    if (entry == null) return null;
    final me = await keys(mySeed);
    final eph = sealed['e'] as String;
    final wk = await _wrapKey(
      await _dh(me, eph),
      await _dh(me, senderPublic),
      eph,
      sealed['s'] as String,
      myId,
    );
    return _unlock(
      await wk.extractBytes(),
      unb64(entry['n'] as String),
      unb64(entry['w'] as String),
    );
  }

  static Future<Map<String, dynamic>> openWithKey(
    Map<String, dynamic> sealed,
    List<int> key,
  ) async {
    final plain = await _unlock(
      key,
      unb64(sealed['n'] as String),
      unb64(sealed['c'] as String),
      _aad(sealed['s'] as String),
    );
    return jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
  }

  /// A file: its own key and nonce go inside the message that points to it.
  static Future<({List<int> data, String key, String nonce})> lockFile(
    List<int> bytes,
  ) async {
    final key = random(32), n = random(12);
    return (data: await _lock(key, n, bytes), key: b64(key), nonce: b64(n));
  }

  static Future<List<int>> unlockFile(
    List<int> data, {
    required String key,
    required String nonce,
  }) => _unlock(unb64(key), unb64(nonce), data);

  // ---------- Backup ----------

  /// Argon2id as OWASP suggests for passwords: 19 MiB, 2 rounds.
  static Future<List<int>> passwordKey(String password, List<int> salt) async {
    final algorithm = DartArgon2id(
      parallelism: 1,
      memory: 19 * 1024,
      iterations: 2,
      hashLength: 32,
    );
    final key = await algorithm.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
    return key.extractBytes();
  }

  /// `SAMARB1` + salt (16) + nonce (12) + AES-GCM of the gzip-free JSON bytes.
  static Future<List<int>> lockBackup(List<int> data, String password) async {
    final salt = random(16), n = random(12);
    final key = await passwordKey(password, salt);
    return [
      ...utf8.encode('SAMARB1'),
      ...salt,
      ...n,
      ...await _lock(key, n, data, utf8.encode('SAMARB1')),
    ];
  }

  /// Throws [SecretBoxAuthenticationError] for a wrong password.
  static Future<List<int>> unlockBackup(List<int> all, String password) async {
    if (all.length < 7 + 16 + 12 + 16 ||
        utf8.decode(all.sublist(0, 7), allowMalformed: true) != 'SAMARB1') {
      throw const FormatException('not a backup');
    }
    final salt = all.sublist(7, 23), n = all.sublist(23, 35);
    final key = await passwordKey(password, salt);
    return _unlock(key, n, all.sublist(35), utf8.encode('SAMARB1'));
  }
}

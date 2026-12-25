import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'session.dart';

/// Locked chats, like WhatsApp: they leave the list, the badge and the search, and come back only
/// after the secret code, typed in the search box or at the chat's door.
/// Everything stays on this phone: the server never learns which chats are locked or the code.
class ChatLockState {
  const ChatLockState({
    this.ids = const {},
    this.hasCode = false,
    this.open = false,
  });
  final Set<String> ids;
  final bool hasCode;

  /// The code was typed since the app came to the front.
  final bool open;

  bool locked(String id) => ids.contains(id);

  /// Hidden right now: locked, and the code not typed yet.
  bool hides(String id) => !open && ids.contains(id);

  ChatLockState copyWith({Set<String>? ids, bool? hasCode, bool? open}) =>
      ChatLockState(
        ids: ids ?? this.ids,
        hasCode: hasCode ?? this.hasCode,
        open: open ?? this.open,
      );
}

final chatLockProvider = NotifierProvider<ChatLock, ChatLockState>(
  ChatLock.new,
);

class ChatLock extends Notifier<ChatLockState> {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  String? _salt, _hash;
  String _owner = '';
  AppLifecycleListener? _life;

  String get _key => 'chatlock:$_owner';

  @override
  ChatLockState build() {
    _owner = ref.watch(myIdProvider);
    // Back to locked when the app leaves the screen.
    _life ??= AppLifecycleListener(onHide: lockNow, onPause: lockNow);
    ref.onDispose(() {
      _life?.dispose();
      _life = null;
    });
    _salt = _hash = null;
    if (_owner.isNotEmpty) _load();
    return const ChatLockState();
  }

  Future<void> _load() async {
    final owner = _owner;
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null || owner != _owner) return;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      _salt = j['salt'] as String?;
      _hash = j['hash'] as String?;
      state = state.copyWith(
        ids: {...(j['ids'] as List? ?? const []).cast<String>()},
        hasCode: _hash != null,
      );
    } catch (_) {}
  }

  Future<void> _save() => _storage.write(
    key: _key,
    value: jsonEncode({
      'ids': state.ids.toList(),
      'salt': _salt,
      'hash': _hash,
    }),
  );

  static Future<String> _derive(String code, String salt) =>
      Isolate.run(() async {
        final key =
            await Pbkdf2(
              macAlgorithm: Hmac.sha256(),
              iterations: 20000,
              bits: 256,
            ).deriveKey(
              secretKey: SecretKey(utf8.encode(code)),
              nonce: base64Decode(salt),
            );
        return base64Encode(await key.extractBytes());
      });

  /// True when [code] is the secret code. Typing it opens the locked chats until the app leaves the screen.
  Future<bool> tryCode(String code) async {
    if (_hash == null || _salt == null || code.length < 4) return false;
    final ok = await _derive(code, _salt!) == _hash;
    if (ok) state = state.copyWith(open: true);
    return ok;
  }

  Future<void> setCode(String code) async {
    final rnd = Random.secure();
    _salt = base64Encode(List.generate(16, (_) => rnd.nextInt(256)));
    _hash = await _derive(code, _salt!);
    state = state.copyWith(hasCode: true, open: true);
    await _save();
  }

  Future<void> lock(String id) async {
    state = state.copyWith(ids: {...state.ids, id});
    await _save();
  }

  Future<void> unlock(String id) async {
    state = state.copyWith(ids: {...state.ids}..remove(id));
    await _save();
  }

  void lockNow() {
    if (state.open) state = state.copyWith(open: false);
  }

  /// The code is forgotten: the locked chats were already removed, now the code goes too.
  Future<void> forget() async {
    _salt = _hash = null;
    state = const ChatLockState();
    await _storage.delete(key: _key);
  }
}

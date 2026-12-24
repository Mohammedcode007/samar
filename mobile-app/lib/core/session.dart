import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'models.dart';
import 'push.dart';
import 'socket.dart';
import 'store.dart';
import 'vault.dart';

sealed class Session {
  const Session();
}

class SessionLoading extends Session {
  const SessionLoading();
}

class SignedOut extends Session {
  const SignedOut({this.reason, this.canReturn = false});
  final String? reason;

  /// This phone still holds an account key, so one tap signs in again.
  final bool canReturn;
}

class SignedIn extends Session {
  const SignedIn(this.me);
  final Me me;
}

class SessionController extends Notifier<Session> {
  Api get _api => ref.read(apiProvider);
  Store get _store => ref.read(storeProvider);

  @override
  Session build() {
    final sub = _api.sessionEnded.listen((e) => _end(e.message));
    ref.onDispose(sub.cancel);
    // The team changed something on this account: read it again.
    final live = ref.read(socketProvider).events.listen((e) async {
      if (e.name != 'account:update' || state is! SignedIn) return;
      try {
        _enter(Me(asJson(await _api.get('/users/me'))));
      } on ApiException {
        // The next start reads it.
      }
    });
    ref.onDispose(live.cancel);
    Future.microtask(_restore);
    return const SessionLoading();
  }

  Future<void> _restore() async {
    if (!await _api.identity.hasAccount) {
      state = const SignedOut();
      return;
    }
    if (_store.read<bool>('loggedOut') == true) {
      state = const SignedOut(canReturn: true);
      return;
    }
    // Open at once from the saved copy; the network may be slow or absent.
    final saved = _store.read<Map<String, dynamic>>('me');
    if (saved != null) _enter(Me(saved));
    try {
      _enter(Me(asJson(await _api.get('/users/me'))));
    } on ApiException catch (e) {
      if (state is SessionLoading) {
        state = SignedOut(reason: e.message, canReturn: true);
      }
    }
  }

  void _enter(Me me) {
    final first = state is! SignedIn;
    state = SignedIn(me);
    _store.write('me', me.json);
    _store.write('loggedOut', null);
    if (first) {
      ref.read(socketProvider).start();
      startPush(_api);
    }
  }

  void update(Object? json) => _enter(Me(asJson(json)));

  Future<void> register(
    String username,
    String password,
    String name, [
    String invite = '',
  ]) async => _enter(await _api.register(username, password, name, invite));
  Future<void> login(String username, String password) async =>
      _enter(await _api.login(username, password));
  Future<void> resume() async => _enter(await _api.deviceLogin());
  Future<void> recover(String account, String code, String password) async =>
      _enter(await _api.recover(account, code, password));

  void _end(String? reason) {
    if (state is SignedOut) return;
    final now = state;
    if (now is SignedIn && now.me.hasPassword) {
      _forgetAccount(reason); // back to the username and password
      return;
    }
    ref.read(socketProvider).stop();
    _api.forget();
    _api.identity.saveRefreshToken(null);
    state = SignedOut(reason: reason, canReturn: true);
  }

  /// The next person on this phone needs a username and a password.
  Future<void> logout() async {
    try {
      await _api.post('/auth/logout');
    } on ApiException catch (e) {
      // Signing out must work offline too. The key is erased here, so the session cannot be used.
      if (e.code == 'PASSWORD_REQUIRED') rethrow;
    }
    await _forgetAccount();
  }

  Future<void> deleteAccount() async {
    await _api.delete('/users/me', {'confirm': 'DELETE'});
    try {
      await ref.read(vaultProvider).wipe();
    } catch (_) {
      // The account is gone either way.
    }
    await _forgetAccount();
  }

  /// From the welcome screen: start over with a new key.
  Future<void> _forgetAccount([String? reason]) async {
    ref.read(socketProvider).stop();
    _api.forget();
    await _api.identity.destroy();
    await _store.clearAccount();
    state = SignedOut(reason: reason);
  }

  Future<void> forgetAccount() => _forgetAccount();
}

final sessionProvider = NotifierProvider<SessionController, Session>(
  SessionController.new,
);

/// The signed-in account. Read only below the signed-in part of the app.
final meProvider = Provider<Me?>((ref) {
  final s = ref.watch(sessionProvider);
  return s is SignedIn ? s.me : null;
});

/// Changes only when the account changes, not on every profile edit.
final myIdProvider = Provider<String>(
  (ref) => ref.watch(meProvider.select((m) => m?.id)) ?? '',
);

/// My own equipped items and badges, as others see them.
final meLookProvider = Provider<Look>((ref) {
  final id = ref.watch(myIdProvider);
  if (id.isEmpty) return const Look();
  return ref.watch(_myCardProvider(id)).valueOrNull?.look ?? const Look();
});
final _myCardProvider = FutureProvider.family<UserCard, String>(
  (ref, id) async =>
      UserCard.fromJson(asJson(await ref.read(apiProvider).get('/users/$id'))),
);

/// My own card as others see it: name, picture and look. Null until it has come once.
final myCardProvider = Provider<UserCard?>((ref) {
  final id = ref.watch(myIdProvider);
  return id.isEmpty ? null : ref.watch(_myCardProvider(id)).valueOrNull;
});

/// Call after wearing or removing an item.
void refreshMyLook(WidgetRef ref) =>
    ref.invalidate(_myCardProvider(ref.read(myIdProvider)));

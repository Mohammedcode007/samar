import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'models.dart';
import 'store.dart';

/// flutter run --dart-define=API_URL=https://api.example.com
/// On Android `adb reverse tcp:4000 tcp:4000` sends this address to the computer.
const apiUrl = String.fromEnvironment(
  'API_URL',
  defaultValue: 'http://127.0.0.1:4000',
);

class ApiException implements Exception {
  const ApiException(this.code, this.message, {this.status, this.details});
  final String code, message;

  /// null when the server was not reached.
  final int? status;
  final Json? details;
  bool get offline => status == null;

  /// The account itself cannot continue; retrying will not help.
  bool get endsSession => const {
    'ACCOUNT_BANNED',
    'ACCOUNT_SUSPENDED',
    'INVALID_CREDENTIALS',
  }.contains(code);

  @override
  String toString() => message;
}

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
String newClientId() {
  final r = Random.secure();
  return _b64(List.generate(18, (_) => r.nextInt(256)));
}

/// The device identity: an Ed25519 key made on the phone. Only its public half is ever sent.
class Identity {
  Identity(this._storage);
  final FlutterSecureStorage _storage;
  static const _seedKey = 'device_seed', _refreshKey = 'refresh_token';
  static const _accountKey = 'has_account';
  final _algorithm = Ed25519();
  SimpleKeyPair? _pair;

  /// A key is made before the server accepts a name, so the key alone does not mean an account.
  Future<bool> get hasAccount async =>
      await _storage.read(key: _accountKey) != null;
  Future<void> markAccount() => _storage.write(key: _accountKey, value: '1');

  Future<SimpleKeyPair> _keys() async {
    if (_pair != null) return _pair!;
    final saved = await _storage.read(key: _seedKey);
    final List<int> seed;
    if (saved != null) {
      seed = base64Url.decode(saved);
    } else {
      final r = Random.secure();
      seed = List.generate(32, (_) => r.nextInt(256));
      await _storage.write(key: _seedKey, value: base64Url.encode(seed));
    }
    return _pair = await _algorithm.newKeyPairFromSeed(seed);
  }

  Future<String> publicKey() async =>
      _b64((await (await _keys()).extractPublicKey()).bytes);

  Future<String> sign(String message) async => _b64(
    (await _algorithm.sign(utf8.encode(message), keyPair: await _keys())).bytes,
  );

  Future<Json> device() async => {
    'publicKey': await publicKey(),
    'platform': Platform.isIOS ? 'ios' : 'android',
    'name': Platform.isIOS ? 'iPhone' : 'Android',
  };

  /// Other secrets of this phone, such as the keys of private chats.
  Future<String?> secret(String name) => _storage.read(key: name);
  Future<void> setSecret(String name, String? value) => value == null
      ? _storage.delete(key: name)
      : _storage.write(key: name, value: value);

  Future<String?> refreshToken() => _storage.read(key: _refreshKey);
  Future<void> saveRefreshToken(String? token) => token == null
      ? _storage.delete(key: _refreshKey)
      : _storage.write(key: _refreshKey, value: token);

  /// Forgets this account on this phone for good.
  Future<void> destroy() async {
    _pair = null;
    await _storage.delete(key: _accountKey);
    await _storage.delete(key: _seedKey);
    await _storage.delete(key: _refreshKey);
  }
}

class Api {
  Api(this.identity, {Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: '$apiUrl/api/v1',
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 20),
              validateStatus: (_) => true,
            ),
          );

  final Identity identity;
  final Dio _dio;
  String lang = 'ar';

  /// The open socket, when there is one. It carries every call; HTTP is the spare road.
  Future<dynamic>? Function(
    String method,
    String path,
    Json? query,
    Object? body,
  )?
  live;

  /// The last answer of each page, so a screen seen before opens at once and then refreshes.
  final _seen = <String, dynamic>{};
  static String _page(String path, Json? query) => '$path${query ?? const {}}';
  dynamic seen(String path, [Json? query]) => _seen[_page(path, query)];

  /// When each page came from the server in this run of the app.
  final _seenAt = <String, DateTime>{};

  /// Came from the server a moment ago: no need to ask again.
  bool isFresh(String path, [Json? query]) {
    final at = _seenAt[_page(path, query)];
    return at != null && DateTime.now().difference(at).inSeconds < 5;
  }

  /// Told after each new answer, so the pages can be kept on the phone and open at once after a restart.
  void Function(Map<String, dynamic> pages)? onSeen;

  /// The pages kept on the phone from last time.
  void restoreSeen(Object? pages) {
    if (pages is! Map) return;
    for (final e in pages.entries) {
      _seen.putIfAbsent('${e.key}', () => e.value);
    }
  }

  String? _access;
  DateTime _expires = DateTime(0);
  Future<void>? _renewing;

  /// After signing out, a late background request must not quietly sign in again.
  bool _closed = false;

  final _tokens = StreamController<String>.broadcast();
  final _ended = StreamController<ApiException>.broadcast();

  /// A new access token each time it changes; the socket uses it to stay connected.
  Stream<String> get tokens => _tokens.stream;

  /// The account was signed out by the server: banned, suspended or no longer trusted.
  Stream<ApiException> get sessionEnded => _ended.stream;

  Future<dynamic> get(String path, {Json? query}) =>
      call('GET', path, query: query);
  Future<dynamic> post(String path, [Object? body]) =>
      call('POST', path, body: body);
  Future<dynamic> put(String path, [Object? body]) =>
      call('PUT', path, body: body);
  Future<dynamic> patch(String path, Object body) =>
      call('PATCH', path, body: body);
  Future<dynamic> delete(String path, [Object? body]) =>
      call('DELETE', path, body: body);

  Future<dynamic> call(
    String method,
    String path, {
    Object? body,
    Json? query,
  }) async {
    final answer = await _call(method, path, body: body, query: query);
    if (method == 'GET') {
      final key = _page(path, query);
      _seen.remove(key); // moves it to the end, so the oldest leaves first
      _seen[key] = answer;
      _seenAt[key] = DateTime.now();
      if (_seen.length > 80) _seen.remove(_seen.keys.first);
      onSeen?.call(_seen);
    }
    return answer;
  }

  Future<dynamic> _call(
    String method,
    String path, {
    Object? body,
    Json? query,
  }) async {
    final sent = live?.call(method, path, query, body);
    if (sent != null) {
      try {
        return await sent;
      } on ApiException catch (e) {
        if (e.code == 'ACCOUNT_BANNED' || e.code == 'ACCOUNT_SUSPENDED') {
          _ended.add(e);
        }
        // Reading twice is harmless. A change whose answer was lost may have happened, so it is not repeated.
        final again = method == 'GET' && e.offline;
        if (!again && e.status != 401) rethrow;
      }
    }
    final token = await accessToken();
    try {
      return await _send(method, path, body: body, query: query, token: token);
    } on ApiException catch (e) {
      if (e.code == 'ACCOUNT_BANNED' || e.code == 'ACCOUNT_SUSPENDED') {
        _ended.add(e);
      }
      if (e.status != 401) rethrow;
      // Another request may have renewed it while this one was on its way.
      if (_access == token) _access = null;
      return _send(
        method,
        path,
        body: body,
        query: query,
        token: await accessToken(),
      );
    }
  }

  Future<dynamic> _send(
    String method,
    String path, {
    Object? body,
    Json? query,
    String? token,
  }) async {
    final Response<dynamic> res;
    try {
      res = await _dio.request<dynamic>(
        path,
        data: body,
        queryParameters: query,
        options: Options(
          method: method,
          headers: {
            'Accept-Language': lang,
            if (token != null) 'Authorization': 'Bearer $token',
          },
        ),
      );
    } on DioException catch (e) {
      // A test build says which address it was built with and why it failed. People see neither.
      if (kDebugMode) {
        debugPrint('SAMAR cannot reach $apiUrl: ${e.type.name} ${e.error}');
      }
      final why = kDebugMode ? '\n$apiUrl (${e.type.name})' : '';
      throw ApiException(
        'OFFLINE',
        lang == 'ar'
            ? 'تعذّر الاتصال. تأكد من الإنترنت ثم حاول مجددًا.$why'
            : 'Could not connect. Check your internet and try again.$why',
      );
    }
    final data = res.data;
    final status = res.statusCode ?? 0;
    if (status >= 200 && status < 300 && data is Map) return data['data'];
    final error = data is Map && data['error'] is Map
        ? asJson(data['error'])
        : <String, dynamic>{};
    throw ApiException(
      error['code'] as String? ?? 'INTERNAL_ERROR',
      error['message'] as String? ??
          (lang == 'ar'
              ? 'حدث خطأ. حاول مرة أخرى.'
              : 'Something went wrong. Try again.'),
      status: status,
      details: error['details'] == null ? null : asJson(error['details']),
    );
  }

  /// A token good for at least 30 more seconds. Parallel callers share one renewal.
  Future<String> accessToken() async {
    final fresh = DateTime.now().isBefore(
      _expires.subtract(const Duration(seconds: 30)),
    );
    if (_access != null && fresh) return _access!;
    if (_closed) throw const ApiException('SIGNED_OUT', '', status: 400);
    final running = _renewing ??= _renew().whenComplete(() => _renewing = null);
    await running;
    return _access!;
  }

  Future<void> _renew() async {
    final refresh = await identity.refreshToken();
    if (refresh != null) {
      try {
        await _accept(
          asJson(
            await _send(
              'POST',
              '/auth/refresh',
              body: {'refreshToken': refresh},
            ),
          ),
        );
        return;
      } on ApiException catch (e) {
        // Ended by accident (a refresh answer lost on a weak network, or simply too old): this phone signs in
        // again with its own key below, without asking anything. Ended on purpose: signing in takes a tap.
        final accident = const {
          'refresh_reuse',
          'expired',
        }.contains(e.details?['reason']);
        if (e.endsSession || (e.code == 'SESSION_REVOKED' && !accident)) {
          _ended.add(e);
          rethrow;
        }
        if (e.status != 401 && !accident)
          rethrow; // offline or busy: keep the session
      }
    }
    try {
      await deviceLogin();
    } on ApiException catch (e) {
      if (e.endsSession) _ended.add(e);
      rethrow;
    }
  }

  Future<void> _accept(Json tokens) async {
    _closed = false;
    _access = tokens['accessToken'] as String;
    _expires = DateTime.now().add(
      Duration(seconds: tokens['expiresIn'] as int),
    );
    await identity.saveRefreshToken(tokens['refreshToken'] as String);
    _tokens.add(_access!);
  }

  Future<Me> _enter(dynamic result) async {
    final json = asJson(result);
    await _accept(asJson(json['tokens']));
    await identity.markAccount();
    return Me(asJson(json['user']));
  }

  /// Sends this phone's key with the request. A key belongs to one account, so when another account
  /// used this phone before, a new key is made and the request is sent once more.
  Future<Me> _enterWithDevice(String path, Json body) async {
    Future<Me> send() async => _enter(
      await _send(
        'POST',
        path,
        body: {...body, 'device': await identity.device()},
      ),
    );
    try {
      return await send();
    } on ApiException catch (e) {
      if (e.code != 'DEVICE_EXISTS') rethrow;
      await identity.destroy();
      return send();
    }
  }

  Future<Me> register(
    String username,
    String password,
    String name, [
    String invite = '',
  ]) async {
    try {
      return await _enterWithDevice('/auth/register', {
        'username': username,
        'password': password,
        if (name.isNotEmpty) 'displayName': name,
        if (invite.isNotEmpty) 'inviteCode': invite,
        'lang': lang,
      });
    } on ApiException catch (e) {
      if (e.code != 'USERNAME_TAKEN') rethrow;
      // Perhaps the first answer was lost on the way and the account is already mine.
      try {
        return await login(username, password);
      } on ApiException {
        throw e;
      }
    }
  }

  /// The invitation link that this phone opened a moment ago, or null.
  Future<Json?> guessInvite() async {
    final g = await _send('GET', '/invite/guess');
    return g == null ? null : asJson(g);
  }

  Future<Me> login(String username, String password) => _enterWithDevice(
    '/auth/login',
    {'username': username, 'password': password},
  );

  Future<Me> recover(String account, String code, String password) =>
      _enterWithDevice('/auth/recover', {
        'account': account,
        'recoveryCode': code,
        'password': password,
      });

  Future<Me> deviceLogin() async {
    final key = await identity.publicKey();
    final challenge = asJson(
      await _send('POST', '/auth/device/challenge', body: {'publicKey': key}),
    );
    return _enter(
      await _send(
        'POST',
        '/auth/device/login',
        body: {
          'publicKey': key,
          'signature': await identity.sign(challenge['message'] as String),
        },
      ),
    );
  }

  void forget() {
    _seen.clear();
    _closed = true;
    _access = null;
    _expires = DateTime(0);
  }

  /// Sign → upload straight to Cloudinary → confirm. Returns the media id.
  Future<String> upload(
    File file, {
    required String purpose,
    required String mime,
    void Function(double)? onProgress,
  }) async {
    final bytes = await file.length();
    final ticket = asJson(
      await post('/media/sign', {
        'purpose': purpose,
        'mime': mime,
        'bytes': bytes,
        'name': file.path.split(RegExp(r'[/\\]')).last,
      }),
    );
    final form = FormData.fromMap({
      ...asJson(ticket['fields']),
      'file': await MultipartFile.fromFile(file.path),
    });
    try {
      // A separate client: our access token must not be sent to Cloudinary.
      await Dio(BaseOptions(connectTimeout: const Duration(seconds: 15)))
          .post<dynamic>(
            ticket['uploadUrl'] as String,
            data: form,
            onSendProgress: (sent, total) {
              if (total > 0) onProgress?.call(sent / total);
            },
          );
    } on DioException catch (e) {
      throw ApiException(
        'UPLOAD_FAILED',
        lang == 'ar'
            ? 'لم يكتمل رفع الملف. حاول مرة أخرى.'
            : 'The upload did not finish. Try again.',
        status: e.response?.statusCode,
      );
    }
    await post('/media/${ticket['mediaId']}/confirm');
    return ticket['mediaId'] as String;
  }
}

/// null for a kind of file the server does not accept.
String? fileMime(String path) => switch (path.split('.').last.toLowerCase()) {
  'png' => 'image/png',
  'webp' => 'image/webp',
  'gif' => 'image/gif',
  'heic' || 'heif' => 'image/heic',
  'jpg' || 'jpeg' => 'image/jpeg',
  'mp4' => 'video/mp4',
  'mov' => 'video/quicktime',
  'webm' => 'video/webm',
  'mp3' => 'audio/mpeg',
  'm4a' => 'audio/mp4',
  'aac' => 'audio/aac',
  'ogg' => 'audio/ogg',
  'wav' => 'audio/wav',
  'pdf' => 'application/pdf',
  'txt' => 'text/plain',
  'zip' => 'application/zip',
  'docx' =>
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'pptx' =>
    'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  _ => null,
};
String imageMime(String path) => fileMime(path) ?? 'image/jpeg';

/// For a provider: what was seen before comes at once; the server is asked again in the background,
/// and the provider is built again only when the answer changed. The person never waits for a page twice.
Future<dynamic> cachedGet(Ref ref, String path, {Json? query}) async {
  final api = ref.read(apiProvider);
  final old = api.seen(path, query);
  if (old == null) return api.get(path, query: query);
  if (api.isFresh(path, query)) return old;
  api.get(path, query: query).then((fresh) {
    if (jsonEncode(fresh) == jsonEncode(old)) return;
    try {
      ref.invalidateSelf();
    } catch (_) {
      // The screen closed meanwhile; the fresh copy waits for next time.
    }
  }, onError: (_) {}).ignore();
  return old;
}

final apiProvider = Provider<Api>((ref) {
  final api = Api(
    Identity(
      const FlutterSecureStorage(
        aOptions: AndroidOptions(encryptedSharedPreferences: true),
      ),
    ),
  );
  // Pages seen before open at once, even after the app was closed; fresh ones follow in the background.
  try {
    final store = ref.read(storeProvider);
    api.restoreSeen(store.read<Map<String, dynamic>>('seen'));
    Timer? later;
    api.onSeen = (pages) {
      later?.cancel();
      later = Timer(const Duration(seconds: 3), () {
        // The newest pages are kept, in the order they were seen.
        final newest = <MapEntry<String, dynamic>>[];
        var size = 0;
        for (final e in pages.entries.toList().reversed) {
          final one = jsonEncode(e.value).length;
          if (one > 120000) continue; // big pages are fetched again
          if ((size += one) > 1500000 || newest.length >= 60) break;
          newest.add(e);
        }
        store.write('seen', Map.fromEntries(newest.reversed));
      });
    };
  } catch (_) {
    // No store (tests): pages live only in memory.
  }
  return api;
});

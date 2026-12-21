import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'api.dart';

/// Values from the Firebase console, given with --dart-define-from-file=env.json.
/// While they are missing, push stays off and the rest of the app works normally.
const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
const _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
const _senderId = String.fromEnvironment('FIREBASE_SENDER_ID');
const _androidApp = String.fromEnvironment('FIREBASE_ANDROID_APP_ID');
const _iosApp = String.fromEnvironment('FIREBASE_IOS_APP_ID');

/// Screens to open from a tapped notification.
final pushRoutes = StreamController<String>.broadcast();
bool _started = false;

/// Firebase is set up in this build, so the server's notices reach the phone by themselves.
bool get pushReady => _started;

/// Our own screens only: a message must not be able to open anything else.
bool isOwnRoute(Object? route) =>
    route is String &&
    RegExp(
      r'^/(((chats|rooms|groups|tweets|calls|support|team/support)/[a-f0-9]{24}(/members)?)|notifications|wallet|vip|inventory)$',
    ).hasMatch(route);

void _open(RemoteMessage m) {
  final route = m.data['route'];
  if (route is String && isOwnRoute(route)) {
    pushRoutes.add(route);
  }
}

Future<void> startPush(Api api) async {
  final appId = Platform.isIOS ? _iosApp : _androidApp;
  if (_apiKey.isEmpty || appId.isEmpty) return;
  try {
    if (!_started) {
      _started = true;
      await Firebase.initializeApp(
        options: FirebaseOptions(
          apiKey: _apiKey,
          appId: appId,
          messagingSenderId: _senderId,
          projectId: _projectId,
        ),
      );
      FirebaseMessaging.onMessageOpenedApp.listen(_open);
      FirebaseMessaging.instance.onTokenRefresh.listen((t) => _save(api, t));
      final first = await FirebaseMessaging.instance.getInitialMessage();
      if (first != null) _open(first);
    }
    final settings = await FirebaseMessaging.instance.requestPermission();
    if (settings.authorizationStatus == AuthorizationStatus.denied) return;
    final token = await FirebaseMessaging.instance.getToken();
    if (token != null) await _save(api, token);
  } catch (e) {
    debugPrint('push is off: $e');
  }
}

Future<void> _save(Api api, String token) async {
  try {
    await api.put('/auth/push-token', {'token': token});
  } on ApiException {
    // Sent again the next time the app opens.
  }
}

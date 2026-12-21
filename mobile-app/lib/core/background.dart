import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import 'push.dart';
import 'store.dart';

/// What happens when someone leaves the app with the back button.
enum WhenLeaving { ask, stay, close }

/// Keeps the open connection alive while the app is out of sight, on Android, with the small permanent notice
/// that Android asks for. The other half is `KeepAliveService.kt`, written by `tool/setup_platforms.dart`.
/// An iPhone does not allow this: there, Firebase delivers what arrives while the app is closed.
class Background {
  Background(this._store);
  final Store _store;
  static const _channel = MethodChannel('samar/background');
  static bool get supported => Platform.isAndroid;

  WhenLeaving get choice => WhenLeaving.values.firstWhere(
    (w) => w.name == _store.read<String>('whenLeaving'),
    orElse: () => WhenLeaving.ask,
  );
  set choice(WhenLeaving w) => _store.write('whenLeaving', w.name);

  /// The home button also keeps the app working, unless the person chose to close it.
  bool get enabled => supported && choice != WhenLeaving.close;

  Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null; // the Android part was not set up yet: the app works as before
    }
  }

  /// Opens the screen of a notice that was tapped, also the one that started the app.
  Future<void> listen() async {
    _channel.setMethodCallHandler((call) async {
      final route = call.arguments;
      if (call.method == 'open' && isOwnRoute(route)) {
        pushRoutes.add(route as String);
      }
    });
    final route = await _call<String>('firstRoute');
    if (isOwnRoute(route)) pushRoutes.add(route!);
  }

  /// Android shows no notice without this answer. It asks once; after a refusal it stays quiet.
  Future<void> askPermission() async {
    if (supported && _store.read<bool>('askedNotices') != true) {
      await _store.write('askedNotices', true);
      await Permission.notification.request();
    }
  }

  Future<void> start(String title, String text) =>
      _call('start', {'title': title, 'text': text});
  Future<void> stop() => _call('stop');

  /// Without the Android part (a build made before setup_platforms ran) the app still goes away: minimizing
  /// falls back to closing, and closing to the system's own way out.
  Future<void> minimize() async {
    if (await _call<bool>('minimize') != true) await SystemNavigator.pop();
  }

  Future<void> close() async {
    if (!supported || await _call<bool>('close') != true) {
      await SystemNavigator.pop();
    }
  }

  /// True when this build has the Android part that keeps the app working behind others.
  Future<bool> ready() async => await _call<bool>('ready') == true;

  /// The phone's own page for this app, where battery limits are lifted.
  Future<void> openSettings() => _call('settings');

  Future<void> notice({
    required String tag,
    required String title,
    required String text,
    required String route,
    String channel = '',
  }) => _call('notice', {
    'tag': tag,
    'title': title,
    'text': text,
    'route': route,
    'channel': channel,
  });
}

final backgroundProvider = Provider<Background>(
  (ref) => Background(ref.read(storeProvider)),
);

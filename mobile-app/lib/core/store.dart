import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Non-secret data on the phone: drafts, outbox, offline copies, language and theme.
class Store {
  Store(this._prefs);
  final SharedPreferences _prefs;

  static const _device = {
    'locale',
    'theme',
    'reduceMotion',
    'textMessages',
    'textInput',
    'recentEmojis',
  };

  T? read<T>(String key) {
    final raw = _prefs.getString(key);
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as T;
    } catch (_) {
      _prefs.remove(key); // written by an older version
      return null;
    }
  }

  Future<void> write(String key, Object? value) => value == null
      ? _prefs.remove(key)
      : _prefs.setString(key, jsonEncode(value));

  /// Removes everything that belongs to the account and keeps the phone preferences.
  Future<void> clearAccount() async {
    for (final key in _prefs.getKeys().toList()) {
      if (!_device.contains(key)) await _prefs.remove(key);
    }
  }
}

/// Replaced in main() once the preferences are loaded.
final storeProvider = Provider<Store>((_) => throw UnimplementedError());

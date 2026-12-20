import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'api.dart';
import 'message_log.dart';
import 'store.dart';
import 'strings.dart';

/// Language: Arabic unless the person chose English.
class LocaleController extends Notifier<Locale> {
  @override
  Locale build() {
    final lang = ref.read(storeProvider).read<String>('locale') ?? 'ar';
    ref.read(apiProvider).lang = lang;
    return Locale(lang);
  }

  void set(String lang) {
    ref.read(storeProvider).write('locale', lang);
    ref.read(apiProvider).lang = lang;
    state = Locale(lang);
    // So that push text uses the same language.
    ref.read(apiProvider).patch('/users/me', {'lang': lang}).ignore();
  }
}

final localeProvider = NotifierProvider<LocaleController, Locale>(
  LocaleController.new,
);

class ThemeController extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    final saved = ref.read(storeProvider).read<String>('theme');
    return ThemeMode.values.firstWhere(
      (m) => m.name == saved,
      orElse: () => ThemeMode.system,
    );
  }

  void set(ThemeMode mode) {
    ref.read(storeProvider).write('theme', mode.name);
    state = mode;
  }
}

final themeProvider = NotifierProvider<ThemeController, ThemeMode>(
  ThemeController.new,
);

extension StringsContext on BuildContext {
  S get s => S(Localizations.localeOf(this).languageCode);
  String get _tag => s.arabic ? 'ar_EG' : 'en';

  String time(DateTime d) => DateFormat.jm(_tag).format(d);
  String date(DateTime d) => DateFormat.yMMMMd(_tag).format(d);
  String number(int n) => NumberFormat.decimalPattern(_tag).format(n);

  /// Today, yesterday, or the date.
  String day(DateTime d) {
    final now = DateTime.now();
    if (sameDay(d, now)) return s('today');
    if (sameDay(d, DateTime(now.year, now.month, now.day - 1))) {
      return s('yesterday');
    }
    return d.year == now.year
        ? DateFormat.MMMMd(_tag).format(d)
        : DateFormat.yMMMd(_tag).format(d);
  }

  /// Time for today, otherwise the day. Used in lists.
  String when(DateTime d) => sameDay(d, DateTime.now()) ? time(d) : day(d);
}

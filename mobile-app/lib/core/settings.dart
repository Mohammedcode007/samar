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

/// The look of the whole app: 'ember' (the new warm design, the default) or 'classic' (the old one).
/// Same features either way; it only changes how things look. Kept on this phone.
class DesignController extends Notifier<String> {
  static const choices = ['ember', 'classic'];
  @override
  String build() {
    final saved = ref.read(storeProvider).read<String>('design');
    return choices.contains(saved) ? saved! : 'ember';
  }

  void set(String design) {
    ref.read(storeProvider).write('design', design);
    state = design;
  }
}

final designProvider = NotifierProvider<DesignController, String>(
  DesignController.new,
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

/// How big the writing is inside chats and rooms: the messages and the names on them, and the box I write in.
/// 1 is the phone's own size. Kept on this phone only.
class TextSizes {
  const TextSizes({this.messages = 1, this.input = 1});
  final double messages, input;
  static const min = .8, max = 1.6;
  bool get isDefault => messages == 1 && input == 1;
}

class TextSizesController extends Notifier<TextSizes> {
  @override
  TextSizes build() {
    final store = ref.read(storeProvider);
    double read(String key) => (store.read<num>(key)?.toDouble() ?? 1).clamp(
      TextSizes.min,
      TextSizes.max,
    );
    return TextSizes(messages: read('textMessages'), input: read('textInput'));
  }

  void set({double? messages, double? input}) {
    final store = ref.read(storeProvider);
    if (messages != null) store.write('textMessages', messages);
    if (input != null) store.write('textInput', input);
    state = TextSizes(
      messages: messages ?? state.messages,
      input: input ?? state.input,
    );
  }

  void reset() => set(messages: 1, input: 1);
}

final textSizesProvider = NotifierProvider<TextSizesController, TextSizes>(
  TextSizesController.new,
);

/// Writing inside [child] grows or shrinks by [factor], on top of the phone's own size.
class ScaledText extends StatelessWidget {
  const ScaledText({super.key, required this.factor, required this.child});
  final double factor;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (factor == 1) return child;
    final mq = MediaQuery.of(context);
    return MediaQuery(
      data: mq.copyWith(
        textScaler: TextScaler.linear(mq.textScaler.scale(1) * factor),
      ),
      child: child,
    );
  }
}

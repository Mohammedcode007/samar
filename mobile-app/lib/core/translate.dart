import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_language_id/google_mlkit_language_id.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';

import 'settings.dart';
import 'store.dart';

/// Translation on the phone itself (Google ML Kit): the text never leaves the phone, so encrypted
/// messages stay encrypted. Each language is a small download the first time it is used.
const translateLanguages = <String>[
  'ar', 'en', 'fr', 'tr', 'es', 'de', 'it', 'pt', 'ru', 'fa', 'ur', 'hi', //
  'id', 'ms', 'bn', 'zh', 'ja', 'ko', 'nl', 'sv', 'pl', 'uk', 'el', 'he',
];

/// The person's choices: the language to translate into ('' = the app's language), and whether to
/// translate other languages by themselves.
class TranslateChoice {
  const TranslateChoice({this.to = '', this.auto = false});
  final String to;
  final bool auto;
}

class TranslateChoiceController extends Notifier<TranslateChoice> {
  @override
  TranslateChoice build() {
    final store = ref.read(storeProvider);
    return TranslateChoice(
      to: store.read<String>('translateTo') ?? '',
      auto: store.read<bool>('translateAuto') ?? false,
    );
  }

  void set({String? to, bool? auto}) {
    final store = ref.read(storeProvider);
    if (to != null) store.write('translateTo', to);
    if (auto != null) store.write('translateAuto', auto);
    state = TranslateChoice(to: to ?? state.to, auto: auto ?? state.auto);
  }
}

final translateChoiceProvider =
    NotifierProvider<TranslateChoiceController, TranslateChoice>(
      TranslateChoiceController.new,
    );

/// The language to translate into, as a code.
final translateTargetProvider = Provider<String>((ref) {
  final chosen = ref.watch(translateChoiceProvider).to;
  return chosen.isNotEmpty ? chosen : ref.watch(localeProvider).languageCode;
});

TranslateLanguage? _language(String code) {
  for (final l in TranslateLanguage.values) {
    if (l.bcpCode == code) return l;
  }
  return null;
}

class NotTranslatable implements Exception {
  const NotTranslatable();
}

class Translator {
  final _id = LanguageIdentifier(confidenceThreshold: 0.5);
  final _open = <String, OnDeviceTranslator>{};
  final _done = <String, String?>{};

  /// The language of a text, or null when it cannot be told (a word or two, emoji, numbers).
  Future<String?> detect(String text) async {
    final code = await _id.identifyLanguage(text);
    return code == LanguageIdentifier.undeterminedLanguageCode ? null : code;
  }

  /// The text in [to]; null when it is already in that language or cannot be told.
  /// Throws [NotTranslatable] for a language the phone cannot translate.
  Future<String?> translate(String text, String to) async {
    final key = '$to\u0000$text';
    if (_done.containsKey(key)) return _done[key];
    final from = await detect(text);
    if (from == null || from.split('-').first == to) return _done[key] = null;
    final source = _language(from.split('-').first);
    final target = _language(to);
    if (source == null || target == null) throw const NotTranslatable();
    final translator = _open.putIfAbsent(
      '${source.bcpCode}>${target.bcpCode}',
      () => OnDeviceTranslator(sourceLanguage: source, targetLanguage: target),
    );
    // The first time, this also downloads the two languages (a few MB each).
    final out = await translator.translateText(text);
    if (_done.length > 2000) _done.clear();
    return _done[key] = out;
  }

  void close() {
    _id.close();
    for (final t in _open.values) {
      t.close();
    }
  }
}

final translatorProvider = Provider<Translator>((ref) {
  final t = Translator();
  ref.onDispose(t.close);
  return t;
});

/// Translations made in this session, by message id. A message shows its translation under itself.
class Translations extends Notifier<Map<String, String>> {
  final _asked = <String>{};

  @override
  Map<String, String> build() => const {};

  /// Translates one message, once; also when [quiet] (automatic), errors stay silent.
  Future<String?> of(String id, String text) async {
    final to = ref.read(translateTargetProvider);
    final key = '$id:$to';
    if (state.containsKey(key)) return state[key];
    final out = await ref.read(translatorProvider).translate(text, to);
    if (out != null && out.trim() != text.trim()) state = {...state, key: out};
    return out;
  }

  /// Automatic translation: each message is tried once in a session.
  void auto(String id, String text) {
    final to = ref.read(translateTargetProvider);
    if (!_asked.add('$id:$to')) return;
    of(id, text).ignore();
  }

  void hide(String id) {
    final to = ref.read(translateTargetProvider);
    state = {...state}..remove('$id:$to');
  }
}

final translationsProvider =
    NotifierProvider<Translations, Map<String, String>>(Translations.new);

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'models.dart';
import 'settings.dart';
import 'store.dart';

/// Translation runs on Samar's own server (LibreTranslate), free and with no other company in between.
/// A text goes there only when someone asks for it (or, in rooms, when automatic translation is on),
/// and nothing is kept but a short cache of the result.
const fallbackLanguages = <String>['ar', 'en'];

/// Each language by its own name, so anyone finds theirs.
const languageNames = <String, String>{
  'ar': 'العربية', 'en': 'English', 'fr': 'Français', 'tr': 'Türkçe', //
  'es': 'Español', 'de': 'Deutsch', 'it': 'Italiano', 'pt': 'Português',
  'ru': 'Русский', 'fa': 'فارسی', 'ur': 'اردو', 'hi': 'हिन्दी',
  'id': 'Bahasa Indonesia', 'ms': 'Bahasa Melayu', 'bn': 'বাংলা', 'zh': '中文',
  'ja': '日本語', 'ko': '한국어', 'nl': 'Nederlands', 'sv': 'Svenska',
  'pl': 'Polski', 'uk': 'Українська', 'el': 'Ελληνικά', 'he': 'עברית',
};

/// The person's choices: the language to translate into ('' = the app's language), and whether to
/// translate room messages in other languages by themselves.
class TranslateChoice {
  const TranslateChoice({
    this.to = '',
    this.auto = false,
    this.privateOk = false,
  });
  final String to;
  final bool auto;

  /// They agreed once that a private message they translate goes to the server to be translated.
  final bool privateOk;
}

class TranslateChoiceController extends Notifier<TranslateChoice> {
  @override
  TranslateChoice build() {
    final store = ref.read(storeProvider);
    return TranslateChoice(
      to: store.read<String>('translateTo') ?? '',
      auto: store.read<bool>('translateAuto') ?? false,
      privateOk: store.read<bool>('translatePrivateOk') ?? false,
    );
  }

  void set({String? to, bool? auto, bool? privateOk}) {
    final store = ref.read(storeProvider);
    if (to != null) store.write('translateTo', to);
    if (auto != null) store.write('translateAuto', auto);
    if (privateOk != null) store.write('translatePrivateOk', privateOk);
    state = TranslateChoice(
      to: to ?? state.to,
      auto: auto ?? state.auto,
      privateOk: privateOk ?? state.privateOk,
    );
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

/// One message's translation: on its way, or done in [to].
class TranslationNote {
  const TranslationNote.loading() : text = null, to = '';
  const TranslationNote(this.text, this.to);
  final String? text;
  final String to;
  bool get loading => text == null;
}

/// Translations made in this session, by message id. A message shows its translation under itself.
class Translations extends Notifier<Map<String, TranslationNote>> {
  final _asked = <String>{};

  @override
  Map<String, TranslationNote> build() => const {};

  Future<Json> _ask(String text, String to) async => asJson(
    await ref.read(apiProvider).post('/tools/translate', {
      'text': text.length > 4000 ? text.substring(0, 4000) : text,
      'to': to,
    }),
  );

  /// Translates one message into [to]. When it is already in that language and only two languages
  /// exist (Arabic and English), it goes into the other one, so the button never does nothing.
  /// Returns false when there was nothing to translate.
  Future<bool> translate(
    String id,
    String text,
    String to,
    List<String> all,
  ) async {
    state = {...state, id: const TranslationNote.loading()};
    try {
      var target = to;
      var answer = await _ask(text, target);
      if (answer['from'] == target) {
        final other = all.where((l) => l != target).toList();
        if (other.length != 1) {
          hide(id);
          return false;
        }
        target = other.single;
        answer = await _ask(text, target);
      }
      final out = answer['text'] as String? ?? '';
      if (answer['from'] == target || out.trim() == text.trim()) {
        hide(id);
        return false;
      }
      state = {...state, id: TranslationNote(out, target)};
      return true;
    } catch (_) {
      hide(id);
      rethrow;
    }
  }

  /// Automatic translation in rooms: each message is tried once in a session; errors stay silent.
  void auto(String id, String text, String to, List<String> all) {
    if (!_asked.add(id)) return;
    translate(id, text, to, all).then((_) {}, onError: (_) {});
  }

  void hide(String id) => state = {...state}..remove(id);
}

final translationsProvider =
    NotifierProvider<Translations, Map<String, TranslationNote>>(
      Translations.new,
    );

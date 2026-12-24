import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'models.dart';
import 'settings.dart';
import 'store.dart';

/// Translation runs on Samar's own server (LibreTranslate), free and with no other company in between.
/// A text goes there only when someone asks for it (or, in rooms, when automatic translation is on),
/// and nothing is kept but a short cache of the result.
const fallbackLanguages = <String>['ar', 'en'];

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

/// Translations made in this session, by message id and language. A message shows its translation
/// under itself.
class Translations extends Notifier<Map<String, String>> {
  final _asked = <String>{};
  final _same = <String>{};

  @override
  Map<String, String> build() => const {};

  /// The translation of one message; null when it is already in that language.
  Future<String?> of(String id, String text) async {
    final to = ref.read(translateTargetProvider);
    final key = '$id:$to';
    if (state.containsKey(key)) return state[key];
    if (_same.contains(key)) return null;
    final answer = asJson(
      await ref.read(apiProvider).post('/tools/translate', {
        'text': text.length > 4000 ? text.substring(0, 4000) : text,
        'to': to,
      }),
    );
    final out = answer['text'] as String? ?? '';
    if (answer['from'] == to || out.trim() == text.trim()) {
      _same.add(key);
      return null;
    }
    state = {...state, key: out};
    return out;
  }

  /// Automatic translation in rooms: each message is tried once in a session; errors stay silent.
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

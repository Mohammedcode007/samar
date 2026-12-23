import 'package:flutter_test/flutter_test.dart';
import 'package:samar/features/emoji.dart';

void main() {
  test('a message of only emojis is counted, up to three', () {
    expect(emojiOnly('😂'), 1);
    expect(emojiOnly(' ❤️ '), 1);
    expect(emojiOnly('👍🏽'), 1);
    expect(emojiOnly('🇪🇬'), 1);
    expect(emojiOnly('😂😂'), 2);
    expect(emojiOnly('🔥 🔥 🔥'), 3);
  });
  test('words, numbers or many emojis are a normal message', () {
    expect(emojiOnly('😂😂😂😂'), 0);
    expect(emojiOnly('ههه 😂'), 0);
    expect(emojiOnly('12'), 0);
    expect(emojiOnly(''), 0);
  });
  test('every emoji in the panel is one emoji', () {
    for (final (_, all) in emojiGroups) {
      for (final e in all.split(' ')) {
        expect(emojiOnly(e), 1, reason: e);
      }
    }
  });
}

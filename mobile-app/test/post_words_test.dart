import 'package:samar/features/shared_post.dart';
import 'package:flutter_test/flutter_test.dart';

List<String> words(String text) => [
  for (final m in postWords.allMatches(text)) '${m[1]}${m[2]}',
];

void main() {
  test('@people and #tags are found, in Arabic too', () {
    expect(words('شوفي ده يا @basma_1 #سمر'), ['@basma_1', '#سمر']);
    expect(words('#اول_مرة و @Ali.M'), ['#اول_مرة', '@Ali.M']);
  });
  test('an email or a lone mark is not a mention', () {
    expect(words('ابعت على me@mail.com أو # بس').isEmpty, true);
    expect(words('@a').isEmpty, true);
  });
}

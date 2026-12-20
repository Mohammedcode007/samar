import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:samar/core/strings.dart';

void main() {
  test('every text exists in both languages with the same placeholders', () {
    final slot = RegExp(r'\{\w+\}');
    Set<String?> slots(String s) => slot.allMatches(s).map((m) => m[0]).toSet();
    strings.forEach((key, v) {
      expect(
        v.$1.trim().isNotEmpty && v.$2.trim().isNotEmpty,
        true,
        reason: key,
      );
      expect(slots(v.$1).difference(slots(v.$2)).isEmpty, true, reason: key);
    });
  });

  test('every key used in the code exists', () {
    final used = RegExp(r"""\bs\(\s*'([\w.]+)'""");
    for (final f in Directory(
      'lib',
    ).listSync(recursive: true).whereType<File>()) {
      for (final m in used.allMatches(f.readAsStringSync())) {
        expect(strings.containsKey(m[1]), true, reason: '${m[1]} in ${f.path}');
      }
    }
  });

  test('fills in values', () {
    expect(const S('ar')('lastSeen', {'time': '٩:٠٠ م'}), 'آخر ظهور ٩:٠٠ م');
    expect(const S('en')('lastSeen', {'time': '9:00 PM'}), 'Last seen 9:00 PM');
  });
}

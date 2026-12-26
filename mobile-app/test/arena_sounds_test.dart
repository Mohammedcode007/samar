import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:samar/core/strings.dart';
import 'package:samar/fx/sounds.dart';
import 'package:samar/games/arena.dart';
import 'package:samar/games/arena_moments.dart';

/// Every arena sound has its file, the folder is in the app, and the moments have their words.
void main() {
  final root = Directory.current.path.endsWith('mobile-app')
      ? Directory.current.path
      : '/home/claude/samar/mobile-app';
  test('every arena sound has a file', () {
    for (final name in ArenaAudio.names) {
      expect(
        File('$root/assets/sounds/arena/$name.m4a').existsSync(),
        isTrue,
        reason: name,
      );
    }
    expect(
      File('$root/pubspec.yaml').readAsStringSync(),
      contains('assets/sounds/arena/'),
    );
  });
  test('every card kind has a sound', () {
    for (final def in arenaCards.values) {
      expect(
        ArenaAudio.names,
        contains(arenaSoundOf(def.kind)),
        reason: def.kind,
      );
    }
  });
  test('every moment has words in both languages', () {
    for (final k in [
      'start',
      'legendary',
      'knockout',
      'phoenix',
      'frozen',
      'victory',
      'defeat', //
    ]) {
      expect(strings.containsKey('arena.moment.$k'), isTrue, reason: k);
    }
    expect(ArenaMomentKind.values.length, 7);
  });
}

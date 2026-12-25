import 'package:flutter_test/flutter_test.dart';
import 'package:samar/core/strings.dart';
import 'package:samar/games/arena.dart';

/// The cards of the app must be the cards of the server (backend/src/modules/play/rules/arena-cards.js).
const server = {
  'sapphire_blade': ('common', 'hit', 6),
  'spark_dagger': ('common', 'pierce', 4),
  'frost_shield': ('common', 'shield', 6),
  'owl_eye': ('common', 'focus', 2),
  'dew_flower': ('common', 'heal', 5),
  'emerald_wings': ('rare', 'poison', 2),
  'dragon_crest': ('rare', 'shield', 10),
  'moon_mirror': ('rare', 'reflect', 0),
  'void_magnet': ('rare', 'steal', 2),
  'storm_rifle': ('epic', 'double', 4),
  'sun_crown': ('epic', 'heal', 9),
  'sand_clock': ('epic', 'freeze', 2),
  'ember_meteor': ('legendary', 'storm', 5),
  'phoenix_heart': ('legendary', 'phoenix', 4),
};

void main() {
  test('the arena cards match the server, and every word they need exists', () {
    expect(arenaCards.length, server.length);
    for (final e in server.entries) {
      final d = arenaCards[e.key]!;
      expect(
        '${d.rarity} ${d.kind} ${d.value}',
        '${e.value.$1} ${e.value.$2} ${e.value.$3}',
      );
      for (final key in [
        'arena.kind.${d.kind}',
        'arena.about.${d.kind}',
        'arena.type.${d.type}',
        'arena.rarity.${d.rarity}',
      ]) {
        expect(const S('ar').has(key), true);
      }
    }
    // 15% stronger each level.
    expect(arenaCards['sapphire_blade']!.valueAt(5), 10);
  });
}

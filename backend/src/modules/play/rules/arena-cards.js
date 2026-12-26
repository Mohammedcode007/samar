/**
 * The cards of «ساحة سمر» (Samar Arena). Names, art and powers are Samar's own.
 * value grows 15% a level (levels 1 to 5). Kinds:
 *   hit      value damage to the target
 *   pierce   value damage that ignores the shield
 *   poison   value now, then value each turn of the target for 3 turns
 *   double   two hits of value
 *   shield   value of protection for me
 *   heal     value of life for me, and poison goes away
 *   freeze   the target loses its next turn, and takes value
 *   reflect  my next hit taken goes back to whoever sent it
 *   storm    value damage to every other player
 *   steal    value damage, and I take a random card from the target's hand
 *   focus    my next hit counts twice, and value damage now
 *   phoenix  when my life would end, I come back with 3×value (once), and value of life now
 *   drain    value damage to the target, and as much life back for me (what the shield stopped does not count)
 */
export const RARITY = {
  common: { price: 150, upgrade: 100, weight: 60, shards: 10 },
  rare: { price: 600, upgrade: 300, weight: 28, shards: 25 },
  epic: { price: 1500, upgrade: 700, weight: 10, shards: 60 },
  legendary: { price: 4000, upgrade: 1500, weight: 2, shards: 150 },
};
export const MAX_LEVEL = 5;

export const CARDS = [
  { key: 'sapphire_blade', ar: 'نصل الياقوت', en: 'Sapphire Blade', rarity: 'common', kind: 'hit', value: 6, color: '#3D6BFF', type: 'blade', starter: true },
  { key: 'spark_dagger', ar: 'خنجر الشرارة', en: 'Spark Dagger', rarity: 'common', kind: 'pierce', value: 4, color: '#FFC23D', type: 'blade', starter: true },
  { key: 'frost_shield', ar: 'درع الصقيع', en: 'Frost Shield', rarity: 'common', kind: 'shield', value: 6, color: '#7FD8FF', type: 'shield', starter: true },
  { key: 'owl_eye', ar: 'عين البومة', en: 'Owl Eye', rarity: 'common', kind: 'focus', value: 2, color: '#C9A3FF', type: 'charm', starter: true },
  { key: 'dew_flower', ar: 'زهرة الندى', en: 'Dew Flower', rarity: 'common', kind: 'heal', value: 5, color: '#5BE3A8', type: 'charm', starter: true },
  { key: 'emerald_wings', ar: 'فراشة الزمرد', en: 'Emerald Wings', rarity: 'rare', kind: 'poison', value: 2, color: '#19E07A', type: 'blade' },
  { key: 'dragon_crest', ar: 'شعار التنين', en: 'Dragon Crest', rarity: 'rare', kind: 'shield', value: 10, color: '#FF7A2F', type: 'sticker' },
  { key: 'moon_mirror', ar: 'مرآة القمر', en: 'Moon Mirror', rarity: 'rare', kind: 'reflect', value: 0, color: '#B8C7FF', type: 'charm' },
  { key: 'void_magnet', ar: 'مغناطيس الفراغ', en: 'Void Magnet', rarity: 'rare', kind: 'steal', value: 2, color: '#FF3D6E', type: 'charm' },
  { key: 'storm_rifle', ar: 'بندقية العاصفة', en: 'Storm Rifle', rarity: 'epic', kind: 'double', value: 4, color: '#FF2E4D', type: 'rifle' },
  { key: 'sun_crown', ar: 'تاج الشمس', en: 'Sun Crown', rarity: 'epic', kind: 'heal', value: 9, color: '#FFD24D', type: 'crown' },
  { key: 'sand_clock', ar: 'ساعة الرمل', en: 'Sand Clock', rarity: 'epic', kind: 'freeze', value: 2, color: '#E8B26A', type: 'charm' },
  { key: 'ember_meteor', ar: 'نيزك الجمر', en: 'Ember Meteor', rarity: 'legendary', kind: 'storm', value: 5, color: '#FF6A1F', type: 'charm' },
  { key: 'phoenix_heart', ar: 'قلب العنقاء', en: 'Phoenix Heart', rarity: 'legendary', kind: 'phoenix', value: 4, color: '#FF3B30', type: 'charm' },
  { key: 'vampire_fang', ar: 'ناب مصاص الدماء', en: 'Vampire Fang', rarity: 'rare', kind: 'drain', value: 4, color: '#E0244A', type: 'beast' },
  { key: 'thunder_hammer', ar: 'مطرقة الرعد', en: 'Thunder Hammer', rarity: 'epic', kind: 'hit', value: 10, color: '#FFD83D', type: 'weapon' },
  { key: 'crystal_wall', ar: 'جدار الكريستال', en: 'Crystal Wall', rarity: 'epic', kind: 'shield', value: 15, color: '#7AE7FF', type: 'shield' },
  { key: 'lotus_spring', ar: 'ينبوع اللوتس', en: 'Lotus Spring', rarity: 'rare', kind: 'heal', value: 7, color: '#FF8FC8', type: 'charm' },
  { key: 'ninja_star', ar: 'نجمة النينجا', en: 'Ninja Star', rarity: 'common', kind: 'double', value: 2, color: '#9AA8C8', type: 'weapon' },
  { key: 'venom_snake', ar: 'أفعى السم', en: 'Venom Snake', rarity: 'epic', kind: 'poison', value: 3, color: '#7BE33A', type: 'beast' },
  { key: 'ice_dragon', ar: 'تنين الجليد', en: 'Ice Dragon', rarity: 'legendary', kind: 'freeze', value: 6, color: '#5CC8FF', type: 'beast' },
  { key: 'golden_scarab', ar: 'جعران الذهب', en: 'Golden Scarab', rarity: 'rare', kind: 'steal', value: 3, color: '#2BE0C8', type: 'beast' },
  { key: 'wind_fan', ar: 'مروحة الريح', en: 'Wind Fan', rarity: 'common', kind: 'pierce', value: 3, color: '#A3F0D8', type: 'relic' },
  { key: 'star_wand', ar: 'عصا النجوم', en: 'Star Wand', rarity: 'epic', kind: 'focus', value: 4, color: '#C07BFF', type: 'relic' },
  { key: 'cosmic_bow', ar: 'قوس الكون', en: 'Cosmic Bow', rarity: 'legendary', kind: 'pierce', value: 9, color: '#6B5BFF', type: 'weapon' },
  { key: 'royal_chalice', ar: 'كأس الملوك', en: 'Royal Chalice', rarity: 'legendary', kind: 'drain', value: 6, color: '#E03A5E', type: 'relic' },
];
export const CARD = Object.fromEntries(CARDS.map((c) => [c.key, c]));
export const STARTERS = CARDS.filter((c) => c.starter).map((c) => c.key);
export const DECK_SIZE = 5;
export const valueAt = (card, level) => Math.round(card.value * (1 + 0.15 * (Math.min(MAX_LEVEL, Math.max(1, level)) - 1)));
/** Cards that point at someone else. */
export const AIMED = new Set(['hit', 'pierce', 'poison', 'double', 'freeze', 'steal', 'focus', 'drain']);

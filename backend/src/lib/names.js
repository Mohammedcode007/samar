import { AppError } from '../config/errors.js';

const segmenter = new Intl.Segmenter('ar', { granularity: 'grapheme' });
/** 3 to 20 characters: English letters, digits, and single dots or underscores between them. */
export const USERNAME = /^[a-z](?:[a-z0-9]|[._](?=[a-z0-9])){2,19}$/;

export const graphemeLength = (s) => [...segmenter.segment(s)].length;

// Bidi overrides, invisible fillers and controls: they can reorder or hide text around a name.
// ZWJ/ZWNJ (200C/200D) stay: Persian spelling and emoji sequences need them.
const DANGEROUS = /[\p{Cc}\p{Co}\p{Cs}\u00AD\u115F\u1160\u200B\u200E\u200F\u202A-\u202E\u2060-\u2069\u3164\uFEFF\uFFA0\u{E0000}-\u{E007F}]/gu;

// Look-alikes that NFKC leaves alone. Used only for comparison, never for display.
const CONFUSABLES = {
  а: 'a', в: 'b', е: 'e', к: 'k', м: 'm', н: 'h', о: 'o', р: 'p', с: 'c', т: 't', у: 'y', х: 'x', і: 'i', ѕ: 's', ј: 'j',
  α: 'a', β: 'b', ε: 'e', ι: 'i', κ: 'k', ν: 'v', ο: 'o', ρ: 'p', τ: 't', υ: 'u', χ: 'x',
  ı: 'i', ł: 'l', ø: 'o', đ: 'd', ɑ: 'a', ɡ: 'g',
  ᴀ: 'a', ʙ: 'b', ᴄ: 'c', ᴅ: 'd', ᴇ: 'e', ꜰ: 'f', ɢ: 'g', ʜ: 'h', ɪ: 'i', ᴊ: 'j', ᴋ: 'k', ʟ: 'l', ᴍ: 'm',
  ɴ: 'n', ᴏ: 'o', ᴘ: 'p', ʀ: 'r', ꜱ: 's', ᴛ: 't', ᴜ: 'u', ᴠ: 'v', ᴡ: 'w', ʏ: 'y', ᴢ: 'z',
  أ: 'ا', إ: 'ا', آ: 'ا', ٱ: 'ا', ى: 'ي', ی: 'ي', ئ: 'ي', ؤ: 'و', ة: 'ه', ک: 'ك', ہ: 'ه', ھ: 'ه', گ: 'ك',
};

/** Folds styled, decorated and accented text to plain letters: 𝓜𝓸𝓱 → moh, مـحـمّـد → محمد. Keeps spaces. */
export function foldText(input) {
  return input
    .normalize('NFKC') // composes آ/أ first, so the map below sees one character
    .toLowerCase()
    .replace(/./gu, (c) => CONFUSABLES[c] ?? c)
    .normalize('NFKD')
    .replace(/[\p{M}\u0640\p{Cf}]/gu, '')
    .replace(/\s+/g, ' ')
    .trim();
}

/** Letters and digits only; two names with the same key look alike to a person. */
export const nameKey = (input) => foldText(input).replace(/[^\p{L}\p{N}]/gu, '');

const LEET = { 0: 'o', 1: 'i', 3: 'e', 4: 'a', 5: 's', 7: 't', '@': 'a', $: 's' };
const deleet = (s) => s.replace(/[013457@$]/g, (c) => LEET[c]);
const squeeze = (s) => s.replace(/(.)\1+/gu, '$1');

function forms(input) {
  const folded = foldText(input);
  const words = folded.split(/[^\p{L}\p{N}@$]+/u).filter(Boolean);
  // "a d m i n" / "a.d.m.i.n": single letters in a row are read as one word.
  const spelled = words.length > 2 && words.every((w) => [...w].length === 1) ? [words.join('')] : [];
  const all = [...words, ...spelled];
  return new Set([...all, ...all.map(deleet), ...all.map((w) => squeeze(deleet(w)))]);
}

/** Whole-word match, so innocent words that merely contain a listed word still pass. */
export function containsWord(input, list) {
  const found = forms(input);
  const phrase = ` ${foldText(input).replace(/[^\p{L}\p{N}]+/gu, ' ')} `;
  return list.some((raw) => {
    const word = foldText(raw);
    if (!word) return false;
    return word.includes(' ') ? phrase.includes(` ${word} `) : found.has(word) || found.has(squeeze(word));
  });
}

/** Takes out what a name must never carry (invisible fillers, bidi controls); everything that shows stays. */
export const cleanName = (s) => s.normalize('NFC').replace(DANGEROUS, '').replace(/\s+/gu, ' ').trim();
export const hasHidden = (s) => new RegExp(DANGEROUS.source, 'u').test(s);

/** Cleans a display name and throws when the configured rules reject it. */
export function parseDisplayName(raw, rules) {
  const name = cleanName(raw);
  const length = graphemeLength(name);
  if (length < rules.nameMin) throw new AppError('NAME_TOO_SHORT', { min: rules.nameMin });
  // The second check stops "zalgo": few graphemes, hundreds of combining marks.
  if (length > rules.nameMax || name.length > rules.nameMax * 6) throw new AppError('NAME_TOO_LONG', { max: rules.nameMax });
  if (/\p{M}{5,}/u.test(name)) throw new AppError('NAME_INVALID');
  const key = nameKey(name);
  if (!/\p{L}/u.test(key)) throw new AppError('NAME_INVALID');
  if (containsWord(name, rules.bannedWords)) throw new AppError('NAME_NOT_ALLOWED');
  if (containsWord(name, rules.reservedWords) || rules.reservedWords.some((w) => nameKey(w) === key)) {
    throw new AppError('NAME_RESERVED');
  }
  return { name, key };
}

export const escapeRegex = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

export const hasLink = (text) => /(?:https?:\/\/|www\.)\S|\b[a-z0-9-]+\.(?:com|net|org|io|me|co|app|link|info|xyz|tv|gg)\b/i.test(text);

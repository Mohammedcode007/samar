import { z } from 'zod';
import { AppError } from '../../config/errors.js';
import { redis } from '../../lib/infra.js';
import { containsWord, foldText } from '../../lib/names.js';

/**
 * The automatic moderator of one room or group. Only its creator and owners set it.
 * Insults are stopped before anyone sees them; fast or repeated messages are refused; whoever keeps going is
 * muted, removed or banned without waiting for a person.
 */
const fields = {
  enabled: z.boolean(),
  badWords: z.boolean().describe('use the list of the platform'),
  words: z.array(z.string().trim().min(2).max(40)).max(200).describe('my own words on top'),
  onWords: z.enum(['block', 'mask']).describe('refuse the message, or send it with ***'),
  flood: z.boolean(), floodMessages: z.number().int().min(2).max(30), floodSeconds: z.number().int().min(2).max(120),
  repeat: z.boolean(), repeatTimes: z.number().int().min(2).max(20),
  strikes: z.number().int().min(1).max(20).describe('warnings before the action'),
  action: z.enum(['mute', 'kick', 'ban']), minutes: z.number().int().min(0).max(525600).describe('length of a mute or a ban; 0 = until someone lifts it'),
  staffToo: z.boolean().describe('also for moderators and admins'),
};
export const GUARD_DEFAULTS = { enabled: true, badWords: true, words: [], onWords: 'block', flood: true, floodMessages: 6, floodSeconds: 8, repeat: true, repeatTimes: 3, strikes: 3, action: 'mute', minutes: 30, staffToo: false };
export const Guard = z.object(fields);
export const GuardInput = z.strictObject(fields).partial();

/** Hides each listed word and keeps the rest. A phrase that cannot be hidden word by word returns null. */
export function maskWords(text, list) {
  const out = text.replace(/[^\s]+/gu, (w) => (containsWord(w, list) ? '***' : w));
  return containsWord(out, list) ? null : out;
}

const DAY = 86_400;
/**
 * Looks at one message. Returns the text to send, or throws after counting a warning.
 * `punish(action, minutes, why)` carries the action out and tells everyone.
 */
export async function inspect({ space, guard: g, user, text, extra = '', banned, floor, editing = false, punish }) {
  const key = `guard:${space._id}:${user._id}`;
  const fail = async (why) => {
    const n = await redis.incr(`${key}:n`);
    if (n === 1) await redis.expire(`${key}:n`, DAY);
    if (n >= g.strikes) {
      await redis.del(`${key}:n`, `${key}:flood`, `${key}:same`);
      await punish(g.action, g.minutes, why);
      throw new AppError('GUARD_ACTION', { why, action: g.action, minutes: g.minutes });
    }
    throw new AppError('GUARD_WARNING', { why, warning: n, of: g.strikes });
  };
  const list = [...(g.enabled && g.badWords ? banned : []), ...(g.enabled ? g.words : [])];
  if (!g.enabled) {
    if (floor && containsWord(`${text} ${extra}`, banned)) throw new AppError('CONTENT_RESTRICTED');
    return text;
  }
  // Public rooms never show the platform's own list, even when their guard does not use it.
  const all = floor ? [...new Set([...banned, ...list])] : list;
  if (!editing) {
    if (g.flood) {
      const [n] = await redis.hit(`${key}:flood`, g.floodSeconds * 1000);
      if (n > g.floodMessages) await fail('flood');
    }
    const same = foldText(text).slice(0, 200);
    if (g.repeat && same.length > 1) {
      const last = await redis.getset(`${key}:last`, same);
      await redis.expire(`${key}:last`, 120);
      if (last === same) {
        const n = await redis.incr(`${key}:same`);
        await redis.expire(`${key}:same`, 120);
        if (n + 1 > g.repeatTimes) await fail('repeat');
      } else await redis.del(`${key}:same`);
    }
  }
  if (extra && containsWord(extra, all)) await fail('words');
  if (!containsWord(text, all)) return text;
  const masked = g.onWords === 'mask' ? maskWords(text, all) : null;
  return masked ?? fail('words');
}

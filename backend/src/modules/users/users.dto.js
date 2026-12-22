import { z } from 'zod';
import { getSettings } from '../settings/settings.js';
import { AUDIENCES, NOTIFICATION_KINDS, PRIVACY_DEFAULTS, TONES, User } from './user.model.js';
import { activeLimits } from '../auth/limits.js';
import { onlineSet } from '../../realtime/presence.js';
import { allows, relationsFor } from '../social/relations.js';
import { Appearance, appearances } from '../engagement/appearance.js';

export const audience = z.enum(AUDIENCES);
export const Privacy = z.object(Object.fromEntries(Object.keys(PRIVACY_DEFAULTS).map((k) => [k, audience])));
export const NotificationPrefs = z.object({
  disabled: z.array(z.enum(NOTIFICATION_KINDS)),
  quietStart: z.number().int().min(0).max(1439).nullable(),
  quietEnd: z.number().int().min(0).max(1439).nullable(),
  timeZone: z.string(),
  messageTone: z.enum(TONES), noticeTone: z.enum(TONES), inAppSound: z.boolean(), vibrate: z.boolean(),
});

export const Limit = z.object({ feature: z.string(), until: z.string().nullable(), reason: z.string() });
export const Me = z.object({
  id: z.string(), publicId: z.string(), username: z.string(), displayName: z.string(),
  avatarUrl: z.string().nullable(), coverUrl: z.string().nullable(), bio: z.string(),
  country: z.string().nullable(), city: z.string().nullable(), gender: z.enum(['male', 'female']).nullable(),
  lang: z.enum(['ar', 'en']), verified: z.boolean(), createdAt: z.string(),
  privacy: Privacy, readReceipts: z.boolean(), showTyping: z.boolean(), roomPresence: z.boolean(), notifications: NotificationPrefs,
  hasPassword: z.boolean(), hasRecoveryCode: z.boolean(), messagingRestrictedUntil: z.string().nullable(), limits: z.array(Limit),
});

export const toMe = (u) => ({
  id: u._id, publicId: u.publicId, username: u.username, displayName: u.displayName,
  avatarUrl: u.avatarUrl, coverUrl: u.coverUrl, bio: u.bio, country: u.country, city: u.city, gender: u.gender,
  lang: u.lang, verified: u.verified, createdAt: u.createdAt,
  privacy: { ...PRIVACY_DEFAULTS, ...u.privacy }, readReceipts: u.readReceipts, showTyping: u.showTyping ?? true, roomPresence: u.roomPresence ?? true,
  notifications: {
    disabled: u.notifications?.disabled ?? [], quietStart: u.notifications?.quietStart ?? null,
    quietEnd: u.notifications?.quietEnd ?? null, timeZone: u.notifications?.timeZone ?? 'Africa/Cairo',
    messageTone: u.notifications?.messageTone ?? 'pop', noticeTone: u.notifications?.noticeTone ?? 'chime', inAppSound: u.notifications?.inAppSound ?? true, vibrate: u.notifications?.vibrate ?? true,
  },
  hasPassword: Boolean(u.passwordSetAt), hasRecoveryCode: Boolean(u.recoverySetAt), messagingRestrictedUntil: u.messagingRestrictedUntil ?? null, limits: activeLimits(u),
});

/** Small public card. `online` and `lastSeenAt` are null when hidden by privacy. */
export const UserCard = z.object({
  id: z.string(), publicId: z.string(), username: z.string(), displayName: z.string(),
  avatarUrl: z.string().nullable(), verified: z.boolean(), deleted: z.boolean(),
  online: z.boolean().nullable(), lastSeenAt: z.string().nullable(), look: Appearance,
  bot: z.boolean().describe('an account the server runs; shown with 🤖 unless the team turned that off'),
});

const CARD_FIELDS = 'publicId username displayName avatarUrl verified status privacy lastSeenAt country bio botRole botRoom';
const botMark = async (u) => u.botRole === 'helper' || (u.botRole === 'member' && (await getSettings()).bots.badge);

/** Cards for many users at once, in the order of `ids`. Unknown ids are dropped. */
export async function cardsByIds(viewerId, ids) {
  if (!ids.length) return [];
  const [users, relations, online, looks] = await Promise.all([
    User.find({ _id: { $in: ids } }).select(CARD_FIELDS).lean(),
    relationsFor(viewerId, ids),
    onlineSet(ids),
    appearances(ids),
  ]);
  const byId = new Map(users.map((u) => [String(u._id), u]));
  const marks = new Map(await Promise.all(users.map(async (u) => [String(u._id), await botMark(u)])));
  return ids.map(String).filter((i) => byId.has(i)).map((i) => {
    const u = byId.get(i);
    const rel = relations.get(i);
    return {
      id: i, publicId: u.publicId, username: u.username, displayName: u.displayName,
      avatarUrl: u.avatarUrl, verified: u.verified, deleted: u.status === 'deleted',
      online: u.botRole === 'member' ? Boolean(u.botRoom) : allows(u, 'online', rel) ? online.has(i) : null,
      lastSeenAt: allows(u, 'lastSeen', rel) ? u.lastSeenAt : null,
      look: looks.get(i), bot: marks.get(i),
    };
  });
}

export async function cardMap(viewerId, ids) {
  const unique = [...new Set(ids.map(String))];
  return new Map((await cardsByIds(viewerId, unique)).map((c) => [c.id, c]));
}

/** A card that looks the same for every viewer: no presence. For live broadcasts to many people. */
export async function publicCards(ids) {
  const unique = [...new Set(ids.filter(Boolean).map(String))];
  const [users, looks] = await Promise.all([User.find({ _id: { $in: unique } }).select(CARD_FIELDS).lean(), appearances(unique)]);
  return new Map(await Promise.all(users.map(async (u) => [String(u._id), {
    id: String(u._id), publicId: u.publicId, username: u.username, displayName: u.displayName, avatarUrl: u.avatarUrl, verified: u.verified,
    deleted: u.status === 'deleted', online: null, lastSeenAt: null, look: looks.get(String(u._id)), bot: await botMark(u),
  }])));
}

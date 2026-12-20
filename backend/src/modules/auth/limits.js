import { AppError } from '../../config/errors.js';

/** What the team can switch off for one person, without closing the whole account. */
export const FEATURES = ['chat', 'rooms', 'groups', 'create', 'audio', 'stories', 'tweets', 'gifts', 'store', 'profile', 'media', 'social', 'games'];

const MESSAGES = (base) => ({ [`patch ${base}/:id/messages/:messageId`]: 1, [`put ${base}/:id/messages/:messageId/reaction`]: 1 });
const keys = (o) => Object.keys(o);
/**
 * Every place where a feature is used. Reading, leaving and deleting stay open, so a limited person can always
 * see their things and clean up. Sending messages is checked in the services too, because sockets, gifts and
 * scheduled messages reach them by other roads. A test checks that each of these endpoints exists.
 */
export const FEATURE_ROUTES = {
  chat: ['post /chats', 'post /chats/:id/forward', 'post /scheduled', ...keys(MESSAGES('/chats'))],
  rooms: ['post /rooms/:id/join', 'post /rooms/join/:code', 'post /rooms/:id/invite', ...keys(MESSAGES('/rooms'))],
  groups: ['post /groups/:id/join', 'post /groups/join/:code', 'post /groups/:id/invite', ...keys(MESSAGES('/groups'))],
  create: ['post /rooms', 'post /groups'],
  audio: ['post /rooms/:id/audio/start', 'post /rooms/:id/audio/join', 'put /rooms/:id/audio/hand', 'post /rooms/:id/audio/invite-reply', 'post /match/join'],
  stories: ['post /stories', 'post /stories/:id/reply', 'put /stories/:id/reaction'],
  tweets: ['post /tweets', 'patch /tweets/:id', 'put /tweets/:id/repost', 'post /tweets/:id/comments'],
  gifts: ['post /gifts/send'],
  store: ['post /store/products/:id/purchase', 'post /subscription', 'post /rooms/:id/boosts'],
  profile: ['patch /users/me', 'put /users/me/username', 'put /users/me/avatar', 'put /users/me/cover', 'put /store/entry-message'],
  media: ['post /media/sign'],
  social: ['post /social/friends/:id', 'put /social/follow/:id', 'post /families', 'post /families/:id/join', 'post /together/bonds/:id'],
  games: ['post /games/room/:id', 'post /games/:id/join', 'post /games/:id/act', 'post /battles'],
};
const byRoute = new Map(Object.entries(FEATURE_ROUTES).flatMap(([feature, list]) => list.map((r) => [r, feature])));
export const featureOf = (method, fullPath) => byRoute.get(`${method} ${fullPath.replace('/api/v1', '')}`);

/** The limits that count right now: [{ feature, until, reason }]. */
export const activeLimits = (user, now = new Date()) => Object.entries(user?.limits ?? {})
  .filter(([f, l]) => FEATURES.includes(f) && l && (!l.until || new Date(l.until) > now))
  .map(([feature, l]) => ({ feature, until: l.until ?? null, reason: l.reason ?? '' }));

export function assertMay(user, feature) {
  const limit = activeLimits(user).find((l) => l.feature === feature);
  if (limit) throw new AppError('FEATURE_BLOCKED', limit);
}

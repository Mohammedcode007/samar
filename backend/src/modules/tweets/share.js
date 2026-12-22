import crypto from 'node:crypto';
import { z } from 'zod';
import { createApi, id, OK, ok } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { load } from './tweets.js';
import { Media } from '../media/media.service.js';
import { User } from '../users/user.model.js';
import { openConversation, sendMessage } from '../chats/chat.service.js';
import { rooms } from '../spaces/rooms.js';
import { isHere } from '../spaces/here.js';

/**
 * A post sent to a friend in private, or into a room where I am right now. Only public posts travel:
 * a post for friends or followers stays where its author put it.
 */
const api = createApi('Tweets', '/api/v1/tweets');
export default api;

async function snapshot(user, tweetId) {
  const { t } = await load(user, tweetId);
  if (t.audience !== 'public' || t.repostOf) throw new AppError('PRIVACY_RESTRICTED');
  const [author, image] = await Promise.all([
    User.findById(t.user).select('displayName avatarUrl').lean(),
    t.media.length ? Media.findOne({ _id: { $in: t.media }, kind: 'image' }).select('url').lean() : null,
  ]);
  return { id: String(t._id), text: t.text.slice(0, 280), author: { id: String(t.user), name: author?.displayName ?? '', avatarUrl: author?.avatarUrl ?? null }, imageUrl: image?.url ?? null, video: !image && t.media.length > 0 };
}

/** The public rooms I have open right now, the only rooms a post can go into. */
export async function roomsHere(userId) {
  const mine = await rooms.Member.find({ user: userId, state: 'active' }).sort({ _id: -1 }).limit(200).select('space').lean();
  const here = [];
  for (const m of mine) if (await isHere(m.space, userId)) here.push(m.space);
  if (!here.length) return [];
  return (await rooms.Space.find({ _id: { $in: here }, status: 'active' }).select('name imageUrl').lean()).map((r) => ({ id: String(r._id), name: r.name, imageUrl: r.imageUrl ?? null }));
}

api.route({
  method: 'get', path: '/share/rooms', summary: 'Rooms I am inside now, where I may share a post', response: z.array(z.object({ id: z.string(), name: z.string(), imageUrl: z.string().nullable() })),
  handler: ({ user }) => roomsHere(user._id),
});

api.route({
  method: 'post', path: '/:id/share', summary: 'Send a public post to a friend in private, or into a room I am inside now', limit: [30, 600], params: z.object({ id }),
  body: z.object({ userId: id.optional(), roomId: id.optional() }).refine((b) => Boolean(b.userId) !== Boolean(b.roomId), 'one place'), response: ok,
  handler: async ({ user, params, body }) => {
    const tweet = await snapshot(user, params.id);
    const input = { clientId: crypto.randomUUID(), type: 'text', text: tweet.text || '📝', mentions: [], announcement: false };
    if (body.userId) {
      const conv = await openConversation(user, body.userId);
      await sendMessage(user, conv._id, input, { type: 'tweet', tweet });
    } else {
      if (!await isHere(body.roomId, user._id)) throw new AppError('NOT_IN_ROOM');
      await rooms.send(user, body.roomId, input, { type: 'tweet', tweet });
    }
    return OK;
  },
});

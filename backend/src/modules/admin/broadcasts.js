import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, id } from '../../lib/http.js';
import { logger } from '../../lib/infra.js';
import { AppError } from '../../config/errors.js';
import { notify } from '../notifications/notifications.service.js';
import { User } from '../users/user.model.js';
import { rooms } from '../spaces/rooms.js';
import { audit } from './admin.service.js';

/**
 * One message from the team to everyone: to every account as a notification (and a push), or into every public room
 * as a card in the middle of the chat. It goes out in the background, in batches, and the dashboard follows it.
 */
const broadcastSchema = new mongoose.Schema({
  target: { type: String, enum: ['users', 'rooms'], required: true },
  title: { type: String, default: '' }, text: { type: String, required: true },
  lang: { type: String, enum: ['all', 'ar', 'en'], default: 'all' },
  by: mongoose.Schema.Types.ObjectId, byEmail: String,
  status: { type: String, enum: ['sending', 'done', 'failed'], default: 'sending' },
  total: { type: Number, default: 0 }, sent: { type: Number, default: 0 }, finishedAt: { type: Date, default: null },
}, { timestamps: true, collection: 'broadcasts' });
export const Broadcast = mongoose.model('Broadcast', broadcastSchema);

const BATCH = 200;

export async function deliverBroadcast(broadcastId) {
  const b = await Broadcast.findById(broadcastId).lean();
  if (!b || b.status !== 'sending') return;
  try {
    let sent = 0;
    if (b.target === 'users') {
      const filter = { status: 'active', ...(b.lang !== 'all' && { lang: b.lang }) };
      await Broadcast.updateOne({ _id: b._id }, { total: await User.countDocuments(filter) });
      for await (const u of User.find(filter).select('_id').lean().cursor()) {
        await notify({ user: u._id, kind: 'announcement', data: { event: 'broadcast', title: b.title || null, text: b.title ? `${b.title}: ${b.text}` : b.text, body: b.text, route: '/notifications' } });
        sent += 1;
        if (sent % BATCH === 0) await Broadcast.updateOne({ _id: b._id }, { sent });
      }
    } else {
      const filter = { status: 'active', ...(b.lang !== 'all' && { language: b.lang }) };
      await Broadcast.updateOne({ _id: b._id }, { total: await rooms.Space.countDocuments(filter) });
      for await (const space of rooms.Space.find(filter).lean().cursor()) {
        await rooms.systemMessage(space, null, 'broadcast', { title: b.title || null, text: b.text });
        sent += 1;
        if (sent % BATCH === 0) await Broadcast.updateOne({ _id: b._id }, { sent });
      }
    }
    await Broadcast.updateOne({ _id: b._id }, { sent, status: 'done', finishedAt: new Date() });
  } catch (err) {
    logger.error({ err, broadcast: String(b._id) }, 'broadcast stopped');
    await Broadcast.updateOne({ _id: b._id }, { status: 'failed', finishedAt: new Date() });
  }
}

const api = createApi('Admin broadcasts', '/api/v1/admin/broadcasts');
export default api;
const Dto = z.object({ id: z.string(), target: z.string(), title: z.string(), text: z.string(), lang: z.string(), status: z.string(), total: z.number(), sent: z.number(), byEmail: z.string().nullable(), createdAt: z.string(), finishedAt: z.string().nullable() });
const toDto = (b) => ({ id: String(b._id), target: b.target, title: b.title, text: b.text, lang: b.lang, status: b.status, total: b.total, sent: b.sent, byEmail: b.byEmail ?? null, createdAt: b.createdAt.toISOString(), finishedAt: b.finishedAt?.toISOString() ?? null });

api.route({
  method: 'post', path: '/', auth: 'admin', permission: 'broadcast.send', summary: 'Send one message to every account or into every room', status: 201, limit: [10, 3600],
  body: z.object({ target: z.enum(['users', 'rooms']), title: z.string().trim().max(80).default(''), text: z.string().trim().min(2).max(1000), lang: z.enum(['all', 'ar', 'en']).default('all') }),
  response: Dto,
  handler: async (ctx) => {
    const b = await Broadcast.create({ ...ctx.body, by: ctx.admin._id, byEmail: ctx.admin.email });
    await audit(ctx, 'broadcast.send', { targetType: 'broadcast', targetId: String(b._id), after: ctx.body });
    setImmediate(() => { deliverBroadcast(b._id).catch(() => {}); });
    return toDto(b.toObject());
  },
});
api.route({
  method: 'get', path: '/', auth: 'admin', permission: 'broadcast.send', summary: 'The last messages to everyone, and how far each went', response: z.array(Dto),
  handler: async () => (await Broadcast.find().sort({ _id: -1 }).limit(50).lean()).map(toDto),
});
api.route({
  method: 'get', path: '/:id', auth: 'admin', permission: 'broadcast.send', summary: 'One message to everyone', params: z.object({ id }), response: Dto,
  handler: async ({ params }) => { const b = await Broadcast.findById(params.id).lean(); if (!b) throw new AppError('NOT_FOUND'); return toDto(b); },
});

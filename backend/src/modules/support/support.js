import crypto from 'node:crypto';
import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, cursorFilter, id, OK, ok, page, pageQuery, paginate } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { redis, sameId } from '../../lib/infra.js';
import { emitTo, emitToUser } from '../../lib/bus.js';
import { getSettings } from '../settings/settings.js';
import { Catalog, Item, view } from '../catalog/catalog.js';
import { claimMedia, Media } from '../media/media.service.js';
import { MediaDto, toMedia } from '../media/media.routes.js';
import { Admin, can } from '../auth/auth.models.js';
import { User } from '../users/user.model.js';
import { notify } from '../notifications/notifications.service.js';
import { audit } from '../admin/admin.service.js';

const { Schema } = mongoose;
const oid = Schema.Types.ObjectId;
const ticketSchema = new Schema({
  number: { type: String, unique: true }, user: { type: oid, ref: 'User', required: true }, category: String, subject: String,
  status: { type: String, enum: ['open', 'pending', 'closed'], default: 'open' }, // open: waits for us, pending: waits for the user
  priority: { type: String, enum: ['low', 'normal', 'high', 'urgent'], default: 'normal' }, agent: { type: oid, ref: 'Admin', default: null }, escalated: { type: Boolean, default: false },
  firstReplyAt: Date, lastMessageAt: { type: Date, default: Date.now }, closedAt: Date, rating: { type: Number, default: null }, ratingNote: String, userReadAt: Date, agentReadAt: Date,
}, { timestamps: true, collection: 'support_tickets' });
ticketSchema.index({ user: 1, _id: -1 }); ticketSchema.index({ status: 1, agent: 1, lastMessageAt: -1, _id: -1 });
export const Ticket = mongoose.model('SupportTicket', ticketSchema);
const messageSchema = new Schema({ ticket: { type: oid, required: true }, from: { type: String, enum: ['user', 'agent', 'system'] }, admin: { type: oid, ref: 'Admin', default: null }, text: { type: String, default: '' }, media: { type: oid, default: null }, internal: { type: Boolean, default: false }, clientId: String }, { timestamps: true, collection: 'support_messages' });
messageSchema.index({ ticket: 1, _id: 1 });
messageSchema.index({ ticket: 1, clientId: 1 }, { unique: true, partialFilterExpression: { clientId: { $type: 'string' } } });
const TicketMessage = mongoose.model('SupportMessage', messageSchema);

const seen = (adminId) => redis.set(`agent:${adminId}`, '1', 'EX', 60);
const typing = (who, ticketId) => redis.set(`typing:${who}:${ticketId}`, '1', 'EX', 5);
const TicketDto = z.object({ id: z.string(), number: z.string(), category: z.string(), subject: z.string(), status: z.string(), priority: z.string(), escalated: z.boolean(), agent: z.object({ id: z.string(), name: z.string(), online: z.boolean() }).nullable(), rating: z.number().nullable(), unread: z.boolean(), lastMessageAt: z.string(), createdAt: z.string(), user: z.object({ id: z.string(), displayName: z.string(), publicId: z.string() }).nullable() });
async function toTickets(rows, side) {
  const [agents, users] = await Promise.all([Admin.find({ _id: { $in: rows.map((t) => t.agent).filter(Boolean) } }).select('name').lean(), User.find({ _id: { $in: rows.map((t) => t.user) } }).select('displayName publicId').lean()]);
  const online = new Map(await Promise.all(agents.map(async (a) => [String(a._id), Boolean(await redis.exists(`agent:${a._id}`))])));
  return rows.map((t) => {
    const a = agents.find((x) => sameId(x._id, t.agent)); const u = users.find((x) => sameId(x._id, t.user)); const read = side === 'user' ? t.userReadAt : t.agentReadAt;
    return { id: t._id, number: t.number, category: t.category, subject: t.subject, status: t.status, priority: t.priority, escalated: t.escalated, agent: a ? { id: a._id, name: a.name, online: online.get(String(a._id)) } : null, rating: t.rating, unread: !read || read < t.lastMessageAt, lastMessageAt: t.lastMessageAt, createdAt: t.createdAt, user: u ? { id: u._id, displayName: u.displayName, publicId: u.publicId } : null };
  });
}
const MessageDto = z.object({ id: z.string(), from: z.string(), agentName: z.string().nullable(), text: z.string(), media: MediaDto.nullable(), internal: z.boolean(), createdAt: z.string() });
async function toMessages(rows) {
  const [media, admins] = await Promise.all([Media.find({ _id: { $in: rows.map((m) => m.media).filter(Boolean) } }).lean(), Admin.find({ _id: { $in: rows.map((m) => m.admin).filter(Boolean) } }).select('name').lean()]);
  return rows.map((m) => { const f = media.find((x) => sameId(x._id, m.media)); return { id: m._id, from: m.from, agentName: admins.find((a) => sameId(a._id, m.admin))?.name ?? null, text: m.text, media: f ? toMedia(f) : null, internal: m.internal, createdAt: m.createdAt }; });
}
const Thread = z.object({ ticket: TicketDto, messages: z.array(MessageDto), hasMore: z.boolean(), otherTyping: z.boolean(), otherReadAt: z.string().nullable() });
async function thread(t, side, before) {
  const rows = await TicketMessage.find({ ticket: t._id, ...(side === 'user' && { internal: false }), ...(before && { _id: { $lt: before } }) }).sort({ _id: -1 }).limit(51).lean();
  const field = side === 'user' ? 'userReadAt' : 'agentReadAt';
  const fresh = await Ticket.findByIdAndUpdate(t._id, { [field]: new Date() }, { returnDocument: 'after', timestamps: false }).lean();
  return { ticket: (await toTickets([fresh], side))[0], messages: await toMessages(rows.slice(0, 50).reverse()), hasMore: rows.length > 50, otherTyping: Boolean(await redis.exists(`typing:${side === 'user' ? 'agent' : 'user'}:${t._id}`)), otherReadAt: (side === 'user' ? fresh.agentReadAt : fresh.userReadAt) ?? null };
}

const api = createApi('Customer Support', '/api/v1/support');
export default api;
const byId = z.object({ id });
const Body = z.object({ text: z.string().trim().max(4000).default(''), mediaId: id.optional(), clientId: z.string().regex(/^[A-Za-z0-9_-]{8,64}$/) }).refine((m) => m.text || m.mediaId, 'text or mediaId is required');
const mine = async (user, ticketId) => { const t = await Ticket.findOne({ _id: ticketId, user: user._id }).lean(); if (!t) throw new AppError('NOT_FOUND'); return t; };
async function addUserMessage(user, t, body) {
  const media = body.mediaId ? await claimMedia(user._id, body.mediaId, 'support') : null;
  const before = await TicketMessage.findOneAndUpdate({ ticket: t._id, clientId: body.clientId }, { $setOnInsert: { _id: new mongoose.Types.ObjectId(), from: 'user', text: body.text, media: media?._id ?? null } }, { upsert: true }).lean();
  if (!before) await Ticket.updateOne({ _id: t._id }, { status: 'open', lastMessageAt: new Date(), userReadAt: new Date() });
  emitTo('staff:support', 'support:inbox', { ticketId: String(t._id) });
}
api.route({ method: 'get', path: '/categories', summary: 'Kinds of problems', response: z.array(Item), handler: async () => (await Catalog['support-categories'].find({ active: true, archived: false }).sort({ order: 1 }).lean()).map(view) });
api.route({ method: 'get', path: '/tickets', summary: 'My tickets', query: pageQuery(), response: page(TicketDto), handler: async ({ user, query }) => { const p = paginate(await Ticket.find({ user: user._id, ...cursorFilter(query.cursor, 'lastMessageAt') }).sort({ lastMessageAt: -1, _id: -1 }).limit(query.limit + 1).lean(), query.limit, 'lastMessageAt'); return { nextCursor: p.nextCursor, items: await toTickets(p.items, 'user') }; } });
api.route({
  method: 'post', path: '/tickets', summary: 'Contact support', status: 201, limit: [10, 3600], body: Body.safeExtend({ category: z.string().max(40), subject: z.string().trim().min(3).max(120) }), response: Thread,
  handler: async ({ user, body }) => {
    const { support } = await getSettings();
    const category = await Catalog['support-categories'].findOne({ key: body.category, active: true, archived: false }).lean();
    if (!category) throw new AppError('NOT_AVAILABLE');
    if (await Ticket.countDocuments({ user: user._id, status: { $ne: 'closed' } }) >= support.maxOpenPerUser) throw new AppError('LIMIT_REACHED', { max: support.maxOpenPerUser });
    const t = (await Ticket.create({ number: `S-${crypto.randomInt(10_000_000, 100_000_000)}`, user: user._id, category: body.category, subject: body.subject, priority: category.priority })).toObject();
    await addUserMessage(user, t, body);
    for (const a of await Admin.find({ role: 'support', active: true, user: { $ne: null } }).select('user').lean()) await notify({ user: a.user, kind: 'support', data: { event: 'support_new', route: `/team/support/${t._id}` } });
    const auto = user.lang === 'en' ? support.autoReplyEn : support.autoReplyAr;
    if (auto) await TicketMessage.create({ ticket: t._id, from: 'system', text: auto });
    return thread(t, 'user');
  },
});
api.route({ method: 'get', path: '/tickets/:id', summary: 'A ticket and its messages', params: byId, query: z.object({ before: id.optional() }), response: Thread, handler: async ({ user, params, query }) => thread(await mine(user, params.id), 'user', query.before) });
api.route({ method: 'post', path: '/tickets/:id/messages', summary: 'Write in my ticket', limit: [30, 60], params: byId, body: Body, response: Thread, handler: async ({ user, params, body }) => { const t = await mine(user, params.id); if (t.status === 'closed') throw new AppError('TICKET_CLOSED'); await addUserMessage(user, t, body); return thread(t, 'user'); } });
api.route({ method: 'post', path: '/tickets/:id/typing', summary: 'I am typing', limit: [60, 60], params: byId, response: ok, handler: async ({ user, params }) => { const t = await mine(user, params.id); await typing('user', t._id); return OK; } });
api.route({ method: 'post', path: '/tickets/:id/close', summary: 'My problem is solved', params: byId, response: ok, handler: async ({ user, params }) => { const t = await mine(user, params.id); await Ticket.updateOne({ _id: t._id }, { status: 'closed', closedAt: new Date() }); return OK; } });
api.route({ method: 'post', path: '/tickets/:id/reopen', summary: 'Reopen within 14 days', params: byId, response: ok, handler: async ({ user, params }) => { await mine(user, params.id); if (!await Ticket.findOneAndUpdate({ _id: params.id, status: 'closed', closedAt: { $gt: new Date(Date.now() - 14 * 864e5) } }, { status: 'open', closedAt: null, rating: null, lastMessageAt: new Date() })) throw new AppError('CONFLICT'); return OK; } });
api.route({ method: 'post', path: '/tickets/:id/rate', summary: 'Rate the help I got', params: byId, body: z.object({ rating: z.number().int().min(1).max(5), note: z.string().trim().max(500).default('') }), response: ok, handler: async ({ user, params, body }) => { await mine(user, params.id); if (!await Ticket.findOneAndUpdate({ _id: params.id, status: 'closed', rating: null }, { rating: body.rating, ratingNote: body.note })) throw new AppError('CONFLICT'); return OK; } });

// ---------- Team ----------
const admin = createApi('Admin support', '/api/v1/admin/support');
export { admin as adminSupport };
const manager = (a) => can(a, 'support.manage');
/** An agent opens only tickets given to them, or ones nobody has taken. Managers open all. */
const allowed = (a) => (manager(a) ? {} : { $or: [{ agent: a._id }, { agent: null }] });
const open = async (a, ticketId) => { const t = await Ticket.findOne({ _id: ticketId, ...allowed(a) }).lean(); if (!t) throw new AppError('NOT_FOUND'); return t; };
admin.route({
  method: 'get', path: '/tickets', auth: 'admin', permission: 'support.read', summary: 'Ticket queue', query: pageQuery(100).extend({ status: z.enum(['open', 'pending', 'closed']).default('open'), mine: z.enum(['true']).optional(), priority: z.enum(['low', 'normal', 'high', 'urgent']).optional(), category: z.string().max(40).optional() }), response: page(TicketDto),
  handler: async ({ admin: a, query }) => { await seen(a._id); const f = { status: query.status, ...(query.priority && { priority: query.priority }), ...(query.category && { category: query.category }), ...(query.mine && { agent: a._id }) }; const p = paginate(await Ticket.find({ $and: [f, allowed(a), cursorFilter(query.cursor, 'lastMessageAt')] }).sort({ lastMessageAt: -1, _id: -1 }).limit(query.limit + 1).lean(), query.limit, 'lastMessageAt'); return { nextCursor: p.nextCursor, items: await toTickets(p.items, 'agent') }; },
});
admin.route({ method: 'get', path: '/tickets/:id', auth: 'admin', permission: 'support.read', summary: 'Open a ticket', params: byId, query: z.object({ before: id.optional() }), response: Thread, handler: async ({ admin: a, params, query }) => { await seen(a._id); return thread(await open(a, params.id), 'agent', query.before); } });
admin.route({
  method: 'post', path: '/tickets/:id/messages', auth: 'admin', permission: 'support.read', summary: 'Reply, or write an internal note', params: byId, body: z.object({ text: z.string().trim().min(1).max(4000), internal: z.boolean().default(false) }), response: Thread,
  handler: async ({ admin: a, params, body }) => {
    await seen(a._id);
    const t = await open(a, params.id);
    if (t.status === 'closed' && !body.internal) throw new AppError('TICKET_CLOSED');
    await TicketMessage.create({ ticket: t._id, from: 'agent', admin: a._id, text: body.text, internal: body.internal });
    if (!body.internal) {
      // The first person to answer takes the ticket.
      await Ticket.updateOne({ _id: t._id }, [{ $set: { status: 'pending', lastMessageAt: '$$NOW', agentReadAt: '$$NOW', firstReplyAt: { $ifNull: ['$firstReplyAt', '$$NOW'] }, agent: { $ifNull: ['$agent', a._id] } } }], { updatePipeline: true });
      emitToUser(t.user, 'support:message', { ticketId: String(t._id) });
      await notify({ user: t.user, kind: 'support', data: { event: 'support_reply', route: `/support/${t._id}` } });
    }
    return thread(t, 'agent');
  },
});
admin.route({ method: 'post', path: '/tickets/:id/typing', auth: 'admin', permission: 'support.read', summary: 'The agent is typing', params: byId, response: ok, handler: async ({ admin: a, params }) => { const t = await open(a, params.id); await typing('agent', t._id); emitToUser(t.user, 'support:typing', { ticketId: String(t._id) }); return OK; } });
admin.route({
  method: 'patch', path: '/tickets/:id', auth: 'admin', permission: 'support.read', summary: 'Assign, change priority or category, escalate, close, reopen', params: byId, body: z.strictObject({ agentId: id.nullable(), priority: z.enum(['low', 'normal', 'high', 'urgent']), category: z.string().max(40), escalated: z.boolean(), status: z.enum(['open', 'pending', 'closed']) }).partial(), response: TicketDto,
  handler: async (ctx) => {
    const { admin: a, body } = ctx;
    const t = await open(a, ctx.params.id);
    const { agentId, ...set } = body;
    if (agentId !== undefined) {
      if (!manager(a) && !(agentId && sameId(agentId, a._id))) throw new AppError('FORBIDDEN'); // agents may only take a ticket themselves
      const next = agentId && await Admin.findOne({ _id: agentId, active: true }).lean();
      if (agentId && (!next || !can(next, 'support.read'))) throw new AppError('NOT_FOUND');
      set.agent = agentId;
    }
    if (set.escalated) Object.assign(set, { priority: 'urgent', agent: null });
    if (set.status) set.closedAt = set.status === 'closed' ? new Date() : null;
    await Ticket.updateOne({ _id: t._id }, set);
    await audit(ctx, 'support.update', { targetType: 'ticket', targetId: String(t._id), before: Object.fromEntries(Object.keys(set).map((k) => [k, t[k]])), after: set });
    emitToUser(t.user, 'support:message', { ticketId: String(t._id) });
    return (await toTickets([await Ticket.findById(t._id).lean()], 'agent'))[0];
  },
});
admin.route({ method: 'get', path: '/replies', auth: 'admin', permission: 'support.read', summary: 'Saved replies', response: z.array(Item), handler: async () => (await Catalog['saved-replies'].find({ active: true, archived: false }).sort({ order: 1 }).lean()).map(view) });
admin.route({
  method: 'get', path: '/performance', auth: 'admin', permission: 'support.manage', summary: 'Agents: tickets, first reply time and ratings', query: z.object({ days: z.coerce.number().int().min(1).max(365).default(30) }), response: z.array(z.object({ agentId: z.string(), name: z.string(), online: z.boolean(), tickets: z.number(), closed: z.number(), firstReplyMinutes: z.number().nullable(), rating: z.number().nullable() })),
  handler: async ({ query }) => {
    const [rows, agents] = await Promise.all([Ticket.aggregate([{ $match: { createdAt: { $gt: new Date(Date.now() - query.days * 864e5) }, agent: { $ne: null } } }, { $group: { _id: '$agent', tickets: { $sum: 1 }, closed: { $sum: { $cond: [{ $eq: ['$status', 'closed'] }, 1, 0] } }, ms: { $avg: { $subtract: ['$firstReplyAt', '$createdAt'] } }, rating: { $avg: '$rating' } } }]), Admin.find({ active: true }).lean()]);
    return Promise.all(agents.filter((a) => can(a, 'support.read')).map(async (a) => { const r = rows.find((x) => sameId(x._id, a._id)); return { agentId: a._id, name: a.name, online: Boolean(await redis.exists(`agent:${a._id}`)), tickets: r?.tickets ?? 0, closed: r?.closed ?? 0, firstReplyMinutes: r?.ms == null ? null : Math.round(r.ms / 60_000), rating: r?.rating == null ? null : Math.round(r.rating * 10) / 10 }; }));
  },
});

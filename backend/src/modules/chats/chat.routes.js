import { z } from 'zod';
import { createApi, cursorFilter, id, OK, ok, page, pageQuery, paginate } from '../../lib/http.js';
import { escapeRegex, foldText } from '../../lib/names.js';
import { Conversation, Message } from './chat.models.js';
import { ConversationDto, MessageDto, SendInput, toConversations, toMessages } from './chat.dto.js';
import { MediaDto, toMedia } from '../media/media.routes.js';
import * as chat from './chat.service.js';
import { Sealed } from './e2e.js';

const api = createApi('Private Chats', '/api/v1/chats');
export default api;

const byId = z.object({ id });
const byMessage = z.object({ id, messageId: id });
const one = async (user, conv) => (await toConversations(user._id, [conv]))[0];
const oneMessage = async (user, m) => (await toMessages(user._id, [m]))[0];

api.route({
  method: 'get', path: '/', summary: 'Conversations, newest first',
  query: pageQuery().extend({ view: z.enum(['all', 'pinned', 'archived', 'unread']).default('all') }), response: page(ConversationDto),
  handler: async ({ user, query }) => {
    const member = { user: user._id, ...{ all: { archived: false }, pinned: { pinned: true, archived: false }, archived: { archived: true }, unread: { unread: { $gt: 0 } } }[query.view] };
    const rows = await Conversation.find({
      members: { $elemMatch: member },
      // Empty or cleared chats stay out of the list until something is said.
      $expr: { $gt: ['$lastSeq', { $first: { $map: { input: { $filter: { input: '$members', cond: { $eq: ['$$this.user', user._id] } } }, in: '$$this.clearedSeq' } } }] },
      ...cursorFilter(query.cursor, 'lastMessageAt'),
    }).sort({ lastMessageAt: -1, _id: -1 }).limit(query.limit + 1).lean();
    const { items, nextCursor } = paginate(rows, query.limit, 'lastMessageAt');
    return { items: await toConversations(user._id, items), nextCursor };
  },
});

api.route({
  method: 'get', path: '/unread-count', summary: 'Unread total for the tab badge (muted chats excluded)',
  response: z.object({ messages: z.number(), conversations: z.number() }),
  handler: async ({ user }) => {
    const [row] = await Conversation.aggregate([
      { $match: { 'members.user': user._id } }, { $unwind: '$members' },
      { $match: { 'members.user': user._id, 'members.unread': { $gt: 0 }, 'members.archived': false, $or: [{ 'members.mutedUntil': null }, { 'members.mutedUntil': { $lte: new Date() } }] } },
      { $group: { _id: null, messages: { $sum: '$members.unread' }, conversations: { $sum: 1 } } },
    ]);
    return { messages: row?.messages ?? 0, conversations: row?.conversations ?? 0 };
  },
});

api.route({
  method: 'post', path: '/', summary: 'Open (or find) the chat with a user', limit: [60, 3600],
  body: z.object({ userId: id }), response: ConversationDto,
  handler: async ({ user, body }) => one(user, await chat.openConversation(user, body.userId)),
});

api.route({
  method: 'get', path: '/search', summary: 'Search my messages', limit: [60, 60],
  description: 'Ignores Arabic diacritics and alef/hamza forms.',
  query: pageQuery(30).extend({ q: z.string().trim().min(2).max(80), conversationId: id.optional() }), response: page(MessageDto),
  handler: async ({ user, query }) => {
    const convs = query.conversationId
      ? [await chat.getConversation(user._id, query.conversationId)]
      : await Conversation.find({ 'members.user': user._id }).sort({ lastMessageAt: -1 }).limit(200).lean();
    const key = foldText(query.q);
    if (!convs.length || !key) return { items: [], nextCursor: null };
    const rows = await Message.find({
      $and: [{ $or: convs.map((c) => chat.visible(c, user._id)) }, cursorFilter(query.cursor, '_id')],
      deletedAt: null, searchKey: { $regex: escapeRegex(key) },
    }).sort({ _id: -1 }).limit(query.limit + 1).lean();
    const { items, nextCursor } = paginate(rows, query.limit, '_id');
    return { items: await toMessages(user._id, items), nextCursor };
  },
});

api.route({
  method: 'get', path: '/:id', summary: 'One conversation', params: byId, response: ConversationDto,
  handler: async ({ user, params }) => one(user, await chat.getConversation(user._id, params.id)),
});

api.route({
  method: 'patch', path: '/:id', summary: 'Archive, pin or mute for me',
  params: byId, body: z.strictObject({ archived: z.boolean(), pinned: z.boolean(), mutedUntil: z.iso.datetime().nullable().transform((v) => v && new Date(v)) }).partial(),
  response: ConversationDto,
  handler: async ({ user, params, body }) => one(user, await chat.updateMember(user, params.id, body)),
});

api.route({
  method: 'delete', path: '/:id', summary: 'Delete the chat for me; optionally erase my messages for both', params: byId, body: z.object({ eraseMine: z.boolean().default(false) }), response: ok,
  handler: async ({ user, params, body }) => {
    await chat.clearConversation(user, params.id, body.eraseMine);
    return OK;
  },
});

api.route({
  method: 'put', path: '/:id/disappearing', summary: 'Disappearing messages timer (0 = off)', params: byId,
  body: z.object({ seconds: z.union([z.literal(0), z.number().int().min(30).max(90 * 86400)]) }), response: ConversationDto,
  handler: async ({ user, params, body }) => one(user, await chat.setDisappearing(user, params.id, body.seconds)),
});

api.route({
  method: 'get', path: '/:id/messages', summary: 'Messages by order number, newest first',
  description: 'Use `before` to scroll up. After reconnecting use `after` with the last `seq` you have, and repeat until `hasMore` is false; that direction is oldest first.',
  params: byId,
  query: z.object({ before: z.coerce.number().int().positive().optional(), after: z.coerce.number().int().min(0).optional(), limit: z.coerce.number().int().min(1).max(100).default(40) }),
  response: z.object({ items: z.array(MessageDto), hasMore: z.boolean() }),
  handler: async ({ user, params, query }) => {
    const conv = await chat.getConversation(user._id, params.id);
    const base = chat.visible(conv, user._id);
    const floor = base.seq.$gt;
    const forward = query.after !== undefined;
    const seq = forward ? { $gt: Math.max(floor, query.after) } : { $gt: floor, ...(query.before && { $lt: query.before }) };
    const rows = await Message.find({ ...base, seq }).sort({ seq: forward ? 1 : -1 }).limit(query.limit + 1).lean();
    return { items: await toMessages(user._id, rows.slice(0, query.limit)), hasMore: rows.length > query.limit };
  },
});

api.route({
  method: 'get', path: '/:id/pinned', summary: 'Pinned messages', params: byId, response: z.array(MessageDto),
  handler: async ({ user, params }) => {
    const conv = await chat.getConversation(user._id, params.id);
    return toMessages(user._id, await Message.find({ ...chat.visible(conv, user._id), pinnedAt: { $type: 'date' } }).sort({ pinnedAt: -1 }).lean());
  },
});

api.route({
  method: 'get', path: '/:id/media', summary: 'Shared media and files', params: byId,
  query: pageQuery().extend({ kind: z.enum(['visual', 'audio', 'document']).default('visual') }), response: page(MessageDto),
  handler: async ({ user, params, query }) => {
    const conv = await chat.getConversation(user._id, params.id);
    const type = { visual: ['image', 'video'], audio: ['voice', 'audio'], document: ['document'] }[query.kind];
    const rows = await Message.find({ ...chat.visible(conv, user._id), type: { $in: type }, deletedAt: null, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean();
    const { items, nextCursor } = paginate(rows, query.limit, '_id');
    return { items: await toMessages(user._id, items), nextCursor };
  },
});

api.route({
  method: 'post', path: '/:id/messages', summary: 'Send a message (same rules as the socket event message:send)',
  params: byId, body: SendInput, response: MessageDto,
  handler: async ({ user, params, body }) => oneMessage(user, (await chat.sendMessage(user, params.id, body)).message),
});

api.route({
  method: 'post', path: '/:id/forward', summary: 'Forward messages to other chats', params: byId, limit: [20, 60],
  body: z.object({ messageIds: z.array(id).min(1).max(20), to: z.array(id).min(1).max(5) }), response: z.object({ sent: z.number() }),
  handler: async ({ user, params, body }) => ({ sent: await chat.forwardMessages(user, params.id, body.messageIds, body.to) }),
});

api.route({
  method: 'post', path: '/:id/messages/delete', summary: 'Delete one or many messages', params: byId,
  body: z.object({ messageIds: z.array(id).min(1).max(100), scope: z.enum(['me', 'everyone']) }), response: ok,
  handler: async ({ user, params, body }) => {
    await chat.deleteMessages(user, params.id, body.messageIds, body.scope);
    return OK;
  },
});

api.route({
  method: 'patch', path: '/:id/messages/:messageId', summary: 'Edit my message', params: byMessage,
  body: z.union([z.strictObject({ text: z.string().trim().min(1).max(20000) }), z.strictObject({ sealed: Sealed })]), response: MessageDto,
  handler: async ({ user, params, body }) => oneMessage(user, await chat.editMessage(user, params.id, params.messageId, body.text ?? '', body.sealed ?? null)),
});

api.route({
  method: 'put', path: '/:id/messages/:messageId/reaction', summary: 'React, or remove my reaction with null', params: byMessage,
  body: z.object({ emoji: z.string().max(32).regex(/^\p{RGI_Emoji}$/v).nullable() }), response: MessageDto,
  handler: async ({ user, params, body }) => oneMessage(user, await chat.react(user, params.id, params.messageId, body.emoji)),
});

api.route({
  method: 'put', path: '/:id/messages/:messageId/pin', summary: 'Pin or unpin for both sides', params: byMessage,
  body: z.object({ pinned: z.boolean() }), response: MessageDto,
  handler: async ({ user, params, body }) => oneMessage(user, await chat.pinMessage(user, params.id, params.messageId, body.pinned)),
});

api.route({
  method: 'post', path: '/:id/messages/:messageId/open', summary: 'Open a view-once photo or video; works one time', params: byMessage, response: MediaDto,
  handler: async ({ user, params }) => toMedia(await chat.openOnce(user, params.id, params.messageId)),
});

api.route({
  method: 'post', path: '/:id/messages/:messageId/viewed', summary: 'An encrypted view-once photo or video was opened on the phone', params: byMessage, response: ok,
  handler: async ({ user, params }) => { await chat.markViewed(user, params.id, params.messageId); return OK; },
});

api.route({
  method: 'post', path: '/:id/read', summary: 'Mark as read up to an order number', params: byId,
  body: z.object({ seq: z.number().int().min(0) }), response: z.object({ seq: z.number(), unread: z.number() }),
  handler: ({ user, params, body }) => chat.markReceipt(user, params.id, 'read', body.seq),
});

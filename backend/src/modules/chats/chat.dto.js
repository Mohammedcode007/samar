import { z } from 'zod';
import { id } from '../../lib/http.js';
import { sameId } from '../../lib/infra.js';
import { Media } from '../media/media.service.js';
import { MediaDto, toMedia } from '../media/media.routes.js';
import { UserCard, cardMap } from '../users/users.dto.js';
import { User } from '../users/user.model.js';
import { PollDto, PollInput, pollMap } from '../polls/polls.js';
import { MESSAGE_TYPES, Message } from './chat.models.js';
import { Sealed } from './e2e.js';

export const style = z.object({ bold: z.boolean().optional(), italic: z.boolean().optional(), color: z.string().regex(/^#[0-9a-fA-F]{6}$/).optional() });
export const location = z.object({ lat: z.number().min(-90).max(90), lng: z.number().min(-180).max(180), label: z.string().trim().max(120).optional() });

/** One schema for sending over REST and over Socket.IO. */
export const SendInput = z.strictObject({
  clientId: z.string().regex(/^[A-Za-z0-9_-]{8,64}$/).describe('Unique id made by the app; resending the same one is safe'),
  type: z.enum([...MESSAGE_TYPES, 'sealed']).describe('sealed: encrypted on the phone; what it is, only the two phones know'),
  text: z.string().max(20000).default(''),
  style: style.optional(),
  mediaId: id.optional(),
  location: location.optional(),
  contactId: id.optional(),
  replyTo: id.optional(),
  sticker: z.object({ packId: id, index: z.number().int().min(0).max(200) }).optional(),
  poll: PollInput.optional(),
  sealed: Sealed.optional(),
  sealedKind: z.enum(['image', 'video', 'voice', 'audio']).optional().describe('An encrypted file: what it is, so the team\'s switches apply; the server cannot see it'),
  viewOnce: z.boolean().default(false).describe('Photos and videos only: the other person can open it one time'),
}).superRefine((m, ctx) => {
  const need = (cond, path) => { if (!cond) ctx.addIssue({ code: 'custom', path: [path], message: `required for type ${m.type}` }); };
  if (m.type === 'sealed') {
    need(m.sealed, 'sealed');
    need(!m.text && !m.style && !m.location && !m.contactId && !m.sticker && !m.poll, 'text'); // nothing readable next to it
    need(!m.mediaId === !m.sealedKind, 'sealedKind');
  } else if (m.sealed) need(false, 'type');
  if (m.type === 'sealed') return;
  if (m.type === 'text') need(m.text.trim().length > 0, 'text');
  else if (m.type === 'location') need(m.location, 'location');
  else if (m.type === 'contact') need(m.contactId, 'contactId');
  else if (m.type === 'sticker') need(m.sticker, 'sticker');
  else if (m.type === 'poll') need(m.poll, 'poll');
  else need(m.mediaId, 'mediaId');
  if (m.viewOnce) need(['image', 'video'].includes(m.type), 'type');
});

const Preview = z.object({ id: z.string(), type: z.string(), text: z.string(), senderId: z.string(), deleted: z.boolean() });
export const MessageDto = z.object({
  id: z.string(), conversationId: z.string(), seq: z.number(), clientId: z.string(), senderId: z.string(), type: z.string(),
  text: z.string(), style: style.nullable(), media: MediaDto.nullable(), location: location.nullable(), contact: UserCard.nullable(),
  sticker: z.string().nullable(), poll: PollDto.nullable(), gift: z.any(), invite: z.any(), tweet: z.any(), sealed: Sealed.nullable().describe('the phones open it'), viewOnce: z.boolean(), viewed: z.boolean(),
  replyTo: Preview.nullable(), forwarded: z.boolean(), system: z.object({ key: z.string(), value: z.any().optional() }).nullable(),
  reactions: z.array(z.object({ userId: z.string(), emoji: z.string() })),
  pinned: z.boolean(), edited: z.boolean(), deleted: z.boolean(), expiresAt: z.string().nullable(), createdAt: z.string(),
});

export async function toMessages(viewer, rows) {
  const pick = (key) => rows.map((m) => m[key]).filter(Boolean);
  const [media, contacts, replies, polls] = await Promise.all([
    Media.find({ _id: { $in: pick('media') } }).lean(),
    cardMap(viewer, pick('contact')),
    Message.find({ _id: { $in: pick('replyTo') }, hiddenFor: { $ne: viewer } }).lean(),
    pollMap(viewer, pick('poll')),
  ]);
  const mediaById = new Map(media.map((m) => [String(m._id), m]));
  const replyById = new Map(replies.map((m) => [String(m._id), m]));
  return rows.map((m) => {
    const gone = Boolean(m.deletedAt);
    // The address of a view-once file is only given by the "open" endpoint; an encrypted one is unreadable without the key anyway.
    const file = !gone && (!m.viewOnce || m.type === 'sealed') && mediaById.get(String(m.media));
    const reply = !gone && replyById.get(String(m.replyTo));
    return {
      id: m._id, conversationId: m.conversation, seq: m.seq, clientId: m.clientId, senderId: m.sender, type: m.type,
      text: gone ? '' : m.text,
      style: !gone && m.style && Object.keys(m.style).length ? m.style : null,
      media: file ? toMedia(file) : null,
      location: !gone && m.location?.lat != null ? m.location : null,
      contact: gone ? null : contacts.get(String(m.contact)) ?? null,
      replyTo: reply ? { id: reply._id, type: reply.type, text: reply.deletedAt ? '' : reply.text.slice(0, 140), senderId: reply.sender, deleted: Boolean(reply.deletedAt) } : null,
      sticker: gone ? null : m.sticker ?? null, poll: gone ? null : polls.get(String(m.poll)) ?? null, gift: gone ? null : m.gift ?? null, invite: m.type === 'invite' ? m.invite : null, tweet: gone || m.type !== 'tweet' ? null : m.tweet ?? null, sealed: gone || m.type !== 'sealed' ? null : m.sealed,
      viewOnce: Boolean(m.viewOnce), viewed: Boolean(m.viewedAt),
      forwarded: m.forwarded, system: m.type === 'system' ? m.system : null,
      reactions: gone ? [] : m.reactions.map((r) => ({ userId: r.user, emoji: r.emoji })),
      pinned: Boolean(m.pinnedAt), edited: Boolean(m.editedAt), deleted: gone, expiresAt: m.expiresAt, createdAt: m.createdAt,
    };
  });
}

export const ConversationDto = z.object({
  id: z.string(), peer: UserCard, lastMessage: MessageDto.nullable(), lastMessageAt: z.string(), unread: z.number(),
  archived: z.boolean(), pinned: z.boolean(), mutedUntil: z.string().nullable(), disappearingSeconds: z.number(),
  peerReadSeq: z.number().nullable().describe('null when that person turned read receipts off'), peerDeliveredSeq: z.number(),
});

export async function toConversations(viewer, rows) {
  const mine = (c) => c.members.find((m) => sameId(m.user, viewer));
  const peer = (c) => c.members.find((m) => !sameId(m.user, viewer));
  const peers = rows.map((c) => peer(c).user);
  const [cards, receipts, messages] = await Promise.all([
    cardMap(viewer, peers),
    User.find({ _id: { $in: [...peers, viewer] }, readReceipts: true }).distinct('_id'),
    Message.find({ _id: { $in: rows.map((c) => c.lastMessage).filter(Boolean) }, hiddenFor: { $ne: viewer } }).lean(),
  ]);
  const shared = new Set(receipts.map(String));
  if (!shared.has(String(viewer))) shared.clear(); // I hide mine, so I see nobody's
  const last = new Map((await toMessages(viewer, messages)).map((m) => [String(m.id), m]));
  return rows.map((c) => {
    const me = mine(c);
    const other = peer(c);
    const message = last.get(String(c.lastMessage));
    return {
      id: c._id, peer: cards.get(String(other.user)),
      lastMessage: message && message.seq > me.clearedSeq ? message : null,
      lastMessageAt: c.lastMessageAt, unread: me.unread, archived: me.archived, pinned: me.pinned, mutedUntil: me.mutedUntil,
      disappearingSeconds: c.disappearingSeconds,
      peerReadSeq: shared.has(String(other.user)) ? other.readSeq : null, peerDeliveredSeq: other.deliveredSeq,
    };
  });
}

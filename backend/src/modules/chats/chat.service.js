import crypto from 'node:crypto';
import { AppError } from '../../config/errors.js';
import { inTransaction, isDuplicate, logger, oid, pairKey, sameId } from '../../lib/infra.js';
import { foldText } from '../../lib/names.js';
import { rateLimit } from '../../lib/rateLimit.js';
import { emitToUser } from '../../lib/bus.js';
import { isOnline } from '../../realtime/presence.js';
import { getSettings } from '../settings/settings.js';
import { Media, claimMedia, releaseMedia, retainMedia } from '../media/media.service.js';
import { queuePush } from '../notifications/notifications.service.js';
import { User } from '../users/user.model.js';
import { assertMay } from '../auth/limits.js';
import { allows, relationTo } from '../social/relations.js';
import { giftPlaces } from '../economy/gifts.js';
import { track } from '../engagement/engagement.js';
import { createPoll, pollPlaces } from '../polls/polls.js';
import { Conversation, Message } from './chat.models.js';
import { assertMediaKind, stickerValue } from './content.js';
import { toMessages } from './chat.dto.js';
import { assertSealed } from './e2e.js';
import { assertSendOn } from './content.js';

export const memberOf = (conv, userId) => conv.members.find((m) => sameId(m.user, userId));
export const peerOf = (conv, userId) => conv.members.find((m) => !sameId(m.user, userId)).user;
const me = (userId) => ({ arrayFilters: [{ 'me.user': userId }] });

export async function getConversation(userId, conversationId) {
  const conv = await Conversation.findOne({ _id: conversationId, 'members.user': userId }).lean();
  if (!conv) throw new AppError('NOT_FOUND'); // same answer for "not yours" and "does not exist"
  return conv;
}

/** Throws unless `user` may write to `peerId` right now. Checked on every message, not only the first. */
export async function assertCanMessage(user, peerId) {
  assertMay(user, 'chat');
  if (user.messagingRestrictedUntil > new Date()) throw new AppError('MESSAGING_RESTRICTED', { until: user.messagingRestrictedUntil });
  const peer = await User.findById(peerId).lean();
  if (!peer || ['deleted', 'banned'].includes(peer.status)) throw new AppError('USER_NOT_FOUND');
  if (peer.botRole === 'member') throw new AppError('PRIVACY_RESTRICTED'); // nobody reads what is sent to a room's accounts
  const rel = await relationTo(user._id, peerId);
  if (rel.blockedByMe || rel.blockedMe || !allows(peer, 'messages', rel)) throw new AppError('PRIVACY_RESTRICTED');
  return peer;
}

export async function openConversation(user, peerId) {
  if (sameId(user._id, peerId)) throw new AppError('CANNOT_TARGET_SELF');
  const pair = pairKey(user._id, peerId);
  const existing = await Conversation.findOne({ pair }).lean();
  if (existing) return existing;
  await assertCanMessage(user, peerId);
  try {
    return (await Conversation.create({ pair, members: [{ user: user._id }, { user: peerId }] })).toObject();
  } catch (err) {
    if (isDuplicate(err)) return Conversation.findOne({ pair }).lean();
    throw err;
  }
}

/** Visible to this member: not cleared, not hidden, not expired. */
export const visible = (conv, userId) => ({
  conversation: conv._id,
  seq: { $gt: memberOf(conv, userId).clearedSeq },
  hiddenFor: { $ne: oid(userId) },
  $or: [{ expiresAt: null }, { expiresAt: { $gt: new Date() } }],
});

async function findVisible(conv, userId, messageId) {
  const message = await Message.findOne({ _id: messageId, ...visible(conv, userId) }).lean();
  if (!message) throw new AppError('NOT_FOUND');
  return message;
}

/** Each side gets its own rendering, because a shared contact's privacy differs per viewer. */
async function broadcast(conv, event, message) {
  await Promise.all(conv.members.map(async ({ user }) => {
    const [dto] = await toMessages(user, [message]);
    emitToUser(user, event, { conversationId: String(conv._id), message: JSON.parse(JSON.stringify(dto)) });
  }));
}

/** Saves the message, its order number, and the unread counter together or not at all. */
async function persist(conv, senderId, fields, { claim, retain } = {}) {
  return inTransaction(async (session) => {
    const updated = await Conversation.findOneAndUpdate(
      { _id: conv._id },
      { $inc: { lastSeq: 1, 'members.$[peer].unread': fields.type === 'system' ? 0 : 1 }, $set: { 'members.$[].archived': false } },
      { arrayFilters: [{ 'peer.user': { $ne: senderId } }], returnDocument: 'after', session },
    ).lean();
    if (claim) await claimMedia(senderId, claim, 'chat', session);
    if (retain) await retainMedia(retain, session);
    const now = new Date();
    const [message] = await Message.create([{
      conversation: conv._id, sender: senderId, seq: updated.lastSeq, ...fields,
      expiresAt: updated.disappearingSeconds && fields.type !== 'system' ? new Date(+now + updated.disappearingSeconds * 1000) : null,
    }], { session });
    await Conversation.updateOne({ _id: conv._id }, { lastMessage: message._id, lastMessageAt: message.createdAt }, { session });
    return message.toObject();
  });
}

async function deliver(user, conv, message) {
  await broadcast(conv, 'message:new', message);
  const peerId = peerOf(conv, user._id);
  const peer = memberOf(conv, peerId);
  if (peer.mutedUntil > new Date() || await isOnline(peerId)) return;
  const burst = await rateLimit(`push:${peerId}:${conv._id}`, 1, 4).then(() => false, () => true);
  if (burst) return; // the phone already rang for this chat a moment ago
  const icon = { sealed: '🔒', invite: '📩', image: '📷', video: '🎬', voice: '🎤', audio: '🎵', document: '📄', location: '📍', contact: '👤', poll: '📊', gift: '🎁' }[message.type];
  await queuePush({
    user: String(peerId), kind: 'message', actor: String(user._id), body: message.type === 'sealed' ? '🔒 رسالة جديدة' : [icon ?? message.sticker?.slice(0, 8), message.text.slice(0, 160)].filter(Boolean).join(' '),
    collapse: String(conv._id), data: { route: `/chats/${conv._id}` },
  });
}

/**
 * An invitation into a room or a group, as a card in the private chat from the one who invites.
 * Returns null when the two cannot write to each other; the invitation then arrives as a notification only.
 */
export async function sendInvite(fromId, toId, invite) {
  const from = await User.findById(fromId).lean();
  let conv;
  try {
    conv = await openConversation(from, toId);
    await assertCanMessage(from, toId);
  } catch (err) {
    if (err instanceof AppError) return null;
    throw err;
  }
  const message = await persist(conv, from._id, { clientId: crypto.randomUUID(), type: 'invite', text: invite.name, invite: { ...invite, status: 'open' } });
  await deliver(from, conv, message);
  return message;
}

/** The open invitation cards for one person to one place show what became of them: accepted, declined or cancelled. */
export async function settleInvites(spaceId, userId, status) {
  const rows = await Message.find({ type: 'invite', 'invite.id': String(spaceId), 'invite.to': String(userId), 'invite.status': 'open' }).select('_id conversation').lean();
  for (const row of rows) {
    const message = await Message.findOneAndUpdate({ _id: row._id, 'invite.status': 'open' }, { 'invite.status': status }, { returnDocument: 'after' }).lean();
    const conv = message && await Conversation.findById(row.conversation).lean();
    if (conv) await broadcast(conv, 'message:update', message);
  }
}

/** Steps of other modules after a private message was sent. */
export const afterMessage = [];
/** An answer written by the server in the name of an account of the team. */
export async function answerAs(userId, conv, text, clientId) {
  const from = await User.findById(userId).lean();
  try {
    await deliver(from, conv, await persist(conv, from._id, { clientId, type: 'text', text, searchKey: foldText(text).slice(0, 2000) }));
  } catch (err) { if (!isDuplicate(err)) throw err; }
}

/** Returns { message, duplicate }. Calling again with the same clientId returns the first result. */
/** `extra` is for the server's own kinds of message, such as a shared post; people send only what SendInput allows. */
export async function sendMessage(user, conversationId, input, extra = {}) {
  const conv = await getConversation(user._id, conversationId);
  const seen = () => Message.findOne({ sender: user._id, clientId: input.clientId }).lean();
  const previous = await seen();
  if (previous) return { message: previous, duplicate: true };

  const { messages } = await getSettings();
  if (input.text.length > messages.maxLength) throw new AppError('VALIDATION_ERROR', { issues: [{ path: 'text', message: `max ${messages.maxLength}` }] });
  await assertCanMessage(user, peerOf(conv, user._id));
  if (input.sealed) await assertSealed(user, peerOf(conv, user._id), input.sealed);
  await assertSendOn('private', input.type === 'sealed' ? input.sealedKind : input.type);
  await rateLimit(`msg:${user._id}`, messages.perMinute, 60);
  if (input.replyTo) await findVisible(conv, user._id, input.replyTo);
  if (input.contactId && !await User.exists({ _id: input.contactId, status: 'active' })) throw new AppError('USER_NOT_FOUND');

  const media = input.mediaId;
  if (media) await assertMediaKind(user._id, media, input.type);
  const sticker = input.sticker ? await stickerValue(user._id, input.sticker) : null;
  const poll = input.poll ? (await createPoll(user._id, input.poll, { kind: 'chat', id: conv._id }))._id : null;
  let message;
  try {
    message = await persist(conv, user._id, {
      clientId: input.clientId, type: input.type, text: input.text.trim(), searchKey: foldText(input.text).slice(0, 2000),
      ...(input.style && { style: input.style }), ...(input.location && { location: input.location }),
      media: media ?? null, contact: input.contactId ?? null, replyTo: input.replyTo ?? null, sticker, poll, viewOnce: input.viewOnce, sealed: input.sealed ?? null, ...extra,
    }, { claim: media });
  } catch (err) {
    if (isDuplicate(err)) return { message: await seen(), duplicate: true };
    throw err;
  }
  await deliver(user, conv, message);
  await track(user._id, 'messages');
  for (const step of afterMessage) await step({ user, conv, peerId: peerOf(conv, user._id), message }).catch((err) => logger.error({ err }, 'a step after a message failed'));
  return { message, duplicate: false };
}

/** Copies visible messages into other conversations. Deleted and system messages are skipped. */
export async function forwardMessages(user, fromId, messageIds, toIds) {
  const from = await getConversation(user._id, fromId);
  const rows = await Message.find({ _id: { $in: messageIds }, ...visible(from, user._id), deletedAt: null, viewOnce: false, type: { $nin: ['system', 'gift', 'poll', 'invite', 'sealed'] } }).sort({ seq: 1 }).lean();
  if (!rows.length) throw new AppError('NOT_FOUND');
  const targets = [];
  for (const to of toIds) {
    const conv = await getConversation(user._id, to);
    await assertCanMessage(user, peerOf(conv, user._id));
    targets.push(conv);
  }
  const { messages } = await getSettings();
  let sent = 0;
  for (const conv of targets) {
    for (const m of rows) {
      await rateLimit(`msg:${user._id}`, messages.perMinute, 60);
      const copy = await persist(conv, user._id, {
        clientId: crypto.randomUUID(), type: m.type, text: m.text, searchKey: m.searchKey, forwarded: true,
        ...(m.style && { style: m.style }), ...(m.location?.lat != null && { location: m.location }), media: m.media, contact: m.contact, sticker: m.sticker,
      }, { retain: m.media });
      await deliver(user, conv, copy);
      sent += 1;
    }
  }
  return sent;
}

const withinMinutes = (message, minutes) => Date.now() - message.createdAt < minutes * 60_000;

/** Applies a change to one message and tells both sides. */
async function change(conv, filter, update) {
  const message = await Message.findOneAndUpdate(filter, update, { returnDocument: 'after' }).lean();
  if (!message) throw new AppError('NOT_FOUND');
  await broadcast(conv, 'message:update', message);
  return message;
}

export async function editMessage(user, conversationId, messageId, text, sealed = null) {
  const conv = await getConversation(user._id, conversationId);
  const message = await findVisible(conv, user._id, messageId);
  if (!sameId(message.sender, user._id) || message.deletedAt || message.forwarded || !['text', 'image', 'video', 'document', 'sealed'].includes(message.type)) throw new AppError('FORBIDDEN');
  if ((message.type === 'sealed') !== Boolean(sealed)) throw new AppError('VALIDATION_ERROR', { issues: [{ path: 'sealed', message: 'an encrypted message is edited with an encrypted text' }] });
  const { messages } = await getSettings();
  if (!withinMinutes(message, messages.editWindowMinutes)) throw new AppError('EDIT_WINDOW_PASSED');
  if (text.length > messages.maxLength) throw new AppError('VALIDATION_ERROR');
  await assertCanMessage(user, peerOf(conv, user._id));
  if (sealed) {
    await assertSealed(user, peerOf(conv, user._id), sealed);
    return change(conv, { _id: messageId, deletedAt: null }, { sealed, editedAt: new Date() });
  }
  return change(conv, { _id: messageId, deletedAt: null }, { text, searchKey: foldText(text).slice(0, 2000), editedAt: new Date() });
}

export async function deleteMessages(user, conversationId, ids, scope) {
  const conv = await getConversation(user._id, conversationId);
  if (scope === 'me') {
    await Message.updateMany({ _id: { $in: ids }, conversation: conv._id }, { $addToSet: { hiddenFor: user._id } });
    emitToUser(user._id, 'message:hidden', { conversationId, messageIds: ids });
    return;
  }
  const { messages } = await getSettings();
  const rows = await Message.find({ _id: { $in: ids }, ...visible(conv, user._id), deletedAt: null }).lean();
  if (rows.length !== new Set(ids).size) throw new AppError('NOT_FOUND');
  // Check all first, so a bulk delete never stops half way because of a rule.
  for (const m of rows) {
    if (!sameId(m.sender, user._id) || m.type === 'system') throw new AppError('FORBIDDEN');
    if (!withinMinutes(m, messages.deleteWindowMinutes)) throw new AppError('DELETE_WINDOW_PASSED');
  }
  const peerId = peerOf(conv, user._id);
  for (const m of rows) {
    const before = await Message.findOneAndUpdate({ _id: m._id, deletedAt: null }, {
      $set: { deletedAt: new Date(), text: '', searchKey: '', media: null, contact: null, sticker: null, poll: null, sealed: null, reactions: [], pinnedAt: null }, $unset: { location: 1, style: 1 },
    }).lean();
    if (!before) continue;
    if (before.media) await releaseMedia([before.media]);
    await broadcast(conv, 'message:update', await Message.findById(m._id).lean());
  }
  await recount(conv._id, peerId);
}

const ERASED = { $set: { text: '', searchKey: '', media: null, contact: null, sticker: null, poll: null, sealed: null, reactions: [], pinnedAt: null }, $unset: { location: 1, style: 1 } };
async function eraseMine(conv, userId) {
  const mine = { conversation: conv._id, sender: oid(userId), deletedAt: null, type: { $nin: ['system', 'gift'] } };
  const files = await Message.find({ ...mine, media: { $ne: null } }).select('media').lean();
  await Message.updateMany(mine, { ...ERASED, $set: { ...ERASED.$set, deletedAt: new Date() } });
  for (const f of files) await releaseMedia([f.media]);
  const peerId = peerOf(conv, userId);
  await recount(conv._id, peerId);
  emitToUser(peerId, 'conversation:erased', { conversationId: String(conv._id), userId: String(userId) });
}

export async function react(user, conversationId, messageId, emoji) {
  const conv = await getConversation(user._id, conversationId);
  await findVisible(conv, user._id, messageId);
  if (emoji) await assertCanMessage(user, peerOf(conv, user._id));
  // One pipeline update: replaces my reaction without a gap another request could slip into.
  const others = { $filter: { input: '$reactions', cond: { $ne: ['$$this.user', oid(user._id)] } } };
  const message = await Message.findOneAndUpdate(
    { _id: messageId, deletedAt: null, type: { $ne: 'system' } },
    [{ $set: { reactions: emoji ? { $concatArrays: [others, [{ user: oid(user._id), emoji: { $literal: emoji } }]] } : others } }],
    { returnDocument: 'after', updatePipeline: true },
  ).lean();
  if (!message) throw new AppError('NOT_FOUND');
  await broadcast(conv, 'message:update', message);
  return message;
}

export async function pinMessage(user, conversationId, messageId, pinned) {
  const conv = await getConversation(user._id, conversationId);
  await findVisible(conv, user._id, messageId);
  if (pinned) {
    const { messages } = await getSettings();
    if (await Message.countDocuments({ conversation: conv._id, pinnedAt: { $type: 'date' } }) >= messages.maxPinned) throw new AppError('PIN_LIMIT');
  }
  return change(conv, { _id: messageId, deletedAt: null, type: { $ne: 'system' } }, { pinnedAt: pinned ? new Date() : null });
}

async function recount(conversationId, userId) {
  const conv = await Conversation.findById(conversationId).lean();
  const unread = await Message.countDocuments({
    ...visible(conv, userId), seq: { $gt: Math.max(memberOf(conv, userId).readSeq, memberOf(conv, userId).clearedSeq) },
    sender: { $ne: oid(userId) }, type: { $ne: 'system' }, deletedAt: null,
  });
  await Conversation.updateOne({ _id: conversationId }, { $set: { 'members.$[me].unread': unread } }, me(userId));
  return unread;
}

/** Moves a receipt forward only, and never past the newest message. */
export async function markReceipt(user, conversationId, kind, upTo) {
  const conv = await getConversation(user._id, conversationId);
  const seq = Math.min(upTo, conv.lastSeq);
  const current = memberOf(conv, user._id);
  const field = kind === 'read' ? 'readSeq' : 'deliveredSeq';
  if (seq > current[field]) {
    const max = { [`members.$[me].${field}`]: seq, ...(kind === 'read' && { 'members.$[me].deliveredSeq': seq }) };
    await Conversation.updateOne({ _id: conv._id }, { $max: max }, me(user._id));
    // Read ticks go both ways: whoever hides them sees nobody else's either.
    if (kind === 'delivered' || (user.readReceipts && await User.exists({ _id: peerOf(conv, user._id), readReceipts: { $ne: false } }))) {
      emitToUser(peerOf(conv, user._id), 'message:receipt', { conversationId: String(conv._id), userId: String(user._id), kind, seq });
    }
  }
  const unread = kind === 'read' ? await recount(conv._id, user._id) : current.unread;
  if (kind === 'read') emitToUser(user._id, 'conversation:update', { conversationId: String(conv._id), unread });
  return { seq: Math.max(seq, current[field]), unread };
}

export async function updateMember(user, conversationId, patch) {
  const conv = await getConversation(user._id, conversationId);
  const set = Object.fromEntries(Object.entries(patch).map(([k, v]) => [`members.$[me].${k}`, v]));
  await Conversation.updateOne({ _id: conv._id }, { $set: set }, me(user._id));
  return getConversation(user._id, conversationId);
}

/**
 * Hides the whole chat for me. A new message brings it back with only what came after.
 * With `mineForBoth` my own messages also disappear for the other person, whatever their age; theirs stay theirs.
 */
export async function clearConversation(user, conversationId, mineForBoth = false) {
  const conv = await getConversation(user._id, conversationId);
  if (mineForBoth) await eraseMine(conv, user._id);
  await updateMember(user, conversationId, { clearedSeq: conv.lastSeq, readSeq: conv.lastSeq, unread: 0, pinned: false });
}

export async function setDisappearing(user, conversationId, seconds) {
  const conv = await getConversation(user._id, conversationId);
  if (conv.disappearingSeconds === seconds) return conv;
  await assertCanMessage(user, peerOf(conv, user._id));
  await Conversation.updateOne({ _id: conv._id }, { disappearingSeconds: seconds });
  const message = await persist(conv, user._id, { clientId: crypto.randomUUID(), type: 'system', system: { key: 'disappearing', value: seconds } });
  await broadcast(conv, 'message:new', message);
  return getConversation(user._id, conversationId);
}

/** A line of the chat itself, such as how a call went. It never counts as unread. */
export async function systemNote(conv, senderId, key, value) {
  const message = await persist(conv, senderId, { clientId: crypto.randomUUID(), type: 'system', system: { key, value } });
  await broadcast(conv, 'message:new', message);
  return message;
}

/** Runs every minute. Files are released first, so none are orphaned if the job stops between steps. */
export async function purgeExpired(now = new Date()) {
  const rows = await Message.find({ expiresAt: { $lte: now } }).select('media conversation').limit(1000).lean();
  if (!rows.length) return 0;
  for (const row of rows) {
    const gone = await Message.findOneAndDelete({ _id: row._id }).lean();
    if (gone?.media) await releaseMedia([gone.media]);
  }
  const convs = await Conversation.find({ _id: { $in: rows.map((r) => r.conversation) } }).lean();
  for (const conv of convs) {
    for (const { user } of conv.members) await recount(conv._id, user);
    for (const { user } of conv.members) {
      emitToUser(user, 'message:hidden', { conversationId: String(conv._id), messageIds: rows.filter((r) => sameId(r.conversation, conv._id)).map((r) => String(r._id)) });
    }
  }
  return rows.length;
}

/** An encrypted view-once photo was opened on the phone: the server forgets the file. */
export async function markViewed(user, conversationId, messageId) {
  const conv = await getConversation(user._id, conversationId);
  const m = await Message.findOneAndUpdate({ _id: messageId, ...visible(conv, user._id), sender: { $ne: user._id }, type: 'sealed', viewOnce: true, viewedAt: null, deletedAt: null }, { viewedAt: new Date() }, { returnDocument: 'after' }).lean();
  if (!m) throw new AppError('NOT_FOUND');
  if (m.media) await releaseMedia([m.media]);
  await broadcast(conv, 'message:update', m);
}

/** Gives the address of a view-once file one time, then forgets the file. */
export async function openOnce(user, conversationId, messageId) {
  const conv = await getConversation(user._id, conversationId);
  const m = await Message.findOneAndUpdate({ _id: messageId, ...visible(conv, user._id), sender: { $ne: user._id }, type: { $ne: 'sealed' }, viewOnce: true, viewedAt: null, deletedAt: null }, { viewedAt: new Date() }, { returnDocument: 'after' }).lean();
  if (!m) throw new AppError('NOT_FOUND');
  const media = await Media.findById(m.media).lean();
  await releaseMedia([m.media]); // the cleanup job deletes it from storage
  await broadcast(conv, 'message:update', m);
  return media;
}

giftPlaces.chat = {
  async check(user, target, conversationId) {
    const conv = await getConversation(user._id, conversationId);
    if (!sameId(peerOf(conv, user._id), target._id)) throw new AppError('NOT_FOUND');
    await assertCanMessage(user, target._id);
  },
  async show(user, _target, row, conversationId) {
    const conv = await getConversation(user._id, conversationId);
    await deliver(user, conv, await persist(conv, user._id, { clientId: `gift-${row._id}`, type: 'gift', gift: { ...row.snapshot, quantity: row.quantity } }));
  },
};

pollPlaces.chat = async (user, conversationId) => {
  const conv = await getConversation(user._id, conversationId);
  return (event, payload) => conv.members.forEach((m) => emitToUser(m.user, event, payload));
};

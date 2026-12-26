import crypto from 'node:crypto';
import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, cursorFilter, id, OK, ok, page, pageQuery, paginate } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { inTransaction, isDuplicate, redis, sameId } from '../../lib/infra.js';
import { containsWord, escapeRegex, foldText, nameKey } from '../../lib/names.js';
import { rateLimit } from '../../lib/rateLimit.js';
import { closeChannel, emitTo, emitToUser, joinChannel, leaveChannel } from '../../lib/bus.js';
import { getSettings } from '../settings/settings.js';
import { claimMedia, releaseMedia, Media } from '../media/media.service.js';
import { MediaDto, toMedia } from '../media/media.routes.js';
import { location, style } from '../chats/chat.dto.js';
import { assertMediaKind, assertSendOn, hasLink, stickerValue } from '../chats/content.js';
import { PollDto, PollInput, createPoll, pollMap, pollPlaces } from '../polls/polls.js';
import { Catalog } from '../catalog/catalog.js';
import { BadgeView, UserBadge, live, toBadge } from '../engagement/appearance.js';
import { giveBadge, track } from '../engagement/engagement.js';
import { benefitsOf } from '../economy/subscriptions.js';
import { notify } from '../notifications/notifications.service.js';
import { managesRooms } from '../auth/guards.js';
import { User } from '../users/user.model.js';
import { UserCard, cardMap, publicCards } from '../users/users.dto.js';
import { allows, relationTo, unseenIds } from '../social/relations.js';
import { sendInvite, settleInvites } from '../chats/chat.service.js';
import { GUARD_DEFAULTS, Guard, GuardInput, inspect } from './guard.js';
import { assertMay } from '../auth/limits.js';

const { Schema } = mongoose;
const ref = { type: Schema.Types.ObjectId, required: true };
const TYPES = ['text', 'image', 'video', 'voice', 'audio', 'document', 'location', 'contact', 'sticker', 'poll'];
const MEDIA = ['image', 'video', 'voice', 'audio', 'document'];
const ACTIONS = ['editInfo', 'invite', 'approve', 'deleteMessages', 'pin', 'mute', 'kick', 'ban', 'assignRoles', 'assignBadges', 'announce', 'audio', 'boost', 'viewLog'];

/**
 * Public rooms and private groups are separate products: separate collections, endpoints and live channels.
 * They share this code because their membership, message and moderation rules must never drift apart.
 *
 * cfg: { kind, plural, tag, roles: {name: rank}, defaults: {action: rank}, extra: schema fields, extraView, extraInput, beforeJoin }
 */
export function defineSpace(cfg) {
  const { kind, plural, roles } = cfg;
  const K = kind[0].toUpperCase() + kind.slice(1);
  const top = Math.max(...Object.values(roles));
  const rank = (m) => (m?.staff ? top + 1 : m?.state === 'active' ? roles[m.role] ?? 0 : 0);
  const since = (m) => (m?.clearedSeq ? [{ seq: { $gt: m.clearedSeq } }] : []);
  const channel = (spaceId) => `${kind}:${spaceId}`;
  const spaceCfg = async () => (await getSettings())[plural];

  // ---------- Collections ----------
  const spaceSchema = new Schema({
    name: String, nameKey: { type: String, index: true }, description: { type: String, default: '' }, rules: { type: String, default: '' }, welcome: { type: String, default: '' },
    imageUrl: { type: String, default: null }, imageMedia: Schema.Types.ObjectId, coverUrl: { type: String, default: null }, coverMedia: Schema.Types.ObjectId,
    owner: { ...ref, index: true }, creator: ref,
    joinMode: { type: String, enum: ['open', 'approval', 'invite'], default: cfg.joinMode },
    maxMembers: Number, memberCount: { type: Number, default: 0 },
    lastSeq: { type: Number, default: 0 }, lastMessageAt: { type: Date, default: Date.now },
    locked: { type: Boolean, default: false }, readOnly: { type: Boolean, default: false }, slowSeconds: { type: Number, default: 0 },
    blockedTypes: { type: [String], default: [] }, blockLinks: { type: Boolean, default: false },
    permissions: { type: Schema.Types.Mixed, default: {} },
    // A password the creator sets: everyone else types it once; a new password asks everyone again.
    passwordHash: { type: String, default: null }, passKey: { type: String, default: null },
    guard: { type: Schema.Types.Mixed, default: {} }, // the automatic moderator; what is missing takes its default
    status: { type: String, enum: ['active', 'removed'], default: 'active' },
    ...cfg.extra,
  }, { timestamps: true, collection: plural, minimize: false });
  spaceSchema.index({ status: 1, _id: -1 });
  cfg.indexes?.forEach((i) => spaceSchema.index(i));
  const Space = mongoose.model(K, spaceSchema);

  const memberSchema = new Schema({
    space: ref, user: ref, role: { type: String, enum: Object.keys(roles), default: 'member' },
    state: { type: String, enum: ['active', 'pending', 'invited', 'banned', 'left'], default: 'active' },
    clearedSeq: { type: Number, default: 0 }, // what came before my last exit is gone for me
    invitedBy: Schema.Types.ObjectId, mutedUntil: { type: Date, default: null }, bannedUntil: { type: Date, default: null },
    readSeq: { type: Number, default: 0 }, silent: { type: Boolean, default: false }, joinedAt: { type: Date, default: Date.now },
    passKey: { type: String, default: null }, // matches the space's while the password I typed is still the one
  }, { timestamps: true, collection: `${kind}_members` });
  memberSchema.index({ space: 1, user: 1 }, { unique: true });
  memberSchema.index({ user: 1, state: 1, _id: -1 });
  memberSchema.index({ space: 1, state: 1, _id: -1 });
  const Member = mongoose.model(`${K}Member`, memberSchema);

  const messageSchema = new Schema({
    space: ref, seq: Number, sender: { type: Schema.Types.ObjectId, required() { return !['system', 'song'].includes(this.type); } }, clientId: String, type: { type: String, enum: [...TYPES, 'gift', 'system', 'song', 'tweet'] }, text: { type: String, default: '' }, searchKey: { type: String, default: '' },
    style: { bold: Boolean, italic: Boolean, color: String }, media: { type: Schema.Types.ObjectId, default: null }, location: { lat: Number, lng: Number, label: String }, contact: { type: Schema.Types.ObjectId, default: null },
    sticker: { type: String, default: null }, poll: { type: Schema.Types.ObjectId, default: null }, gift: { type: Schema.Types.Mixed, default: null }, system: { type: Schema.Types.Mixed, default: null },
    song: { type: Schema.Types.Mixed, default: null }, tweet: { type: Schema.Types.Mixed, default: null }, replyTo: { type: Schema.Types.ObjectId, default: null }, mentions: { type: [Schema.Types.ObjectId], default: [] }, announcement: { type: Boolean, default: false },
    reactions: { type: Schema.Types.Mixed, default: {} }, // emoji → count; who reacted is in its own collection
    pinnedAt: { type: Date, default: null }, editedAt: { type: Date, default: null }, deletedAt: { type: Date, default: null },
  }, { timestamps: true, collection: `${kind}_messages`, minimize: false });
  messageSchema.index({ space: 1, seq: -1 }, { unique: true });
  messageSchema.index({ sender: 1, clientId: 1 }, { unique: true });
  messageSchema.index({ space: 1, pinnedAt: -1 }, { partialFilterExpression: { pinnedAt: { $type: 'date' } } });
  messageSchema.index({ createdAt: 1 });
  const Msg = mongoose.model(`${K}Message`, messageSchema);

  const reactionSchema = new Schema({ message: ref, user: ref, emoji: String }, { collection: `${kind}_message_reactions` });
  reactionSchema.index({ message: 1, user: 1 }, { unique: true });
  const Reaction = mongoose.model(`${K}Reaction`, reactionSchema);

  const logSchema = new Schema({ space: ref, actor: ref, action: String, target: Schema.Types.ObjectId, details: Schema.Types.Mixed, reason: String }, { timestamps: { createdAt: true, updatedAt: false }, collection: `${kind}_moderation_log` });
  logSchema.index({ space: 1, _id: -1 });
  const Log = mongoose.model(`${K}Log`, logSchema);

  const inviteSchema = new Schema({ space: ref, code: { type: String, unique: true }, by: ref, maxUses: Number, uses: { type: Number, default: 0 }, expiresAt: Date, revoked: { type: Boolean, default: false } }, { timestamps: true, collection: `${kind}_invitations` });
  inviteSchema.index({ space: 1, _id: -1 });
  const Invite = mongoose.model(`${K}Invite`, inviteSchema);

  // ---------- Rules ----------
  const guardOf = (space) => ({ ...GUARD_DEFAULTS, enabled: cfg.guardOn, ...space.guard });
  const needed = (space, action) => Math.min(top, space.permissions?.[action] ?? cfg.defaults[action] ?? top);
  const can = (space, member, action) => rank(member) >= needed(space, action);
  const getSpace = async (spaceId) => {
    const space = await Space.findOne({ _id: spaceId, status: 'active' }).lean();
    if (!space) throw new AppError('NOT_FOUND');
    return space;
  };
  const getMember = async (spaceId, userId) => {
    const m = await Member.findOne({ space: spaceId, user: userId }).lean();
    if (m?.state === 'left') return { ...m, role: 'member' };
    // A temporary ban ends by itself.
    if (m?.state === 'banned' && m.bannedUntil && m.bannedUntil <= new Date()) {
      await Member.deleteOne({ _id: m._id, state: 'banned' });
      return null;
    }
    return m;
  };
  /** The space and my membership, or an error. `read: true` lets guests look into what cfg.guestRead allows. */
  async function enter(userId, spaceId, { action, read = false } = {}) {
    const space = await getSpace(spaceId);
    const own = await getMember(spaceId, userId);
    // Team members manage every public room, whatever their place in it. Private groups stay closed to them.
    const member = cfg.teamManages && await managesRooms(userId) ? { _id: null, role: 'member', ...own, state: 'active', mutedUntil: null, staff: true } : own;
    if (member?.state === 'banned') throw new AppError('SPACE_BANNED', { until: member.bannedUntil });
    if (member?.state !== 'active' && !(read && cfg.guestRead(space))) {
      // A private group must not even confirm that it exists.
      throw new AppError(cfg.guestRead(space) ? 'NOT_MEMBER' : 'NOT_FOUND');
    }
    if (space.passKey && !sameId(space.creator ?? space.owner, userId) && !member?.staff && member?.passKey !== space.passKey) throw new AppError('ROOM_PASSWORD');
    if (action && !can(space, member, action)) throw new AppError('FORBIDDEN');
    return { space, member };
  }
  const log = (space, actor, action, target, details, reason) => Log.create({ space: space._id, actor, action, target, details, reason });
  const tellMember = (space, userId, state) => emitToUser(userId, `${kind}:member`, { id: String(space._id), state });

  // ---------- Views ----------
  const SpaceDto = z.object({
    id: z.string(), name: z.string(), description: z.string(), rules: z.string(), welcome: z.string(), imageUrl: z.string().nullable(), coverUrl: z.string().nullable(), ownerId: z.string(), creatorId: z.string(),
    joinMode: z.string(), maxMembers: z.number(), memberCount: z.number(), lastSeq: z.number(), lastMessageAt: z.string(), locked: z.boolean(), readOnly: z.boolean(), slowSeconds: z.number(), blockedTypes: z.array(z.string()), blockLinks: z.boolean(), createdAt: z.string(),
    hasPassword: z.boolean().describe('Closed with a password: the creator enters freely, everyone else types it once'),
    me: z.object({ state: z.string().nullable(), role: z.string().nullable(), rank: z.number().describe('I can act on people whose rank is lower'), can: z.array(z.string()), unread: z.number(), silent: z.boolean(), mutedUntil: z.string().nullable() }),
    ...cfg.view,
  });
  async function toSpaces(viewer, rows) {
    const members = new Map((await Member.find({ user: viewer, space: { $in: rows.map((s) => s._id) } }).lean()).map((m) => [String(m.space), m]));
    const [extra, team] = await Promise.all([cfg.extraView(viewer, rows), cfg.teamManages ? managesRooms(viewer) : false]);
    return rows.map((s) => {
      const m = members.get(String(s._id));
      const active = m?.state === 'active';
      const acting = team ? { staff: true } : m;
      return {
        id: s._id, name: s.name, description: s.description, rules: s.rules, welcome: s.welcome, imageUrl: s.imageUrl, coverUrl: s.coverUrl, ownerId: s.owner, creatorId: s.creator ?? s.owner, joinMode: s.joinMode, maxMembers: s.maxMembers, memberCount: s.memberCount,
        lastSeq: s.lastSeq, lastMessageAt: s.lastMessageAt, locked: s.locked, readOnly: s.readOnly, slowSeconds: s.slowSeconds, blockedTypes: s.blockedTypes, blockLinks: s.blockLinks, createdAt: s.createdAt, hasPassword: Boolean(s.passKey),
        me: { state: m?.state === 'left' ? null : m?.state ?? null, role: active ? m.role : null, rank: rank(acting), can: active || team ? [...ACTIONS.filter((a) => (a !== 'audio' && a !== 'boost') || kind === 'room').filter((a) => can(s, acting, a)), ...(rank(acting) >= cfg.guardRank ? ['guard'] : [])] : [], unread: active ? Math.max(0, s.lastSeq - m.readSeq) : 0, silent: m?.silent ?? false, mutedUntil: m?.mutedUntil ?? null },
        ...extra(s),
      };
    });
  }
  const one = async (viewer, spaceId) => (await toSpaces(viewer, [await getSpace(spaceId)]))[0];

  const Sender = UserCard.extend({ role: z.string().nullable(), rank: z.number(), localBadges: z.array(BadgeView) });
  const MessageDto = z.object({
    id: z.string(), spaceId: z.string(), seq: z.number(), clientId: z.string(), sender: Sender.nullable(), type: z.string(), text: z.string(), style: style.nullable(), media: MediaDto.nullable(), location: location.nullable(), contact: UserCard.nullable(),
    sticker: z.string().nullable(), poll: PollDto.nullable(), gift: z.any(), song: z.any(), tweet: z.any(), system: z.any(), replyTo: z.object({ id: z.string(), type: z.string(), text: z.string(), senderName: z.string(), deleted: z.boolean() }).nullable(), mentions: z.array(z.string()), announcement: z.boolean(),
    reactions: z.record(z.string(), z.number()), myReaction: z.string().nullable(), pinned: z.boolean(), edited: z.boolean(), deleted: z.boolean(), createdAt: z.string(),
  });
  /** System lines always stay: they tell what happened in the place, not what the person says. */
  const unseen = async (viewer) => { const { all } = await unseenIds(viewer); return all.length ? [{ $or: [{ type: 'system' }, { sender: { $nin: all } }] }] : []; };
  /** viewer null: one neutral copy for everyone in the channel. */
  async function toMessages(viewer, space, rows) {
    const pick = (k) => rows.map((m) => m[k]).filter(Boolean);
    const replies = await Msg.find({ _id: { $in: pick('replyTo') }, space: space._id }).lean();
    const people = [...pick('sender'), ...pick('contact'), ...replies.map((r) => r.sender)];
    const senders = [...new Set(pick('sender').map(String))];
    const [cards, media, polls, members, badges, mine] = await Promise.all([
      publicCards(people), Media.find({ _id: { $in: pick('media') } }).lean(), pollMap(viewer, pick('poll')), Member.find({ space: space._id, user: { $in: senders }, state: 'active' }).select('user role').lean(),
      UserBadge.find({ user: { $in: senders }, scope: channel(space._id), ...live() }).populate('badge').lean(), viewer ? Reaction.find({ message: { $in: rows.map((m) => m._id) }, user: viewer }).lean() : [],
    ]);
    const away = new Set((viewer && replies.length ? (await unseenIds(viewer)).all : []).map(String));
    const files = new Map(media.map((m) => [String(m._id), m]));
    const role = new Map(members.map((m) => [String(m.user), m.role]));
    const reply = new Map(replies.map((r) => [String(r._id), r]));
    const reacted = new Map(mine.map((r) => [String(r.message), r.emoji]));
    return rows.map((m) => {
      const gone = Boolean(m.deletedAt);
      const s = cards.get(String(m.sender));
      const r = reply.get(String(m.replyTo));
      const quoted = r && !away.has(String(r.sender)) && !r.deletedAt;
      const file = files.get(String(m.media));
      return {
        id: m._id, spaceId: m.space, seq: m.seq, clientId: m.clientId, type: m.type,
        sender: s ? { ...s, role: role.get(s.id) ?? null, rank: roles[role.get(s.id)] ?? 0, localBadges: badges.filter((b) => sameId(b.user, s.id) && b.badge).map((b) => toBadge(b.badge)) } : null,
        text: gone ? '' : m.text, style: !gone && m.style && Object.keys(m.style).length ? m.style : null, media: !gone && file ? toMedia(file) : null, location: !gone && m.location?.lat != null ? m.location : null,
        contact: gone ? null : cards.get(String(m.contact)) ?? null, sticker: gone ? null : m.sticker, poll: gone ? null : polls.get(String(m.poll)) ?? null, gift: gone ? null : m.gift, song: m.type === 'song' ? m.song ?? null : null, tweet: gone || m.type !== 'tweet' ? null : m.tweet ?? null, system: m.system,
        replyTo: !gone && r ? { id: r._id, type: r.type, text: quoted ? r.text.slice(0, 140) : '', senderName: cards.get(String(r.sender))?.displayName ?? '', deleted: Boolean(r.deletedAt) } : null,
        mentions: m.mentions, announcement: m.announcement, reactions: gone ? {} : Object.fromEntries(Object.entries(m.reactions ?? {}).filter(([, n]) => n > 0)), myReaction: reacted.get(String(m._id)) ?? null,
        pinned: Boolean(m.pinnedAt), edited: Boolean(m.editedAt), deleted: gone, createdAt: m.createdAt,
      };
    });
  }
  async function broadcast(space, event, message) {
    const [dto] = await toMessages(null, space, [message]);
    emitTo(channel(space._id), `${kind}:${event}`, { id: String(space._id), message: JSON.parse(JSON.stringify(dto)) });
  }

  // ---------- Messages ----------
  /** The number is taken first, then the message is saved: busy rooms never wait for each other, and a rare gap is harmless. */
  async function persist(space, sender, fields) {
    const { lastSeq } = await Space.findOneAndUpdate({ _id: space._id }, { $inc: { lastSeq: 1 }, lastMessageAt: new Date() }, { returnDocument: 'after' }).select('lastSeq').lean();
    const doc = (await Msg.create({ space: space._id, sender, seq: lastSeq, clientId: crypto.randomUUID(), ...fields })).toObject();
    await Member.updateOne({ space: space._id, user: sender }, { $max: { readSeq: lastSeq } });
    return doc;
  }
  /** What staff or the guard did, told to everyone in the middle of the screen. Names are kept as they were then. */
  async function announce(space, by, key, target, value) {
    const names = new Map((await User.find({ _id: { $in: [by, target].filter(Boolean) } }).select('displayName').lean()).map((u) => [String(u._id), u.displayName]));
    const system = { key, value: value ?? null, byId: by && String(by), byName: names.get(String(by)) ?? null, targetId: target && String(target), targetName: names.get(String(target)) ?? null };
    await broadcast(space, 'message:new', await persist(space, by ?? target, { type: 'system', system }));
  }
  const systemMessage = async (space, actor, key, value) => broadcast(space, 'message:new', await persist(space, actor, { type: 'system', system: { key, value } }));

  const SendInput = z.strictObject({
    clientId: z.string().regex(/^[A-Za-z0-9_-]{8,64}$/), type: z.enum(TYPES), text: z.string().max(20000).default(''), style: style.optional(), mediaId: id.optional(), location: location.optional(), contactId: id.optional(), replyTo: id.optional(),
    sticker: z.object({ packId: id, index: z.number().int().min(0).max(200) }).optional(), poll: PollInput.optional(), mentions: z.array(id).max(20).default([]), announcement: z.boolean().default(false),
  }).superRefine((m, ctx) => {
    const field = { text: m.text.trim(), location: m.location, contact: m.contactId, sticker: m.sticker, poll: m.poll };
    if (!(m.type in field ? field[m.type] : m.mediaId)) ctx.addIssue({ code: 'custom', path: [m.type in field ? m.type : 'mediaId'], message: `required for type ${m.type}` });
  });

  function assertMayWrite(space, member, { type, text }) {
    const staff = rank(member) >= 2;
    if (member.mutedUntil > new Date()) throw new AppError('SPACE_MUTED', { until: member.mutedUntil });
    if (staff) return;
    if (space.locked) throw new AppError('SPACE_LOCKED');
    if (space.readOnly) throw new AppError('READ_ONLY');
    if (space.blockedTypes.includes(type) || (space.blockedTypes.includes('media') && MEDIA.includes(type)) || (space.blockLinks && hasLink(text))) throw new AppError('CONTENT_RESTRICTED');
  }

  /** The room's own rules. The creator and owners are never judged by their own guard. */
  async function judge(space, member, user, input, editing = false) {
    const { registration } = await getSettings();
    const g = guardOf(space);
    const exempt = rank(member) >= cfg.guardRank || (rank(member) >= 2 && !g.staffToo);
    const extra = input.poll ? [input.poll.question, ...input.poll.options].join(' ') : '';
    if (exempt) {
      if (cfg.filterWords && containsWord(`${input.text} ${extra}`, registration.bannedWords)) throw new AppError('CONTENT_RESTRICTED');
      return input.text;
    }
    return inspect({
      space, guard: g, user, text: input.text, extra, banned: registration.bannedWords, floor: cfg.filterWords, editing,
      punish: async (action, minutes, why) => {
        const until = minutes ? new Date(Date.now() + minutes * 60_000) : null;
        await log(space, user._id, `guard.${action}`, user._id, { why, minutes }, input.text.slice(0, 300));
        if (action === 'mute') {
          await Member.updateOne({ _id: member._id }, { mutedUntil: until ?? new Date('2100-01-01') });
          tellMember(space, user._id, 'active');
        } else await dropMember(space, user._id, action === 'ban' ? { state: 'banned', role: 'member', bannedUntil: until } : undefined);
        await announce(space, null, `guard_${action}`, user._id, { why, minutes });
      },
    });
  }

  async function send(user, spaceId, input, extra = {}) {
    assertMay(user, plural);
    const { space, member } = await enter(user._id, spaceId);
    const seen = () => Msg.findOne({ sender: user._id, clientId: input.clientId }).lean();
    const previous = await seen();
    if (previous) return { space, message: previous };
    if (user.messagingRestrictedUntil > new Date()) throw new AppError('MESSAGING_RESTRICTED', { until: user.messagingRestrictedUntil });
    assertMayWrite(space, member, input);
    await assertSendOn(plural, input.type);
    const { messages, moderation } = await getSettings();
    if (input.text.length > messages.maxLength) throw new AppError('VALIDATION_ERROR', { issues: [{ path: 'text', message: `max ${messages.maxLength}` }] });
    if (input.announcement && !can(space, member, 'announce')) throw new AppError('FORBIDDEN');
    if (moderation.blockedDomains.some((d) => input.text.toLowerCase().includes(d.toLowerCase()))) throw new AppError('CONTENT_RESTRICTED');
    await rateLimit(`msg:${user._id}`, messages.perMinute, 60);
    if (space.slowSeconds && rank(member) < 2 && !await redis.set(`slow:${space._id}:${user._id}`, '1', 'EX', space.slowSeconds, 'NX')) {
      throw new AppError('SLOW_MODE', { retryAfter: await redis.ttl(`slow:${space._id}:${user._id}`) });
    }
    const said = await judge(space, member, user, input);
    if (input.replyTo && !await Msg.exists({ _id: input.replyTo, space: space._id })) throw new AppError('NOT_FOUND');
    if (input.contactId && !await User.exists({ _id: input.contactId, status: 'active' })) throw new AppError('USER_NOT_FOUND');
    if (input.mediaId) { await assertMediaKind(user._id, input.mediaId, input.type); await claimMedia(user._id, input.mediaId, 'chat'); }
    const mentions = input.mentions.length ? await Member.find({ space: space._id, user: { $in: input.mentions, $ne: user._id }, state: 'active' }).distinct('user') : [];
    let message;
    try {
      message = await persist(space, user._id, {
        clientId: input.clientId, type: input.type, text: said.trim(), searchKey: foldText(said).slice(0, 2000), ...(input.style && { style: input.style }), ...(input.location && { location: input.location }), media: input.mediaId ?? null, contact: input.contactId ?? null, replyTo: input.replyTo ?? null,
        sticker: input.sticker ? await stickerValue(user._id, input.sticker) : null, poll: input.poll ? (await createPoll(user._id, input.poll, { kind, id: space._id }))._id : null, mentions, announcement: input.announcement, ...extra,
      });
    } catch (err) {
      if (input.mediaId) await releaseMedia([input.mediaId]);
      if (isDuplicate(err)) return { space, message: await seen() };
      throw err;
    }
    await broadcast(space, 'message:new', message);
    await track(user._id, 'roomMessages');
    await cfg.afterMessage?.(space, user, message);
    const route = `/${plural}/${space._id}`;
    for (const u of mentions) await notify({ user: u, kind: 'mention', actor: user._id, data: { event: 'mention', route, name: space.name } });
    if (input.announcement) {
      const all = await Member.find({ space: space._id, state: 'active', silent: false, user: { $ne: user._id } }).limit(5000).distinct('user');
      for (const u of all) await notify({ user: u, kind, actor: user._id, data: { event: 'announcement', route, name: space.name, text: said.slice(0, 160) } });
    }
    return { space, message };
  }

  // ---------- Membership ----------
  async function activateMember(space, userId, role = 'member') {
    await inTransaction(async (session) => {
      const m = await Member.findOne({ space: space._id, user: userId }).session(session).lean();
      if (m?.state === 'active') return;
      // Counting and the limit are one step, so the last place cannot be given twice.
      const room = await Space.findOneAndUpdate({ _id: space._id, $expr: { $lt: ['$memberCount', '$maxMembers'] } }, { $inc: { memberCount: 1 } }, { session, returnDocument: 'after' }).lean();
      if (!room) throw new AppError('SPACE_FULL');
      await Member.updateOne({ space: space._id, user: userId }, { state: 'active', role, joinedAt: new Date(), readSeq: room.lastSeq, bannedUntil: null }, { upsert: true, session });
    });
    joinChannel(userId, channel(space._id));
    tellMember(space, userId, 'active');
    await track(userId, kind === 'room' ? 'roomsJoined' : 'groupsJoined');
  }
  async function dropMember(space, userId, next) {
    // A public room remembers where I stopped, and that I was muted: leaving and coming back resets neither.
    const { lastSeq } = cfg.clearsOnExit ? await Space.findById(space._id).select('lastSeq').lean() : {};
    const state = next ?? (cfg.clearsOnExit ? { state: 'left', role: 'member', clearedSeq: lastSeq } : undefined);
    const before = await inTransaction(async (session) => {
      const m = state ? await Member.findOneAndUpdate({ space: space._id, user: userId }, state, { session, upsert: state.state === 'banned' }).lean() : await Member.findOneAndDelete({ space: space._id, user: userId }, { session }).lean();
      if (m?.state === 'active') await Space.updateOne({ _id: space._id }, { $inc: { memberCount: -1 } }, { session });
      return m;
    });
    leaveChannel(userId, channel(space._id));
    tellMember(space, userId, next?.state ?? 'none');
    await cfg.onLeave?.(space, userId);
    return before;
  }
  /** Out of every room at once, when the person signs out. Places and roles stay, as with a normal exit. */
  async function exitAll(userId) {
    for (const spaceId of await Member.find({ user: userId, state: 'active' }).distinct('space')) {
      const space = await Space.findById(spaceId).lean();
      if (space?.status === 'active') await exit(space, userId);
    }
  }
  async function exit(space, userId) {
    await Member.updateOne({ space: space._id, user: userId, state: 'active' }, { clearedSeq: space.lastSeq, readSeq: space.lastSeq });
    leaveChannel(userId, channel(space._id));
    await cfg.onLeave?.(space, userId);
    await redis.del(`entrance:${space._id}:${userId}`); // the next entrance is a real one
  }
  async function join(user, spaceId, { invited = false, passed = false } = {}) {
    const space = await getSpace(spaceId);
    const m = await getMember(spaceId, user._id);
    if (m?.state === 'active') return 'active';
    const team = cfg.teamManages && await managesRooms(user._id);
    if (space.passKey && !passed && !team && !sameId(space.creator ?? space.owner, user._id)) throw new AppError('ROOM_PASSWORD');
    if (m?.state === 'banned' && !team) throw new AppError('SPACE_BANNED', { until: m.bannedUntil });
    const welcome = invited || team || m?.state === 'invited';
    if (!welcome && space.joinMode === 'invite') throw new AppError(cfg.guestRead(space) ? 'FORBIDDEN' : 'NOT_FOUND');
    if (!welcome && space.joinMode === 'approval') {
      await Member.updateOne({ space: space._id, user: user._id }, { state: 'pending' }, { upsert: true });
      const staff = await Member.find({ space: space._id, state: 'active', role: { $in: Object.keys(roles).filter((r) => roles[r] >= needed(space, 'approve')) } }).limit(20).distinct('user');
      for (const u of staff) await notify({ user: u, kind, actor: user._id, data: { event: 'space_request', route: `/${plural}/${space._id}/members`, name: space.name } });
      return 'pending';
    }
    if (space.locked && !welcome) throw new AppError('SPACE_LOCKED');
    await activateMember(space, user._id);
    if (m?.state === 'invited') await settleInvites(space._id, user._id, 'accepted');
    if (cfg.announceJoin) await systemMessage(space, user._id, 'joined');
    return 'active';
  }
  async function create(user, body) {
    const settings = await spaceCfg();
    const { tier, ...benefits } = await benefitsOf(user._id);
    if (settings.creation === 'admins' || (settings.creation === 'vip' && !tier)) throw new AppError('FORBIDDEN');
    const limit = settings.maxOwned + ((kind === 'room' ? benefits.extraRooms : benefits.extraGroups) ?? 0);
    if (await Space.countDocuments({ owner: user._id, status: 'active' }) >= limit) throw new AppError('LIMIT_REACHED', { max: limit });
    const space = (await Space.create({ ...(await clean(body)), owner: user._id, creator: user._id, maxMembers: Math.min(body.maxMembers ?? settings.maxMembers, settings.maxMembers) })).toObject();
    await activateMember(space, user._id, 'owner');
    if (kind === 'group') await track(user._id, 'groupsCreated');
    return space;
  }
  async function clean(body, self = null) {
    const { registration } = await getSettings();
    const out = { ...body };
    for (const f of ['name', 'description', 'rules', 'welcome']) if (body[f] && containsWord(body[f], registration.bannedWords)) throw new AppError('NAME_NOT_ALLOWED');
    if (body.name) {
      if (containsWord(body.name, registration.reservedWords)) throw new AppError('NAME_RESERVED');
      out.nameKey = nameKey(body.name);
      // Public rooms are found by name, so two rooms may not share one.
      if (cfg.uniqueNames && (await spaceCfg()).uniqueNames !== false
        && await Space.exists({ nameKey: out.nameKey, status: 'active', ...(self && { _id: { $ne: self } }) })) throw new AppError('ROOM_NAME_TAKEN');
    }
    return out;
  }

  // ---------- Endpoints ----------
  const api = createApi(cfg.tag, `/api/v1/${plural}`);
  const byId = z.object({ id });
  const byUser = z.object({ id, userId: id });
  const byMessage = z.object({ id, messageId: id });
  const reason = z.string().trim().max(300).default('');
  const Info = { name: z.string().trim().min(2).max(60), description: z.string().trim().max(1000), rules: z.string().trim().max(3000), welcome: z.string().trim().max(500), joinMode: z.enum(['open', 'approval', 'invite']), maxMembers: z.number().int().min(2), ...cfg.input };
  const Controls = { locked: z.boolean(), readOnly: z.boolean(), slowSeconds: z.number().int().min(0).max(3600), blockedTypes: z.array(z.enum([...TYPES, 'media'])).max(12), blockLinks: z.boolean() };

  cfg.routes?.before?.({ api, Space, Member, SpaceDto, toSpaces, enter });

  api.route({
    method: 'get', path: '/mine', summary: `${K}s I am in`, query: pageQuery().extend({ state: z.enum(['active', 'invited', 'pending']).default('active') }), response: page(SpaceDto),
    handler: async ({ user, query }) => {
      const ids = await Member.find({ user: user._id, state: query.state }).distinct('space');
      const rows = await Space.find({ _id: { $in: ids }, status: 'active', ...cursorFilter(query.cursor, 'lastMessageAt') }).sort({ lastMessageAt: -1, _id: -1 }).limit(query.limit + 1).lean();
      const p = paginate(rows, query.limit, 'lastMessageAt');
      return { items: await toSpaces(user._id, p.items), nextCursor: p.nextCursor };
    },
  });
  api.route({ method: 'post', path: '/', summary: `Create a ${kind}`, status: 201, limit: [10, 3600], body: z.object({ ...Object.fromEntries(Object.entries(Info).map(([k, s]) => [k, k === 'name' ? s : s.optional()])) }), response: SpaceDto, handler: async ({ user, body }) => one(user._id, (await create(user, body))._id) });
  api.route({ method: 'get', path: '/:id', summary: `One ${kind}`, params: byId, response: SpaceDto, handler: async ({ user, params }) => {
    const space = await getSpace(params.id);
    const m = await getMember(params.id, user._id);
    if (!cfg.guestRead(space) && !['active', 'invited', 'pending'].includes(m?.state)) throw new AppError('NOT_FOUND');
    return (await toSpaces(user._id, [space]))[0];
  } });
  api.route({
    method: 'patch', path: '/:id', summary: 'Change information, restrictions or permissions', params: byId,
    body: z.strictObject({ ...Info, ...Controls, permissions: z.partialRecord(z.enum(ACTIONS), z.number().int().min(1).max(top)) }).partial(), response: SpaceDto,
    handler: async ({ user, params, body }) => {
      const { space, member } = await enter(user._id, params.id, { action: 'editInfo' });
      // Only the owner decides who may do what.
      if (body.permissions && rank(member) < top) throw new AppError('FORBIDDEN');
      if (body.maxMembers) body.maxMembers = Math.min(body.maxMembers, (await spaceCfg()).maxMembers);
      const set = await clean(body, space._id);
      await Space.updateOne({ _id: space._id }, { $set: set });
      await log(space, user._id, 'settings', null, body);
      for (const [field, on, off] of [['locked', 'locked', 'unlocked'], ['readOnly', 'read_only', 'read_all'], ['blockLinks', 'links_off', 'links_on']]) {
        if (body[field] !== undefined && body[field] !== space[field]) await announce(space, user._id, body[field] ? on : off);
      }
      if (body.slowSeconds !== undefined && body.slowSeconds !== space.slowSeconds) await announce(space, user._id, body.slowSeconds ? 'slow_on' : 'slow_off', null, body.slowSeconds);
      emitTo(channel(space._id), `${kind}:update`, { id: String(space._id) });
      return one(user._id, space._id);
    },
  });
  for (const part of ['image', 'cover', ...(cfg.mediaParts ?? [])]) {
    api.route({
      method: 'put', path: `/:id/${part}`, summary: `Set or remove the ${part}`, params: byId, body: z.object({ mediaId: id.nullable() }), response: SpaceDto,
      handler: async ({ user, params, body }) => {
        const { space } = await enter(user._id, params.id, { action: 'editInfo' });
        const media = body.mediaId && await claimMedia(user._id, body.mediaId, 'space');
        await Space.updateOne({ _id: space._id }, { [`${part}Url`]: media?.url ?? null, [`${part}Media`]: media?._id ?? null });
        if (space[`${part}Media`]) await releaseMedia([space[`${part}Media`]]);
        await log(space, user._id, part);
        emitTo(channel(space._id), `${kind}:update`, { id: String(space._id) });
        return one(user._id, space._id);
      },
    });
  }
  async function remove(space) {
    await Space.updateOne({ _id: space._id }, { status: 'removed' });
    emitTo(channel(space._id), `${kind}:removed`, { id: String(space._id) });
    closeChannel(channel(space._id));
    await cfg.onRemove?.(space);
  }
  api.route({
    method: 'delete', path: '/:id', summary: `Delete the ${kind} (owner only)`, params: byId, body: z.object({ confirm: z.literal('DELETE') }), response: ok,
    handler: async ({ user, params }) => {
      const { space, member } = await enter(user._id, params.id);
      if (rank(member) < top) throw new AppError('FORBIDDEN');
      await log(space, user._id, 'delete');
      await remove(space);
      return OK;
    },
  });
  async function transfer(space, to) {
    const next = await Member.findOne({ space: space._id, user: to, state: 'active' }).lean();
    if (!next) throw new AppError('NOT_MEMBER');
    await inTransaction(async (session) => {
      await Member.updateOne({ space: space._id, user: space.owner }, { role: 'admin' }, { session });
      await Member.updateOne({ _id: next._id }, { role: 'owner' }, { session });
      await Space.updateOne({ _id: space._id }, { owner: to }, { session });
    });
    await notify({ user: to, kind, data: { event: 'space_role', route: `/${plural}/${space._id}`, name: space.name } });
  }
  api.route({
    method: 'post', path: '/:id/transfer', summary: 'Give the ownership to a member', params: byId, body: z.object({ userId: id }), response: ok,
    handler: async ({ user, params, body }) => {
      const { space } = await enter(user._id, params.id);
      // Only the creator can hand the place over. Nobody can take it from them, the team included.
      if (!sameId(space.owner, user._id)) throw new AppError('OWNER_PROTECTED');
      if (sameId(body.userId, space.owner)) throw new AppError('CANNOT_TARGET_SELF');
      await transfer(space, body.userId);
      await log(space, user._id, 'transfer', body.userId);
      await announce(space, user._id, 'transfer', body.userId);
      return OK;
    },
  });

  api.route({ method: 'post', path: '/:id/join', summary: 'Join, ask to join, or accept an invitation', limit: [30, 60], params: byId, response: z.object({ state: z.enum(['active', 'pending']) }), handler: async ({ user, params }) => ({ state: await join(user, params.id) }) });
  api.route({
    method: 'post', path: '/:id/leave', summary: 'Leave, withdraw a request, or refuse an invitation', params: byId, response: ok,
    handler: async ({ user, params }) => {
      const space = await getSpace(params.id);
      if (sameId(space.owner, user._id)) throw new AppError('FORBIDDEN', { reason: 'transfer_first' });
      const m = await getMember(params.id, user._id);
      if (!m || ['banned', 'left'].includes(m.state)) throw new AppError('NOT_FOUND');
      await dropMember(space, user._id);
      if (m.state === 'invited') await settleInvites(space._id, user._id, 'declined');
      return OK;
    },
  });
  if (cfg.clearsOnExit) {
    api.route({
      method: 'post', path: '/:id/exit', summary: 'Go out of the room for now', params: byId, response: ok,
      description: 'Everyone may, the owner too. The place and the role stay, so coming back needs no approval; messages from before disappear for this person only.',
      handler: async ({ user, params }) => {
        const space = await getSpace(params.id);
        await exit(space, user._id);
        return OK;
      },
    });
  }
  api.route({
    method: 'patch', path: '/:id/me', summary: 'My notification setting here', params: byId, body: z.object({ silent: z.boolean() }), response: ok,
    handler: async ({ user, params, body }) => { const { member } = await enter(user._id, params.id); await Member.updateOne({ _id: member._id }, body); return OK; },
  });

  const MemberDto = z.object({ user: UserCard, role: z.string(), rank: z.number(), state: z.string(), mutedUntil: z.string().nullable(), bannedUntil: z.string().nullable(), joinedAt: z.string(), badges: z.array(BadgeView) });
  api.route({
    method: 'get', path: '/:id/members', summary: 'Members; staff can also list requests and bans', params: byId, query: pageQuery(100).extend({ state: z.enum(['active', 'pending', 'invited', 'banned']).default('active'), roles: z.string().max(100).optional().describe('only these roles, separated by commas'), q: z.string().trim().max(40).optional().describe('names or usernames that start with this, for an @mention') }), response: page(MemberDto),
    handler: async ({ user, params, query }) => {
      const { space } = await enter(user._id, params.id, { read: query.state === 'active', action: { pending: 'approve', invited: 'invite', banned: 'ban' }[query.state] });
      let named = null;
      if (query.q) {
        const start = new RegExp(`^${escapeRegex(query.q.replace(/^@/, ''))}`, 'i');
        named = await User.find({ status: 'active', $or: [{ username: start }, { displayName: start }, { nameKey: new RegExp(`^${escapeRegex(nameKey(query.q.replace(/^@/, '')))}`) }] }).limit(300).distinct('_id');
      }
      const rows = await Member.find({ space: space._id, state: query.state, ...(named && { user: { $in: named } }), ...(query.roles && { role: { $in: query.roles.split(',').filter((r) => r in roles) } }), ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean();
      const { items, nextCursor } = paginate(rows, query.limit, '_id');
      const [cards, badges] = await Promise.all([cardMap(user._id, items.map((m) => m.user)), UserBadge.find({ user: { $in: items.map((m) => m.user) }, scope: channel(space._id), ...live() }).populate('badge').lean()]);
      return { nextCursor, items: items.filter((m) => cards.has(String(m.user))).map((m) => ({ user: cards.get(String(m.user)), role: m.role, rank: roles[m.role] ?? 0, state: m.state, mutedUntil: m.mutedUntil, bannedUntil: m.bannedUntil, joinedAt: m.joinedAt, badges: badges.filter((b) => sameId(b.user, m.user) && b.badge).map((b) => toBadge(b.badge)) })) };
    },
  });
  // ---------- The creator's own tools: empty a whole list at once, or start the place over ----------
  if (cfg.creatorTools) {
    const LISTS = { owners: ['owner', 'super_admin'], admins: ['admin', 'moderator'], members: ['member'] };
    async function asCreator(userId, spaceId) {
      const { space, member } = await enter(userId, spaceId);
      if (member?.staff || !sameId(space.creator, userId)) throw new AppError('CREATOR_ONLY');
      return space;
    }
    /** Back to an ordinary member, or out of the place. The creator is never touched. */
    async function clearList(space, what, by) {
      const keep = { space: space._id, user: { $ne: space.creator } };
      if (what === 'bans') {
        const ids = await Member.find({ ...keep, state: 'banned' }).distinct('user');
        await Member.deleteMany({ ...keep, state: 'banned' });
        return ids.length;
      }
      const filter = { ...keep, state: 'active', role: { $in: LISTS[what] } };
      const ids = await Member.find(filter).distinct('user');
      if (!ids.length) return 0;
      if (what === 'members') {
        const { lastSeq } = await Space.findById(space._id).select('lastSeq').lean();
        await inTransaction(async (session) => {
          await Member.updateMany(filter, cfg.clearsOnExit ? { state: 'left', role: 'member', clearedSeq: lastSeq } : { state: 'left' }, { session });
          await Space.updateOne({ _id: space._id }, { $inc: { memberCount: -ids.length } }, { session });
        });
        for (const u of ids) { leaveChannel(u, channel(space._id)); tellMember(space, u, 'left'); }
        for (const step of cfg.onClear ?? []) await step(space, ids);
      } else {
        await Member.updateMany(filter, { role: 'member' });
        // Whoever held the place goes back to the creator.
        if (what === 'owners' && !sameId(space.owner, space.creator)) {
          await Member.updateOne({ space: space._id, user: space.creator }, { role: 'owner' });
          await Space.updateOne({ _id: space._id }, { owner: space.creator });
        }
        for (const u of ids) tellMember(space, u, 'active');
      }
      await log(space, by, 'clear', null, { what, count: ids.length });
      return ids.length;
    }
    async function eraseAll(space) {
      for (;;) {
        const rows = await Msg.find({ space: space._id }).select('media poll').limit(500).lean();
        if (!rows.length) break;
        const ids = rows.map((m) => m._id);
        const media = rows.map((m) => m.media).filter(Boolean);
        if (media.length) await releaseMedia(media);
        await Promise.all([Reaction.deleteMany({ message: { $in: ids } }), mongoose.model('Poll').deleteMany({ _id: { $in: rows.map((m) => m.poll).filter(Boolean) } })]);
        await Msg.deleteMany({ _id: { $in: ids } });
      }
      emitTo(channel(space._id), `${kind}:purged`, { id: String(space._id), before: new Date().toISOString() });
    }
    api.route({
      method: 'get', path: '/:id/lists', summary: 'How many owners, admins, members and bans (creator only)', params: byId,
      response: z.object({ owners: z.number(), admins: z.number(), members: z.number(), bans: z.number() }),
      handler: async ({ user, params }) => {
        const space = await asCreator(user._id, params.id);
        const keep = { space: space._id, user: { $ne: space.creator } };
        const count = (role) => Member.countDocuments({ ...keep, state: 'active', role: { $in: role } });
        const [owners, admins, members, bans] = await Promise.all([count(LISTS.owners), count(LISTS.admins), count(LISTS.members), Member.countDocuments({ ...keep, state: 'banned' })]);
        return { owners, admins, members, bans };
      },
    });
    api.route({
      method: 'post', path: '/:id/clear', summary: 'Empty one list (creator only): owners and admins become members, members leave, bans are lifted', limit: [20, 3600], params: byId,
      body: z.object({ what: z.enum(['owners', 'admins', 'members', 'bans']) }), response: z.object({ count: z.number() }),
      handler: async ({ user, params, body }) => {
        const space = await asCreator(user._id, params.id);
        const count = await clearList(space, body.what, user._id);
        if (count) await announce(space, user._id, `clear_${body.what}`, null, String(count));
        emitTo(channel(space._id), `${kind}:update`, { id: String(space._id) });
        return { count };
      },
    });
    api.route({
      method: 'post', path: '/:id/reset', summary: 'Start the place over (creator only): roles and bans cleared, messages erased, settings back to default. Members, name, picture and bought looks stay.', limit: [5, 3600], params: byId,
      body: z.object({ confirm: z.literal('RESET') }), response: ok,
      handler: async ({ user, params }) => {
        const space = await asCreator(user._id, params.id);
        for (const what of ['owners', 'admins', 'bans']) await clearList(space, what, user._id);
        await Space.updateOne({ _id: space._id }, { $set: { description: '', rules: '', welcome: '', locked: false, readOnly: false, slowSeconds: 0, blockedTypes: [], blockLinks: false, permissions: {}, guard: {}, joinMode: cfg.joinMode, ...cfg.resetFields } });
        await eraseAll(space);
        await log(space, user._id, 'reset');
        await announce(space, user._id, 'reset');
        emitTo(channel(space._id), `${kind}:update`, { id: String(space._id) });
        return OK;
      },
    });
  }

  api.route({
    method: 'post', path: '/:id/invite', summary: 'Invite people by account', limit: [60, 3600], params: byId, body: z.object({ userIds: z.array(id).min(1).max(50) }), response: z.object({ invited: z.number() }),
    handler: async ({ user, params, body }) => {
      const { space } = await enter(user._id, params.id, { action: 'invite' });
      let invited = 0;
      for (const userId of new Set(body.userIds)) {
        const rel = await relationTo(user._id, userId);
        const m = await getMember(space._id, userId);
        if (rel.self || rel.blockedMe || rel.blockedByMe || ['active', 'invited', 'banned'].includes(m?.state)) continue;
        const target = await User.findOne({ _id: userId, status: 'active' }).select('privacy inviteBlocks').lean();
        // The person decides who may invite them, and may refuse one inviter for good.
        if (!target || !allows(target, 'invites', rel) || target.inviteBlocks?.some((b) => sameId(b, user._id))) continue;
        if (m?.state === 'pending') await activateMember(space, userId);
        else {
          await Member.updateOne({ space: space._id, user: userId }, { state: 'invited', invitedBy: user._id }, { upsert: true });
          const card = (await spaceCfg()).dmInvites && await sendInvite(user._id, userId, { kind, id: String(space._id), to: String(userId), name: space.name, imageUrl: space.imageUrl ?? null });
          if (!card) await notify({ user: userId, kind, actor: user._id, data: { event: 'space_invite', route: `/${plural}/${space._id}`, name: space.name } });
        }
        invited += 1;
      }
      return { invited };
    },
  });
  api.route({
    method: 'delete', path: '/:id/invite/:userId', summary: 'Take back an invitation that was not answered yet', params: byUser, response: ok,
    description: 'The one who invited may, and anyone allowed to invite in this place. The card in the private chat then says it was cancelled.',
    handler: async ({ user, params }) => {
      const space = await getSpace(params.id);
      const m = await getMember(space._id, params.userId);
      if (m?.state !== 'invited') throw new AppError('NOT_FOUND');
      if (!sameId(m.invitedBy, user._id)) await enter(user._id, params.id, { action: 'invite' });
      await Member.deleteOne({ _id: m._id, state: 'invited' });
      await settleInvites(space._id, params.userId, 'cancelled');
      await log(space, user._id, 'uninvite', params.userId);
      return OK;
    },
  });
  for (const yes of [true, false]) {
    api.route({
      method: 'post', path: `/:id/requests/:userId/${yes ? 'approve' : 'reject'}`, summary: `${yes ? 'Approve' : 'Reject'} a join request`, params: byUser, response: ok,
      handler: async ({ user, params }) => {
        const { space } = await enter(user._id, params.id, { action: 'approve' });
        if (!await Member.exists({ space: space._id, user: params.userId, state: 'pending' })) throw new AppError('NOT_FOUND');
        if (yes) { await activateMember(space, params.userId); await notify({ user: params.userId, kind, data: { event: 'space_approved', route: `/${plural}/${space._id}`, name: space.name } }); } else await dropMember(space, params.userId);
        await log(space, user._id, yes ? 'approve' : 'reject', params.userId);
        return OK;
      },
    });
  }

  /** A moderator can act only on people below their own rank; nobody can act on the owner. */
  async function over(user, params, action) {
    const { space, member } = await enter(user._id, params.id, { action });
    if (sameId(params.userId, user._id)) throw new AppError('CANNOT_TARGET_SELF');
    const target = await getMember(space._id, params.userId);
    if (sameId(space.owner, params.userId)) throw new AppError('OWNER_PROTECTED');
    if (rank(target) >= rank(member)) throw new AppError('FORBIDDEN');
    return { space, member, target };
  }
  api.route({
    method: 'put', path: '/:id/members/:userId/role', summary: 'Change a role; only to roles below mine', params: byUser, body: z.object({ role: z.enum(Object.keys(roles).filter((r) => r !== 'owner')) }), response: ok,
    handler: async ({ user, params, body }) => {
      const { space, member, target } = await over(user, params, 'assignRoles');
      if (target?.state !== 'active') throw new AppError('NOT_MEMBER');
      if (roles[body.role] >= rank(member)) throw new AppError('FORBIDDEN');
      await Member.updateOne({ _id: target._id }, { role: body.role });
      await log(space, user._id, 'role', params.userId, { from: target.role, to: body.role });
      if (body.role !== target.role) await announce(space, user._id, 'role', params.userId, body.role);
      tellMember(space, params.userId, 'active');
      await notify({ user: params.userId, kind, data: { event: 'space_role', route: `/${plural}/${space._id}`, name: space.name } });
      return OK;
    },
  });
  // ---------- Lists by hand ----------
  // Anyone can be put on a list by username, inside the place or not: as a member, with a role below
  // mine, or banned. Taking them off is the usual remove, role and unban.
  const LIST_ROLES = Object.keys(roles).filter((r) => r !== 'owner');
  api.route({
    method: 'post', path: '/:id/roster', summary: 'Put an account on a list by its username: a role, or a ban', limit: [60, 600], params: byId,
    body: z.object({ username: z.string().trim().min(2).max(40), role: z.enum([...LIST_ROLES, 'banned']), hours: z.number().int().min(0).max(8760).default(0), reason }),
    response: z.object({ user: UserCard, role: z.string() }),
    handler: async ({ user, params, body }) => {
      const name = body.username.replace(/^@/, '').toLowerCase();
      const target = await User.findOne({ $or: [{ username: name }, { publicId: name }], status: 'active' }).select('_id botRole').lean();
      if (!target || target.botRole) throw new AppError('USER_NOT_FOUND');
      const ban = body.role === 'banned';
      const { space, member, target: there } = await over(user, { id: params.id, userId: target._id }, ban ? 'ban' : 'assignRoles');
      if (ban) {
        await dropMember(space, target._id, { state: 'banned', role: 'member', bannedUntil: body.hours ? new Date(Date.now() + body.hours * 36e5) : null });
        await log(space, user._id, 'ban', target._id, { hours: body.hours, byHand: true }, body.reason);
        await announce(space, user._id, 'ban', target._id, body.hours);
      } else {
        if (roles[body.role] >= rank(member)) throw new AppError('FORBIDDEN');
        if (there?.state === 'banned') await Member.deleteOne({ _id: there._id });
        if (there?.state !== 'active') {
          await activateMember(space, target._id, body.role);
          // Put there by the team: the password does not stop them.
          if (space.passKey) await Member.updateOne({ space: space._id, user: target._id }, { passKey: space.passKey });
        } else await Member.updateOne({ _id: there._id }, { role: body.role });
        await log(space, user._id, 'role', target._id, { from: there?.state === 'active' ? there.role : null, to: body.role, byHand: true });
        if (body.role !== 'member') await announce(space, user._id, 'role', target._id, body.role);
        tellMember(space, target._id, 'active');
        await notify({ user: target._id, kind, data: { event: 'space_role', route: `/${plural}/${space._id}`, name: space.name } });
      }
      return { user: (await publicCards([target._id])).get(String(target._id)), role: body.role };
    },
  });

  // ---------- Password ----------
  const hashPassword = (password, salt = crypto.randomBytes(16).toString('base64url')) => `${salt}:${crypto.scryptSync(password, salt, 32).toString('base64url')}`;
  const samePassword = (password, stored) => {
    const [salt, hash] = String(stored).split(':');
    const made = Buffer.from(hashPassword(password, salt).split(':')[1]);
    const kept = Buffer.from(hash ?? '');
    return made.length === kept.length && crypto.timingSafeEqual(made, kept);
  };
  api.route({
    method: 'put', path: '/:id/password', summary: 'Close with a password, change it, or open again (null); creator only', limit: [20, 3600], params: byId,
    description: 'The creator always enters without it. A new password asks everyone else again.',
    body: z.object({ password: z.string().min(4).max(32).nullable() }), response: ok,
    handler: async ({ user, params, body }) => {
      const space = await getSpace(params.id);
      if (!sameId(space.creator ?? space.owner, user._id)) throw new AppError('CREATOR_ONLY');
      await Space.updateOne({ _id: space._id }, body.password ? { passwordHash: hashPassword(body.password), passKey: crypto.randomBytes(12).toString('base64url') } : { passwordHash: null, passKey: null });
      await log(space, user._id, body.password ? 'password_on' : 'password_off', null);
      emitTo(channel(space._id), `${kind}:update`, { id: String(space._id) });
      return OK;
    },
  });
  api.route({
    method: 'post', path: '/:id/unlock', summary: 'Type the password once; joins too when needed', limit: [10, 600], params: byId,
    body: z.object({ password: z.string().min(1).max(32) }), response: z.object({ state: z.enum(['active', 'pending']) }),
    handler: async ({ user, params, body }) => {
      const space = await getSpace(params.id);
      if (!space.passKey) return { state: (await getMember(space._id, user._id))?.state === 'active' ? 'active' : await join(user, params.id) };
      if (!samePassword(body.password, space.passwordHash)) throw new AppError('ROOM_PASSWORD_WRONG');
      const m = await getMember(space._id, user._id);
      const state = m?.state === 'active' ? 'active' : await join(user, params.id, { passed: true });
      await Member.updateOne({ space: space._id, user: user._id }, { passKey: space.passKey });
      return { state };
    },
  });

  api.route({
    method: 'post', path: '/:id/members/:userId/mute', summary: 'Mute for some minutes (0 lifts it)', params: byUser, body: z.object({ minutes: z.number().int().min(0).max(525600), reason }), response: ok,
    handler: async ({ user, params, body }) => {
      const { space, target } = await over(user, params, 'mute');
      if (target?.state !== 'active') throw new AppError('NOT_MEMBER');
      await Member.updateOne({ _id: target._id }, { mutedUntil: body.minutes ? new Date(Date.now() + body.minutes * 60_000) : null });
      await log(space, user._id, body.minutes ? 'mute' : 'unmute', params.userId, { minutes: body.minutes }, body.reason);
      await announce(space, user._id, body.minutes ? 'mute' : 'unmute', params.userId, body.minutes);
      tellMember(space, params.userId, 'active');
      return OK;
    },
  });
  api.route({
    method: 'post', path: '/:id/members/:userId/remove', summary: 'Remove a member; they may join again', params: byUser, body: z.object({ reason }), response: ok,
    handler: async ({ user, params, body }) => {
      const { space, target } = await over(user, params, 'kick');
      if (!target || ['banned', 'left'].includes(target.state)) throw new AppError('NOT_MEMBER');
      await dropMember(space, params.userId);
      await log(space, user._id, 'remove', params.userId, null, body.reason);
      await announce(space, user._id, 'remove', params.userId);
      return OK;
    },
  });
  api.route({
    method: 'post', path: '/:id/members/:userId/ban', summary: 'Ban for some hours (0 = for good)', params: byUser, body: z.object({ hours: z.number().int().min(0).max(8760).default(0), reason }), response: ok,
    handler: async ({ user, params, body }) => {
      const { space } = await over(user, params, 'ban');
      await dropMember(space, params.userId, { state: 'banned', role: 'member', bannedUntil: body.hours ? new Date(Date.now() + body.hours * 36e5) : null });
      await log(space, user._id, 'ban', params.userId, { hours: body.hours }, body.reason);
      await announce(space, user._id, 'ban', params.userId, body.hours);
      return OK;
    },
  });
  api.route({
    method: 'post', path: '/:id/members/:userId/unban', summary: 'Lift a ban', params: byUser, response: ok,
    handler: async ({ user, params }) => {
      const { space } = await enter(user._id, params.id, { action: 'ban' });
      if (!(await Member.deleteOne({ space: space._id, user: params.userId, state: 'banned' })).deletedCount) throw new AppError('NOT_FOUND');
      await log(space, user._id, 'unban', params.userId);
      await announce(space, user._id, 'unban', params.userId);
      return OK;
    },
  });
  api.route({
    method: 'post', path: '/:id/members/:userId/badge', summary: 'Give or take a badge that owners may assign; never changes permissions', params: byUser, body: z.object({ badgeId: id, give: z.boolean() }), response: ok,
    handler: async ({ user, params, body }) => {
      const { space } = await enter(user._id, params.id, { action: 'assignBadges' });
      if ((await getMember(space._id, params.userId))?.state !== 'active') throw new AppError('NOT_MEMBER');
      if (!await Catalog.badges.exists({ _id: body.badgeId, scope: kind, ownerAssignable: true, official: false, active: true, archived: false })) throw new AppError('NOT_AVAILABLE');
      const scope = channel(space._id);
      if (body.give) await giveBadge({ user: params.userId, badge: body.badgeId, source: 'assigned', scope, by: user._id });
      else await UserBadge.deleteOne({ user: params.userId, badge: body.badgeId, scope });
      await log(space, user._id, body.give ? 'badge' : 'unbadge', params.userId, { badge: body.badgeId });
      return OK;
    },
  });
  api.route({ method: 'get', path: '/:id/badges', summary: 'Badges the owner may give here', params: byId, response: z.array(BadgeView), handler: async ({ user, params }) => { await enter(user._id, params.id); return (await Catalog.badges.find({ scope: kind, ownerAssignable: true, official: false, active: true, archived: false }).lean()).map(toBadge); } });
  api.route({
    method: 'get', path: '/:id/log', summary: 'Moderation history', params: byId, query: pageQuery(), response: page(z.object({ id: z.string(), action: z.string(), actor: UserCard.nullable(), target: UserCard.nullable(), details: z.any(), reason: z.string(), createdAt: z.string() })),
    handler: async ({ user, params, query }) => {
      const { space } = await enter(user._id, params.id, { action: 'viewLog' });
      const rows = await Log.find({ space: space._id, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean();
      const { items, nextCursor } = paginate(rows, query.limit, '_id');
      const cards = await cardMap(user._id, items.flatMap((l) => [l.actor, l.target]).filter(Boolean));
      return { nextCursor, items: items.map((l) => ({ id: l._id, action: l.action, actor: cards.get(String(l.actor)) ?? null, target: cards.get(String(l.target)) ?? null, details: l.details ?? null, reason: l.reason ?? '', createdAt: l.createdAt })) };
    },
  });

  const InviteDto = z.object({ id: z.string(), code: z.string(), uses: z.number(), maxUses: z.number(), expiresAt: z.string().nullable(), revoked: z.boolean() });
  const toInvite = (i) => ({ id: i._id, code: i.code, uses: i.uses, maxUses: i.maxUses, expiresAt: i.expiresAt ?? null, revoked: i.revoked });
  api.route({ method: 'get', path: '/:id/links', summary: 'Invitation links', params: byId, response: z.array(InviteDto), handler: async ({ user, params }) => { await enter(user._id, params.id, { action: 'invite' }); return (await Invite.find({ space: params.id, revoked: false }).sort({ _id: -1 }).limit(50).lean()).map(toInvite); } });
  api.route({
    method: 'post', path: '/:id/links', summary: 'Create an invitation link', limit: [20, 3600], params: byId, body: z.object({ maxUses: z.number().int().min(0).max(10000).default(0), hours: z.number().int().min(0).max(8760).default(0) }), response: InviteDto,
    handler: async ({ user, params, body }) => {
      const { space } = await enter(user._id, params.id, { action: 'invite' });
      const link = await Invite.create({ space: space._id, by: user._id, code: crypto.randomBytes(12).toString('base64url'), maxUses: body.maxUses, expiresAt: body.hours ? new Date(Date.now() + body.hours * 36e5) : null });
      await log(space, user._id, 'link');
      return toInvite(link);
    },
  });
  api.route({ method: 'delete', path: '/:id/links/:linkId', summary: 'Revoke a link', params: z.object({ id, linkId: id }), response: ok, handler: async ({ user, params }) => { const { space } = await enter(user._id, params.id, { action: 'invite' }); await Invite.updateOne({ _id: params.linkId, space: space._id }, { revoked: true }); await log(space, user._id, 'unlink'); return OK; } });
  api.route({
    method: 'post', path: '/join/:code', summary: 'Join with an invitation link', limit: [20, 600], params: z.object({ code: z.string().regex(/^[A-Za-z0-9_-]{16}$/) }), response: SpaceDto,
    handler: async ({ user, params }) => {
      const link = await Invite.findOne({ code: params.code, revoked: false }).lean();
      if (!link || (link.expiresAt && link.expiresAt < new Date())) throw new AppError('NOT_FOUND');
      if ((await getMember(link.space, user._id))?.state !== 'active') {
        const used = await Invite.findOneAndUpdate({ _id: link._id, $or: [{ maxUses: 0 }, { $expr: { $lt: ['$uses', '$maxUses'] } }] }, { $inc: { uses: 1 } });
        if (!used) throw new AppError('NOT_FOUND');
        await join(user, link.space, { invited: true }).catch(async (err) => { await Invite.updateOne({ _id: link._id }, { $inc: { uses: -1 } }); throw err; });
      }
      return one(user._id, link.space);
    },
  });

  // Messages
  api.route({
    method: 'get', path: '/:id/messages', summary: 'Messages; `before` scrolls up, `after` catches up (oldest first)', params: byId, query: z.object({ before: z.coerce.number().int().positive().optional(), after: z.coerce.number().int().min(0).optional(), limit: z.coerce.number().int().min(1).max(100).default(40) }), response: z.object({ items: z.array(MessageDto), hasMore: z.boolean() }),
    handler: async ({ user, params, query }) => {
      // Messages are for members only: a guest sees the place and its door, never what is said inside.
      const { space, member } = await enter(user._id, params.id);
      const forward = query.after !== undefined;
      const rows = await Msg.find({ space: space._id, $and: [{}, ...since(member), ...await unseen(user._id)], ...(forward ? { seq: { $gt: query.after } } : query.before ? { seq: { $lt: query.before } } : {}) }).sort({ seq: forward ? 1 : -1 }).limit(query.limit + 1).lean();
      return { items: await toMessages(user._id, space, rows.slice(0, query.limit)), hasMore: rows.length > query.limit };
    },
  });
  const listMessages = async (user, { space, member }, filter, query) => {
    const rows = await Msg.find({ space: space._id, deletedAt: null, $and: [{}, ...since(member), ...await unseen(user._id)], ...filter, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean();
    const { items, nextCursor } = paginate(rows, query.limit, '_id');
    return { items: await toMessages(user._id, space, items), nextCursor };
  };
  api.route({ method: 'get', path: '/:id/search', summary: 'Search messages here', limit: [60, 60], params: byId, query: pageQuery(30).extend({ q: z.string().trim().min(2).max(80) }), response: page(MessageDto), handler: async ({ user, params, query }) => { const at = await enter(user._id, params.id); return listMessages(user, at, { searchKey: { $regex: escapeRegex(foldText(query.q)) } }, query); } });
  api.route({ method: 'get', path: '/:id/pinned', summary: 'Pinned messages', params: byId, query: pageQuery(), response: page(MessageDto), handler: async ({ user, params, query }) => { const at = await enter(user._id, params.id); return listMessages(user, at, { pinnedAt: { $type: 'date' } }, query); } });
  api.route({ method: 'get', path: '/:id/media', summary: 'Shared media and documents', params: byId, query: pageQuery().extend({ kind: z.enum(['visual', 'audio', 'document']).default('visual') }), response: page(MessageDto), handler: async ({ user, params, query }) => { const at = await enter(user._id, params.id); return listMessages(user, at, { type: { $in: { visual: ['image', 'video'], audio: ['voice', 'audio'], document: ['document'] }[query.kind] } }, query); } });
  api.route({ method: 'post', path: '/:id/messages', summary: 'Send a message', params: byId, body: SendInput, response: MessageDto, handler: async ({ user, params, body }) => { const { space, message } = await send(user, params.id, body); return (await toMessages(user._id, space, [message]))[0]; } });
  const findMessage = async (space, messageId) => { const m = await Msg.findOne({ _id: messageId, space: space._id, deletedAt: null }).lean(); if (!m) throw new AppError('NOT_FOUND'); return m; };
  api.route({
    method: 'patch', path: '/:id/messages/:messageId', summary: 'Edit my message', params: byMessage, body: z.object({ text: z.string().trim().min(1).max(20000) }), response: MessageDto,
    handler: async ({ user, params, body }) => {
      const { space, member } = await enter(user._id, params.id);
      const m = await findMessage(space, params.messageId);
      if (!sameId(m.sender, user._id) || m.type !== 'text') throw new AppError('FORBIDDEN');
      assertMayWrite(space, member, { type: 'text', text: body.text });
      const { messages } = await getSettings();
      if (body.text.length > messages.maxLength) throw new AppError('VALIDATION_ERROR');
      if (Date.now() - m.createdAt > messages.editWindowMinutes * 60_000) throw new AppError('EDIT_WINDOW_PASSED');
      const said = await judge(space, member, user, { text: body.text }, true);
      const after = await Msg.findByIdAndUpdate(m._id, { text: said, searchKey: foldText(said).slice(0, 2000), editedAt: new Date() }, { returnDocument: 'after' }).lean();
      await broadcast(space, 'message:update', after);
      return (await toMessages(user._id, space, [after]))[0];
    },
  });
  api.route({
    method: 'post', path: '/:id/messages/delete', summary: 'Delete my messages, or anyone below my rank as a moderator', params: byId, body: z.object({ messageIds: z.array(id).min(1).max(100) }), response: ok,
    handler: async ({ user, params, body }) => {
      const { space, member } = await enter(user._id, params.id);
      const rows = await Msg.find({ _id: { $in: body.messageIds }, space: space._id, deletedAt: null }).lean();
      const others = rows.filter((m) => !sameId(m.sender, user._id));
      if (others.length) {
        if (!can(space, member, 'deleteMessages')) throw new AppError('FORBIDDEN');
        const senders = await Member.find({ space: space._id, user: { $in: others.map((m) => m.sender) } }).lean();
        if (senders.some((s) => rank(s) >= rank(member))) throw new AppError('FORBIDDEN');
        for (const m of others) await log(space, user._id, 'deleteMessage', m.sender, { type: m.type, text: m.text.slice(0, 500) });
      }
      for (const m of rows) await eraseMessage(space, m);
      return OK;
    },
  });
  async function eraseMessage(space, m) {
    const before = await Msg.findOneAndUpdate({ _id: m._id, deletedAt: null }, { $set: { deletedAt: new Date(), text: '', searchKey: '', media: null, contact: null, sticker: null, poll: null, gift: null, pinnedAt: null, reactions: {} }, $unset: { location: 1, style: 1 } }).lean();
    if (!before) return;
    if (before.media) await releaseMedia([before.media]);
    await Reaction.deleteMany({ message: m._id });
    await broadcast(space, 'message:update', await Msg.findById(m._id).lean());
  }
  api.route({
    method: 'put', path: '/:id/messages/:messageId/reaction', summary: 'React, or remove my reaction with null', params: byMessage, body: z.object({ emoji: z.string().max(32).regex(/^\p{RGI_Emoji}$/v).nullable() }), response: MessageDto,
    handler: async ({ user, params, body }) => {
      const { space } = await enter(user._id, params.id);
      const m = await findMessage(space, params.messageId);
      if (body.emoji && !m.reactions?.[body.emoji] && Object.values(m.reactions ?? {}).filter((n) => n > 0).length >= 20) throw new AppError('LIMIT_REACHED');
      const run = () => inTransaction(async (session) => {
        const before = body.emoji ? await Reaction.findOneAndUpdate({ message: m._id, user: user._id }, { emoji: body.emoji }, { upsert: true, session }).lean() : await Reaction.findOneAndDelete({ message: m._id, user: user._id }, { session }).lean();
        if (before?.emoji === body.emoji) return;
        const inc = { ...(before && { [`reactions.${before.emoji}`]: -1 }), ...(body.emoji && { [`reactions.${body.emoji}`]: 1 }) };
        if (Object.keys(inc).length) await Msg.updateOne({ _id: m._id }, { $inc: inc }, { session });
      });
      await run().catch((err) => { if (isDuplicate(err)) return run(); throw err; });
      const after = await Msg.findById(m._id).lean();
      await broadcast(space, 'message:update', after);
      return (await toMessages(user._id, space, [after]))[0];
    },
  });
  api.route({
    method: 'put', path: '/:id/messages/:messageId/pin', summary: 'Pin or unpin', params: byMessage, body: z.object({ pinned: z.boolean() }), response: MessageDto,
    handler: async ({ user, params, body }) => {
      const { space } = await enter(user._id, params.id, { action: 'pin' });
      await findMessage(space, params.messageId);
      if (body.pinned && await Msg.countDocuments({ space: space._id, pinnedAt: { $type: 'date' } }) >= 50) throw new AppError('PIN_LIMIT');
      const after = await Msg.findByIdAndUpdate(params.messageId, { pinnedAt: body.pinned ? new Date() : null }, { returnDocument: 'after' }).lean();
      await log(space, user._id, body.pinned ? 'pin' : 'unpin', null, { message: params.messageId });
      await broadcast(space, 'message:update', after);
      return (await toMessages(user._id, space, [after]))[0];
    },
  });
  api.route({ method: 'post', path: '/:id/read', summary: 'Mark as read up to a number', params: byId, body: z.object({ seq: z.number().int().min(0) }), response: ok, handler: async ({ user, params, body }) => { const { space, member } = await enter(user._id, params.id); await Member.updateOne({ _id: member._id }, { $max: { readSeq: Math.min(body.seq, space.lastSeq) } }); return OK; } });

  const guarded = async (user, spaceId) => {
    const { space, member } = await enter(user._id, spaceId);
    if (rank(member) < cfg.guardRank) throw new AppError('FORBIDDEN');
    return space;
  };
  api.route({ method: 'get', path: '/:id/guard', summary: 'The automatic moderator (creator and owners only)', params: byId, response: Guard, handler: async ({ user, params }) => guardOf(await guarded(user, params.id)) });
  api.route({
    method: 'patch', path: '/:id/guard', summary: 'Set the automatic moderator: insults, flooding, repeating, and the penalty', params: byId, body: GuardInput, response: Guard,
    handler: async ({ user, params, body }) => {
      const space = await guarded(user, params.id);
      const set = Object.fromEntries(Object.entries(body).map(([k, v]) => [`guard.${k}`, k === 'words' ? [...new Set(v)] : v]));
      const after = Object.keys(set).length ? await Space.findByIdAndUpdate(space._id, { $set: set }, { returnDocument: 'after' }).lean() : space;
      const { words, ...shown } = body;
      await log(space, user._id, 'guard', null, { ...shown, ...(words && { words: words.length }) });
      if (body.enabled !== undefined && body.enabled !== guardOf(space).enabled) await announce(space, user._id, body.enabled ? 'guard_on' : 'guard_off');
      return guardOf(after);
    },
  });

  /** Erases messages older than a date, with their files and reactions. Works in small steps, so a big history never holds the server. */
  async function purgeBefore(date) {
    let n = 0;
    for (;;) {
      const rows = await Msg.find({ createdAt: { $lt: date } }).select('media poll space').limit(500).lean();
      if (!rows.length) return n;
      const ids = rows.map((m) => m._id);
      for (const m of rows) if (m.media) await releaseMedia([m.media]);
      await Promise.all([Reaction.deleteMany({ message: { $in: ids } }), mongoose.model('Poll').deleteMany({ _id: { $in: rows.map((m) => m.poll).filter(Boolean) } })]);
      n += (await Msg.deleteMany({ _id: { $in: ids } })).deletedCount;
      for (const spaceId of new Set(rows.map((m) => String(m.space)))) emitTo(channel(spaceId), `${kind}:purged`, { id: spaceId, before: date.toISOString() });
    }
  }

  cfg.routes?.after?.({ api, Space, Member, Msg, SpaceDto, toSpaces, enter, can, rank, log, getSpace, getMember, channel, systemMessage, persist, broadcast, one });

  pollPlaces[kind] = async (user, spaceId) => { await enter(user._id, spaceId); return (event, payload) => emitTo(channel(spaceId), event, payload); };

  return { kind, plural, Space, Member, Msg, Log, api, SpaceDto, SendInput, enter, send, can, rank, channel, getSpace, getMember, join, dropMember, remove, transfer, announce, exitAll, purgeBefore, eraseMessage, persist, broadcast, systemMessage, toMessages, toSpaces, log };
}

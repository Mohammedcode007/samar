import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, cursorFilter, id, OK, ok, page, pageQuery, paginate } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { isDuplicate, sameId } from '../../lib/infra.js';
import { containsWord } from '../../lib/names.js';
import { emitToUser } from '../../lib/bus.js';
import { getSettings } from '../settings/settings.js';
import { claimMedia, releaseMedia, Media } from '../media/media.service.js';
import { MediaDto, toMedia } from '../media/media.routes.js';
import { User } from '../users/user.model.js';
import { UserCard, cardMap } from '../users/users.dto.js';
import { Follow, allows, friendIds, relationsFor, relationTo } from '../social/relations.js';
import * as chat from '../chats/chat.service.js';
import { notify } from '../notifications/notifications.service.js';
import { track } from '../engagement/engagement.js';

const { Schema } = mongoose;
const oid = Schema.Types.ObjectId;
const schema = new Schema({
  user: { type: oid, required: true }, type: { type: String, enum: ['text', 'image', 'video'] }, text: { type: String, default: '' }, background: { type: Schema.Types.Mixed, default: null }, stickers: { type: [Schema.Types.Mixed], default: [] }, link: { type: String, default: null }, media: { type: oid, default: null },
  audience: { type: String, enum: ['default', 'close'], default: 'default' }, hiddenFrom: { type: [oid], default: [] }, // fifty at most
  views: { type: Number, default: 0 }, expiresAt: { type: Date, required: true }, archived: { type: Boolean, default: false }, highlight: { type: String, default: null }, removed: { type: Boolean, default: false },
}, { timestamps: true, collection: 'stories', minimize: false });
schema.index({ user: 1, expiresAt: -1 });
schema.index({ archived: 1, expiresAt: 1 });
export const Story = mongoose.model('Story', schema);
const viewSchema = new Schema({ story: oid, user: oid, reaction: { type: String, default: null } }, { timestamps: true, collection: 'story_views' });
viewSchema.index({ story: 1, user: 1 }, { unique: true });
export const StoryView = mongoose.model('StoryView', viewSchema);
const closeSchema = new Schema({ user: oid, friend: oid }, { collection: 'close_friends' });
closeSchema.index({ user: 1, friend: 1 }, { unique: true });
const Close = mongoose.model('CloseFriend', closeSchema);
const muteSchema = new Schema({ user: oid, muted: oid }, { collection: 'story_mutes' });
muteSchema.index({ user: 1, muted: 1 }, { unique: true });
const Mute = mongoose.model('StoryMute', muteSchema);

const current = () => ({ expiresAt: { $gt: new Date() }, removed: false });
/** May this viewer see the story? One rule for the feed, the viewer, reactions and replies. */
const mayView = (story, owner, rel, isClose) => rel.self || (allows(owner, 'stories', rel) && owner.status === 'active' && !story.hiddenFrom.some((h) => sameId(h, rel.viewer)) && (story.audience !== 'close' || isClose));

const StoryDto = z.object({ id: z.string(), userId: z.string(), type: z.string(), text: z.string(), background: z.any(), stickers: z.array(z.any()), link: z.string().nullable(), media: MediaDto.nullable(), audience: z.string(), highlight: z.string().nullable(), views: z.number().nullable(), seen: z.boolean(), myReaction: z.string().nullable(), createdAt: z.string(), expiresAt: z.string() });
async function toStories(viewer, rows) {
  const [media, views] = await Promise.all([Media.find({ _id: { $in: rows.map((s) => s.media).filter(Boolean) } }).lean(), StoryView.find({ user: viewer, story: { $in: rows.map((s) => s._id) } }).lean()]);
  const files = new Map(media.map((m) => [String(m._id), m]));
  const seen = new Map(views.map((v) => [String(v.story), v]));
  return rows.map((s) => { const f = files.get(String(s.media)); const v = seen.get(String(s._id)); const mine = sameId(s.user, viewer); return { id: s._id, userId: s.user, type: s.type, text: s.text, background: s.background, stickers: s.stickers, link: s.link, media: f ? toMedia(f) : null, audience: s.audience, highlight: s.highlight, views: mine ? s.views : null, seen: mine || Boolean(v), myReaction: v?.reaction ?? null, createdAt: s.createdAt, expiresAt: s.expiresAt }; });
}

const api = createApi('Stories', '/api/v1/stories');
export default api;
const byId = z.object({ id });

api.route({
  method: 'get', path: '/feed', summary: 'Stories of me, my friends and people I follow', response: z.array(z.object({ user: UserCard, muted: z.boolean(), allSeen: z.boolean(), stories: z.array(StoryDto) })),
  handler: async ({ user }) => {
    const ids = [user._id, ...await friendIds(user._id), ...await Follow.find({ follower: user._id }).sort({ _id: -1 }).limit(1000).distinct('followee')];
    const rows = await Story.find({ user: { $in: ids }, ...current() }).sort({ createdAt: 1 }).limit(1000).lean();
    const owners = [...new Set(rows.map((s) => String(s.user)))];
    const [users, rels, close, mutes, cards] = await Promise.all([User.find({ _id: { $in: owners } }).lean(), relationsFor(user._id, owners), Close.find({ friend: user._id, user: { $in: owners } }).distinct('user'), Mute.find({ user: user._id }).distinct('muted'), cardMap(user._id, owners)]);
    const byUser = new Map(users.map((u) => [String(u._id), u]));
    const [closeTo, muted] = [new Set(close.map(String)), new Set(mutes.map(String))];
    const open = rows.filter((s) => mayView(s, byUser.get(String(s.user)), { ...rels.get(String(s.user)), viewer: user._id }, closeTo.has(String(s.user))));
    const dtos = await toStories(user._id, open);
    const list = owners.map((o) => ({ user: cards.get(o), muted: muted.has(o), stories: dtos.filter((s) => sameId(s.userId, o)) })).filter((g) => g.user && g.stories.length).map((g) => ({ ...g, allSeen: g.stories.every((s) => s.seen) }));
    const order = (g) => (sameId(g.user.id, user._id) ? 0 : g.muted ? 3 : g.allSeen ? 2 : 1);
    return list.sort((a, b) => order(a) - order(b) || new Date(b.stories.at(-1).createdAt) - new Date(a.stories.at(-1).createdAt));
  },
});
api.route({
  method: 'post', path: '/', summary: 'Publish a story for 24 hours', status: 201, limit: [60, 3600],
  body: z.object({ type: z.enum(['text', 'image', 'video']), text: z.string().trim().max(500).default(''), background: z.object({ colors: z.array(z.string().regex(/^#[0-9a-fA-F]{6}$/)).min(1).max(4), animated: z.boolean().default(false) }).nullable().default(null), stickers: z.array(z.object({ value: z.string().max(500), x: z.number().min(0).max(1), y: z.number().min(0).max(1), scale: z.number().min(0.3).max(4).default(1) })).max(10).default([]), link: z.url({ protocol: /^https$/ }).max(500).nullable().default(null), mediaId: id.optional(), audience: z.enum(['default', 'close']).default('default'), hiddenFrom: z.array(id).max(50).default([]) }).refine((s) => (s.type === 'text' ? s.text : s.mediaId), 'text or mediaId is required'),
  response: StoryDto,
  handler: async ({ user, body }) => {
    const { stories, registration, moderation } = await getSettings();
    if (!stories.enabled) throw new AppError('NOT_AVAILABLE');
    if (await Story.countDocuments({ user: user._id, createdAt: { $gt: new Date(Date.now() - 864e5) } }) >= stories.perDay) throw new AppError('LIMIT_REACHED');
    if (containsWord(body.text, registration.bannedWords) || moderation.blockedDomains.some((d) => body.link?.includes(d))) throw new AppError('CONTENT_RESTRICTED');
    const media = body.mediaId ? await claimMedia(user._id, body.mediaId, 'story') : null;
    if (media && media.kind !== body.type) throw new AppError('MEDIA_INVALID');
    const { mediaId, ...fields } = body;
    const story = (await Story.create({ ...fields, user: user._id, media: media?._id ?? null, expiresAt: new Date(Date.now() + 864e5) })).toObject();
    await track(user._id, 'stories');
    for (const f of await friendIds(user._id)) emitToUser(f, 'story:new', { userId: String(user._id) });
    return (await toStories(user._id, [story]))[0];
  },
});
async function visibleStory(user, storyId) {
  const story = await Story.findOne({ _id: storyId, removed: false, $or: [{ expiresAt: { $gt: new Date() } }, { highlight: { $ne: null } }] }).lean();
  const owner = story && await User.findById(story.user).lean();
  if (!owner || !mayView(story, owner, { ...await relationTo(user._id, story.user), viewer: user._id }, await Close.exists({ user: story.user, friend: user._id }))) throw new AppError('NOT_FOUND');
  return { story, owner };
}
api.route({
  method: 'post', path: '/:id/view', summary: 'I opened this story', params: byId, response: ok,
  handler: async ({ user, params }) => {
    const { story } = await visibleStory(user, params.id);
    if (sameId(story.user, user._id)) return OK;
    const { upsertedCount } = await StoryView.updateOne({ story: story._id, user: user._id }, {}, { upsert: true }).catch((err) => { if (isDuplicate(err)) return { upsertedCount: 0 }; throw err; });
    if (upsertedCount) await Story.updateOne({ _id: story._id }, { $inc: { views: 1 } });
    return OK;
  },
});
api.route({
  method: 'put', path: '/:id/reaction', summary: 'React to a story (null removes it)', params: byId, body: z.object({ emoji: z.string().max(32).regex(/^\p{RGI_Emoji}$/v).nullable() }), response: ok,
  handler: async ({ user, params, body }) => {
    const { story } = await visibleStory(user, params.id);
    if (sameId(story.user, user._id)) throw new AppError('CANNOT_TARGET_SELF');
    const before = await StoryView.findOneAndUpdate({ story: story._id, user: user._id }, { reaction: body.emoji }, { upsert: true }).lean();
    if (!before) await Story.updateOne({ _id: story._id }, { $inc: { views: 1 } });
    if (body.emoji && !before?.reaction) await notify({ user: story.user, kind: 'story', actor: user._id, data: { event: 'story_reaction', icon: body.emoji } });
    return OK;
  },
});
api.route({
  method: 'post', path: '/:id/reply', summary: 'Reply to a story in the private chat', params: byId, body: z.object({ text: z.string().trim().min(1).max(1000), clientId: z.string().regex(/^[A-Za-z0-9_-]{8,64}$/) }), response: z.object({ conversationId: z.string() }),
  handler: async ({ user, params, body }) => {
    const { story } = await visibleStory(user, params.id);
    const conv = await chat.openConversation(user, story.user);
    await chat.sendMessage(user, conv._id, { type: 'text', clientId: body.clientId, text: `${story.text ? `«${story.text.slice(0, 80)}»` : '📷'}\n${body.text}`, viewOnce: false });
    return { conversationId: conv._id };
  },
});
const own = async (user, storyId) => { const s = await Story.findOne({ _id: storyId, user: user._id, removed: false }).lean(); if (!s) throw new AppError('NOT_FOUND'); return s; };
api.route({
  method: 'get', path: '/:id/viewers', summary: 'Who saw my story', params: byId, query: pageQuery(), response: page(z.object({ user: UserCard, reaction: z.string().nullable(), at: z.string() })),
  handler: async ({ user, params, query }) => {
    await own(user, params.id);
    const p = paginate(await StoryView.find({ story: params.id, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean(), query.limit, '_id');
    const cards = await cardMap(user._id, p.items.map((v) => v.user));
    return { nextCursor: p.nextCursor, items: p.items.filter((v) => cards.has(String(v.user))).map((v) => ({ user: cards.get(String(v.user)), reaction: v.reaction, at: v.createdAt })) };
  },
});
api.route({
  method: 'patch', path: '/:id', summary: 'Change the caption, audience, hidden people or highlight', params: byId, body: z.strictObject({ text: z.string().trim().max(500), audience: z.enum(['default', 'close']), hiddenFrom: z.array(id).max(50), highlight: z.string().trim().min(1).max(40).nullable() }).partial(), response: StoryDto,
  handler: async ({ user, params, body }) => {
    const s = await own(user, params.id);
    const { stories, registration } = await getSettings();
    if (body.highlight && !stories.highlights) throw new AppError('NOT_AVAILABLE');
    if (containsWord(`${body.text ?? ''} ${body.highlight ?? ''}`, registration.bannedWords)) throw new AppError('CONTENT_RESTRICTED');
    return (await toStories(user._id, [await Story.findByIdAndUpdate(s._id, { $set: body }, { returnDocument: 'after' }).lean()]))[0];
  },
});
export async function removeStory(story) {
  await Story.updateOne({ _id: story._id }, { removed: true, highlight: null });
  if (story.media) await releaseMedia([story.media]);
  await StoryView.deleteMany({ story: story._id });
}
api.route({ method: 'delete', path: '/:id', summary: 'Delete my story', params: byId, response: ok, handler: async ({ user, params }) => { await removeStory(await own(user, params.id)); return OK; } });
api.route({ method: 'get', path: '/archive', summary: 'My ended stories', query: pageQuery(), response: page(StoryDto), handler: async ({ user, query }) => { const p = paginate(await Story.find({ user: user._id, removed: false, expiresAt: { $lte: new Date() }, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean(), query.limit, '_id'); return { nextCursor: p.nextCursor, items: await toStories(user._id, p.items) }; } });
api.route({
  method: 'get', path: '/highlights/:id', summary: 'Highlights on a profile', params: byId, response: z.array(StoryDto),
  handler: async ({ user, params }) => {
    const owner = await User.findById(params.id).lean();
    if (!owner) throw new AppError('USER_NOT_FOUND');
    const rel = { ...await relationTo(user._id, params.id), viewer: user._id };
    const isClose = await Close.exists({ user: params.id, friend: user._id });
    const rows = await Story.find({ user: params.id, removed: false, highlight: { $ne: null } }).sort({ _id: -1 }).limit(100).lean();
    return toStories(user._id, rows.filter((s) => mayView(s, owner, rel, isClose)));
  },
});
api.route({ method: 'get', path: '/close-friends', summary: 'My close friends', response: z.array(UserCard), handler: async ({ user }) => [...(await cardMap(user._id, await Close.find({ user: user._id }).limit(500).distinct('friend'))).values()] });
for (const [path, Model, field, label] of [['close-friends', Close, 'friend', 'close friend'], ['mutes', Mute, 'muted', 'story mute']]) {
  api.route({ method: 'put', path: `/${path}/:id`, summary: `Add a ${label}`, params: byId, response: ok, handler: async ({ user, params }) => { if (field === 'friend' && !(await relationTo(user._id, params.id)).friend) throw new AppError('PRIVACY_RESTRICTED'); await Model.updateOne({ user: user._id, [field]: params.id }, {}, { upsert: true }); return OK; } });
  api.route({ method: 'delete', path: `/${path}/:id`, summary: `Remove a ${label}`, params: byId, response: ok, handler: async ({ user, params }) => { await Model.deleteOne({ user: user._id, [field]: params.id }); return OK; } });
}

/** After 24 hours: keep in the private archive, or delete with the file, as the settings say. */
export async function expireStories(now = new Date()) {
  const { archive } = (await getSettings()).stories;
  const rows = await Story.find({ archived: false, removed: false, expiresAt: { $lte: now } }).limit(500).lean();
  for (const s of rows) if (archive || s.highlight) await Story.updateOne({ _id: s._id }, { archived: true }); else await removeStory(s);
  return rows.length;
}

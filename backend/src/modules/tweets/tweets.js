import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, cursorFilter, id, OK, ok, page, pageQuery, paginate } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { inTransaction, isDuplicate, sameId } from '../../lib/infra.js';
import { containsWord, escapeRegex, foldText } from '../../lib/names.js';
import { getSettings } from '../settings/settings.js';
import { claimMedia, releaseMedia, Media } from '../media/media.service.js';
import { MediaDto, toMedia } from '../media/media.routes.js';
import { PollDto, PollInput, createPoll, pollMap, pollPlaces } from '../polls/polls.js';
import { User } from '../users/user.model.js';
import { UserCard, cardMap } from '../users/users.dto.js';
import { Follow, allows, blockedIds, friendIds, relationTo, relationsFor } from '../social/relations.js';
import { notify } from '../notifications/notifications.service.js';
import { track } from '../engagement/engagement.js';
import { publisherTier } from '../economy/subscriptions.js';

const { Schema } = mongoose;
const oid = Schema.Types.ObjectId;
const schema = new Schema({
  user: { type: oid, required: true }, text: { type: String, default: '' }, searchKey: String, media: { type: [oid], default: [] }, // four at most
  link: { type: String, default: null }, location: { type: String, default: null }, hashtags: { type: [String], default: [] }, mentions: { type: [oid], default: [] }, poll: { type: oid, default: null },
  quote: { type: oid, default: null }, repostOf: { type: oid, default: null }, audience: { type: String, enum: ['public', 'followers', 'friends', 'private'], default: 'public' },
  likes: { type: Number, default: 0 }, comments: { type: Number, default: 0 }, reposts: { type: Number, default: 0 }, score: { type: Number, default: 0 }, featured: { type: Boolean, default: false }, editedAt: { type: Date, default: null }, removed: { type: Boolean, default: false },
}, { timestamps: true, collection: 'tweets' });
schema.index({ user: 1, _id: -1 }); schema.index({ audience: 1, removed: 1, _id: -1 }); schema.index({ audience: 1, removed: 1, createdAt: -1, score: -1 }); schema.index({ hashtags: 1, _id: -1 });
schema.index({ user: 1, repostOf: 1 }, { unique: true, partialFilterExpression: { repostOf: { $type: 'objectId' }, removed: false } });
export const Tweet = mongoose.model('Tweet', schema);
const pair = (name, collection) => { const s = new Schema({ tweet: oid, user: oid }, { timestamps: true, collection }); s.index({ tweet: 1, user: 1 }, { unique: true }); s.index({ user: 1, _id: -1 }); return mongoose.model(name, s); };
const Like = pair('TweetLike', 'tweet_likes');
const Bookmark = pair('TweetBookmark', 'tweet_bookmarks');
const commentSchema = new Schema({ tweet: oid, user: oid, text: String, replyTo: { type: oid, default: null }, removed: { type: Boolean, default: false } }, { timestamps: true, collection: 'tweet_comments' });
commentSchema.index({ tweet: 1, _id: -1 });
export const TweetComment = mongoose.model('TweetComment', commentSchema);

const hidden = (extra) => ({ removed: false, ...extra });
/** audience + relation → may see. One rule for feeds, single posts, quotes, comments and search. */
const sees = (t, author, rel) => rel.self || (!rel.blockedByMe && !rel.blockedMe && author?.status === 'active' && (t.audience === 'public' || (t.audience === 'followers' && (rel.following || rel.friend)) || (t.audience === 'friends' && rel.friend)));
export async function load(user, tweetId) {
  const t = await Tweet.findOne(hidden({ _id: tweetId })).lean();
  const author = t && await User.findById(t.user).lean();
  const rel = t && await relationTo(user._id, t.user);
  if (!t || !sees(t, author, rel)) throw new AppError('NOT_FOUND');
  return { t, author, rel };
}

const Base = z.object({ id: z.string(), author: UserCard.nullable(), text: z.string(), media: z.array(MediaDto), link: z.string().nullable(), location: z.string().nullable(), hashtags: z.array(z.string()), poll: PollDto.nullable(), audience: z.string(), likes: z.number(), comments: z.number(), reposts: z.number(), liked: z.boolean(), bookmarked: z.boolean(), reposted: z.boolean(), edited: z.boolean(), featured: z.boolean(), createdAt: z.string() });
export const TweetDto = Base.extend({ quote: Base.nullable(), repostOf: Base.nullable(), unavailable: z.boolean().describe('the quoted or reposted post cannot be shown') });
export async function toTweets(viewer, rows) {
  const nestedIds = rows.flatMap((t) => [t.quote, t.repostOf]).filter(Boolean);
  const nested = await Tweet.find(hidden({ _id: { $in: nestedIds } })).lean();
  const owners = [...new Set(nested.map((t) => String(t.user)))];
  const [authors, rels] = await Promise.all([User.find({ _id: { $in: owners } }).select('status').lean(), relationsFor(viewer, owners)]);
  const status = new Map(authors.map((a) => [String(a._id), a]));
  const shown = nested.filter((t) => sees(t, status.get(String(t.user)), rels.get(String(t.user))));
  const all = [...rows, ...shown];
  const ids = all.map((t) => t._id);
  const [cards, media, likes, marks, reposts, polls] = await Promise.all([cardMap(viewer, all.map((t) => t.user)), Media.find({ _id: { $in: all.flatMap((t) => t.media) } }).lean(), Like.find({ user: viewer, tweet: { $in: ids } }).distinct('tweet'), Bookmark.find({ user: viewer, tweet: { $in: ids } }).distinct('tweet'), Tweet.find(hidden({ user: viewer, repostOf: { $in: ids } })).distinct('repostOf'), pollMap(viewer, all.map((t) => t.poll))]);
  const files = new Map(media.map((m) => [String(m._id), m]));
  const [l, b, r] = [likes, marks, reposts].map((x) => new Set(x.map(String)));
  const base = (t) => ({ id: t._id, author: cards.get(String(t.user)) ?? null, text: t.text, media: t.media.map((m) => files.get(String(m))).filter(Boolean).map(toMedia), link: t.link, location: t.location, hashtags: t.hashtags, poll: polls.get(String(t.poll)) ?? null, audience: t.audience, likes: t.likes, comments: t.comments, reposts: t.reposts, liked: l.has(String(t._id)), bookmarked: b.has(String(t._id)), reposted: r.has(String(t._id)), edited: Boolean(t.editedAt), featured: t.featured, createdAt: t.createdAt });
  const inner = new Map(shown.map((t) => [String(t._id), base(t)]));
  return rows.map((t) => { const q = inner.get(String(t.quote)) ?? null; const o = inner.get(String(t.repostOf)) ?? null; return { ...base(t), quote: q, repostOf: o, unavailable: Boolean((t.quote && !q) || (t.repostOf && !o)) }; });
}
/** A Mongo filter for posts this viewer may see, used by every list. */
async function scope(user) {
  const [friends, following, blocked] = await Promise.all([friendIds(user._id), Follow.find({ follower: user._id }).distinct('followee'), blockedIds(user._id)]);
  return { friends, following, filter: hidden({ user: { $nin: blocked }, $or: [{ audience: 'public' }, { user: user._id }, { audience: 'followers', user: { $in: [...following, ...friends] } }, { audience: 'friends', user: { $in: friends } }] }) };
}
const listing = async (user, filter, query) => { const p = paginate(await Tweet.find({ $and: [filter, cursorFilter(query.cursor, '_id')] }).sort({ _id: -1 }).limit(query.limit + 1).lean(), query.limit, '_id'); return { items: await toTweets(user._id, p.items), nextCursor: p.nextCursor }; };

const api = createApi('Tweets', '/api/v1/tweets');
export default api;
const byId = z.object({ id });
/** @username in a post or a comment: the people it names, at most 20. */
const handles = (text) => [...new Set([...text.matchAll(/(?:^|[^\p{L}\p{N}_@])@([A-Za-z0-9_.]{3,30})/gu)].map((m) => foldText(m[1])))].slice(0, 20);
async function named(user, text) {
  const list = handles(text);
  if (!list.length) return [];
  return User.find({ username: { $in: list }, _id: { $nin: [user._id, ...await blockedIds(user._id)] }, status: 'active' }).distinct('_id');
}
const tags = (text) => [...new Set([...text.matchAll(/#([\p{L}\p{N}_]{2,50})/gu)].map((m) => foldText(m[1])))].slice(0, 15);

api.route({
  method: 'get', path: '/feed', summary: 'Feeds', query: pageQuery(30).extend({ kind: z.enum(['new', 'following', 'friends', 'popular', 'recommended', 'bookmarks', 'featured']).default('new'), userId: id.optional(), hashtag: z.string().max(50).optional() }), response: page(TweetDto),
  handler: async ({ user, query }) => {
    const { friends, following, filter } = await scope(user);
    const and = [filter];
    if (query.userId) and.push({ user: query.userId });
    if (query.hashtag) and.push({ hashtags: foldText(query.hashtag) });
    if (query.kind === 'following') and.push({ user: { $in: [...following, user._id] } });
    if (query.kind === 'friends') and.push({ user: { $in: friends } });
    if (query.kind === 'featured') and.push({ featured: true });
    if (query.kind === 'bookmarks') and.push({ _id: { $in: await Bookmark.find({ user: user._id }).sort({ _id: -1 }).limit(2000).distinct('tweet') } });
    if (!['popular', 'recommended'].includes(query.kind)) return listing(user, { $and: and }, query);
    // Ranked lists cover recent posts and page by position.
    and.push({ repostOf: null, createdAt: { $gt: new Date(Date.now() - 14 * 864e5) } });
    if (query.kind === 'recommended') and.push({ user: { $nin: [...following, ...friends, user._id] } });
    const skip = /^\d{1,4}$/.test(query.cursor ?? '') ? Number(query.cursor) : 0;
    const rows = await Tweet.find({ $and: and }).sort({ score: -1, _id: -1 }).skip(skip).limit(query.limit + 1).lean();
    return { items: await toTweets(user._id, rows.slice(0, query.limit)), nextCursor: rows.length > query.limit && skip < 1000 ? String(skip + query.limit) : null };
  },
});
api.route({ method: 'get', path: '/privilege', summary: 'May I publish, and with which tier', response: z.object({ tier: z.string().nullable() }), handler: async ({ user }) => ({ tier: await publisherTier(user._id) }) });
const audience = z.enum(['public', 'followers', 'friends', 'private']);
async function checkText(text, link) {
  const { registration, moderation, tweets } = await getSettings();
  if (text.length > tweets.maxLength) throw new AppError('VALIDATION_ERROR', { issues: [{ path: 'text', message: `max ${tweets.maxLength}` }] });
  if (containsWord(text, registration.bannedWords) || moderation.blockedDomains.some((d) => `${text} ${link ?? ''}`.toLowerCase().includes(d.toLowerCase()))) throw new AppError('CONTENT_RESTRICTED');
}
api.route({
  method: 'post', path: '/', summary: 'Publish a post; needs an active publishing right', status: 201, limit: [20, 600],
  body: z.object({ text: z.string().trim().max(5000).default(''), mediaIds: z.array(id).max(4).default([]), link: z.url({ protocol: /^https$/ }).max(1000).nullable().default(null), location: z.string().trim().max(100).nullable().default(null), mentions: z.array(id).max(20).default([]), poll: PollInput.nullable().default(null), quote: id.nullable().default(null), audience: audience.default('public') }).refine((t) => t.text || t.mediaIds.length || t.poll || t.link, 'the post is empty'),
  response: TweetDto,
  handler: async ({ user, body }) => {
    if (user.messagingRestrictedUntil > new Date()) throw new AppError('MESSAGING_RESTRICTED');
    if (!await publisherTier(user._id)) throw new AppError('PUBLISHING_REQUIRED');
    const { tweets } = await getSettings();
    if (!tweets.enabled) throw new AppError('TWEETS_OFF');
    if (tweets.cooldownMinutes) {
      // One post, then a wait the team chose. Reposts do not count.
      const last = await Tweet.findOne({ user: user._id, repostOf: null }).sort({ createdAt: -1 }).select('createdAt').lean();
      const ready = last && +last.createdAt + tweets.cooldownMinutes * 60_000;
      if (ready > Date.now()) throw new AppError('TWEET_WAIT', { retryAfter: Math.ceil((ready - Date.now()) / 1000), minutes: tweets.cooldownMinutes });
    }
    if (await Tweet.countDocuments({ user: user._id, repostOf: null, createdAt: { $gt: new Date(Date.now() - 864e5) } }) >= tweets.perDay) throw new AppError('LIMIT_REACHED');
    await checkText(body.text, body.link);
    if (body.quote) { const { t } = await load(user, body.quote); if (t.audience !== 'public' && !sameId(t.user, user._id)) throw new AppError('PRIVACY_RESTRICTED'); }
    const picked = body.mentions.length ? await User.find({ _id: { $in: body.mentions, $nin: [user._id, ...await blockedIds(user._id)] }, status: 'active' }).distinct('_id') : [];
    const people = [...new Map([...picked, ...await named(user, body.text)].map((p) => [String(p), p])).values()].slice(0, 20);
    const tweet = await inTransaction(async (session) => {
      const media = [];
      for (const m of body.mediaIds) media.push(await claimMedia(user._id, m, 'tweet', session));
      if (!tweets.videoUploads && media.some((m) => m.kind === 'video')) throw new AppError('CONTENT_RESTRICTED');
      if (media.some((m) => m.kind === 'video' && m.duration > tweets.videoSeconds + 1)) throw new AppError('VIDEO_TOO_LONG', { maxSeconds: tweets.videoSeconds });
      const _id = new mongoose.Types.ObjectId();
      const poll = body.poll ? (await createPoll(user._id, body.poll, { kind: 'tweet', id: _id }, session))._id : null;
      const [doc] = await Tweet.create([{ _id, user: user._id, text: body.text, searchKey: foldText(body.text).slice(0, 2000), media: media.map((m) => m._id), link: body.link, location: body.location, hashtags: tags(body.text), mentions: people, poll, quote: body.quote, audience: body.audience }], { session });
      return doc.toObject();
    });
    await track(user._id, 'tweets');
    if (body.audience === 'public') for (const p of people) await notify({ user: p, kind: 'mention', actor: user._id, data: { event: 'mention', route: `/tweets/${tweet._id}` } });
    return (await toTweets(user._id, [tweet]))[0];
  },
});
api.route({ method: 'get', path: '/:id', summary: 'One post', params: byId, response: TweetDto, handler: async ({ user, params }) => (await toTweets(user._id, [(await load(user, params.id)).t]))[0] });
api.route({
  method: 'patch', path: '/:id', summary: 'Edit my post', params: byId, body: z.strictObject({ text: z.string().trim().max(5000), audience }).partial(), response: TweetDto,
  handler: async ({ user, params, body }) => {
    const { t } = await load(user, params.id);
    if (!sameId(t.user, user._id) || t.repostOf) throw new AppError('FORBIDDEN');
    const set = { ...(body.audience && { audience: body.audience }) };
    if (body.text !== undefined && body.text !== t.text) {
      const { editWindowMinutes } = (await getSettings()).tweets;
      if (Date.now() - t.createdAt > editWindowMinutes * 60_000) throw new AppError('EDIT_WINDOW_PASSED');
      if (!body.text && !t.media.length && !t.poll && !t.link) throw new AppError('VALIDATION_ERROR');
      await checkText(body.text);
      Object.assign(set, { text: body.text, searchKey: foldText(body.text).slice(0, 2000), hashtags: tags(body.text), editedAt: new Date() });
    }
    return (await toTweets(user._id, [await Tweet.findByIdAndUpdate(t._id, { $set: set }, { returnDocument: 'after' }).lean()]))[0];
  },
});
export async function removeTweet(t) {
  if (!(await Tweet.updateOne({ _id: t._id, removed: false }, { removed: true })).modifiedCount) return;
  if (t.media.length) await releaseMedia(t.media);
  if (t.repostOf) await Tweet.updateOne({ _id: t.repostOf }, { $inc: { reposts: -1, score: -3 } });
  else await Tweet.updateMany({ repostOf: t._id }, { removed: true });
  await User.updateOne({ _id: t.user, pinnedTweet: t._id }, { pinnedTweet: null });
}
api.route({ method: 'delete', path: '/:id', summary: 'Delete my post', params: byId, response: ok, handler: async ({ user, params }) => { const t = await Tweet.findOne(hidden({ _id: params.id, user: user._id })).lean(); if (!t) throw new AppError('NOT_FOUND'); await removeTweet(t); return OK; } });

async function toggle(Model, tweetId, userId, on) {
  try { return on ? (await Model.updateOne({ tweet: tweetId, user: userId }, {}, { upsert: true })).upsertedCount : -(await Model.deleteOne({ tweet: tweetId, user: userId })).deletedCount; } catch (err) { if (isDuplicate(err)) return 0; throw err; }
}
for (const [method, on] of [['put', true], ['delete', false]]) {
  api.route({
    method, path: '/:id/like', summary: on ? 'Like' : 'Unlike', limit: [120, 60], params: byId, response: ok,
    handler: async ({ user, params }) => {
      const { t } = await load(user, params.id);
      const change = await toggle(Like, t._id, user._id, on);
      if (change) await Tweet.updateOne({ _id: t._id }, { $inc: { likes: change, score: change } });
      if (change > 0 && !sameId(t.user, user._id)) await notify({ user: t.user, kind: 'tweet', actor: user._id, data: { event: 'tweet_like', route: `/tweets/${t._id}` } });
      return OK;
    },
  });
  api.route({ method, path: '/:id/bookmark', summary: on ? 'Bookmark' : 'Remove bookmark', params: byId, response: ok, handler: async ({ user, params }) => { if (on) await load(user, params.id); await toggle(Bookmark, params.id, user._id, on); return OK; } });
  api.route({
    method, path: '/:id/pin', summary: on ? 'Pin to my profile' : 'Unpin', params: byId, response: ok,
    handler: async ({ user, params }) => { if (on && !await Tweet.exists(hidden({ _id: params.id, user: user._id }))) throw new AppError('NOT_FOUND'); await User.updateOne({ _id: user._id, ...(!on && { pinnedTweet: params.id }) }, { pinnedTweet: on ? params.id : null }); return OK; },
  });
  api.route({
    method, path: '/:id/repost', summary: on ? 'Repost a public post' : 'Undo a repost', params: byId, limit: [60, 600], response: ok,
    handler: async ({ user, params }) => {
      if (!on) { const r = await Tweet.findOne(hidden({ user: user._id, repostOf: params.id })).lean(); if (!r) throw new AppError('NOT_FOUND'); await removeTweet(r); return OK; }
      const { t } = await load(user, params.id);
      if (t.repostOf) throw new AppError('VALIDATION_ERROR');
      if (t.audience !== 'public') throw new AppError('PRIVACY_RESTRICTED');
      if (!await publisherTier(user._id)) throw new AppError('PUBLISHING_REQUIRED');
      try { await Tweet.create({ user: user._id, repostOf: t._id }); } catch (err) { if (isDuplicate(err)) return OK; throw err; }
      await Tweet.updateOne({ _id: t._id }, { $inc: { reposts: 1, score: 3 } });
      if (!sameId(t.user, user._id)) await notify({ user: t.user, kind: 'tweet', actor: user._id, data: { event: 'tweet_repost', route: `/tweets/${t._id}` } });
      return OK;
    },
  });
}
const CommentDto = z.object({ id: z.string(), author: UserCard.nullable(), text: z.string(), replyTo: z.string().nullable(), createdAt: z.string() });
api.route({
  method: 'get', path: '/:id/comments', summary: 'Comments', params: byId, query: pageQuery(), response: page(CommentDto),
  handler: async ({ user, params, query }) => {
    const { t } = await load(user, params.id);
    const p = paginate(await TweetComment.find({ tweet: t._id, removed: false, user: { $nin: await blockedIds(user._id) }, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean(), query.limit, '_id');
    const cards = await cardMap(user._id, p.items.map((c) => c.user));
    return { nextCursor: p.nextCursor, items: p.items.map((c) => ({ id: c._id, author: cards.get(String(c.user)) ?? null, text: c.text, replyTo: c.replyTo, createdAt: c.createdAt })) };
  },
});
api.route({
  method: 'post', path: '/:id/comments', summary: 'Comment, or reply to a comment', status: 201, limit: [20, 60], params: byId, body: z.object({ text: z.string().trim().min(1).max(1000), replyTo: id.nullable().default(null) }), response: CommentDto,
  handler: async ({ user, params, body }) => {
    const { t, author, rel } = await load(user, params.id);
    if (t.repostOf) throw new AppError('VALIDATION_ERROR');
    if (user.messagingRestrictedUntil > new Date()) throw new AppError('MESSAGING_RESTRICTED');
    if (!allows(author, 'tweetComments', rel)) throw new AppError('PRIVACY_RESTRICTED');
    await checkText(body.text);
    if (body.replyTo && !await TweetComment.exists({ _id: body.replyTo, tweet: t._id, removed: false })) throw new AppError('NOT_FOUND');
    const c = await TweetComment.create({ tweet: t._id, user: user._id, ...body });
    await Tweet.updateOne({ _id: t._id }, { $inc: { comments: 1, score: 2 } });
    if (!sameId(t.user, user._id)) await notify({ user: t.user, kind: 'tweet', actor: user._id, data: { event: 'tweet_comment', route: `/tweets/${t._id}` } });
    if (t.audience === 'public') for (const p of await named(user, body.text)) if (!sameId(p, t.user)) await notify({ user: p, kind: 'mention', actor: user._id, data: { event: 'mention', route: `/tweets/${t._id}` } });
    return { id: c._id, author: (await cardMap(user._id, [user._id])).get(String(user._id)), text: c.text, replyTo: c.replyTo, createdAt: c.createdAt };
  },
});
export async function removeComment(c) { if ((await TweetComment.updateOne({ _id: c._id, removed: false }, { removed: true })).modifiedCount) await Tweet.updateOne({ _id: c.tweet }, { $inc: { comments: -1, score: -2 } }); }
api.route({ method: 'delete', path: '/:id/comments/:commentId', summary: 'Delete my comment, or any comment on my post', params: z.object({ id, commentId: id }), response: ok, handler: async ({ user, params }) => { const { t } = await load(user, params.id); const c = await TweetComment.findOne({ _id: params.commentId, tweet: t._id, removed: false }).lean(); if (!c) throw new AppError('NOT_FOUND'); if (!sameId(c.user, user._id) && !sameId(t.user, user._id)) throw new AppError('FORBIDDEN'); await removeComment(c); return OK; } });
pollPlaces.tweet = async (user, tweetId) => { await load(user, tweetId); return null; };
export const searchTweets = async (user, q, query) => { const { filter } = await scope(user); return listing(user, { $and: [filter, { repostOf: null }, { searchKey: { $regex: escapeRegex(foldText(q)) } }] }, query); };

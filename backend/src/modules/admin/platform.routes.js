import { z } from 'zod';
import { createApi, cursorFilter, id, OK, ok, page, pageQuery, paginate } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { escapeRegex, nameKey } from '../../lib/names.js';
import { signUpload, confirmUpload } from '../media/media.service.js';
import { MediaDto, toMedia } from '../media/media.routes.js';
import { User } from '../users/user.model.js';
import { rooms, RoomBoost } from '../spaces/rooms.js';
import { groups } from '../spaces/groups.js';
import { AudioSession, endSession } from '../spaces/audio.js';
import { Story, removeStory } from '../stories/stories.js';
import { Tweet, TweetComment, removeComment, removeTweet } from '../tweets/tweets.js';
import { Report } from '../reports/reports.js';
import { Ledger, Wallet } from '../economy/wallet.js';
import { GiftTransaction } from '../economy/gifts.js';
import { Payment } from '../economy/payments.js';
import { Inventory, Purchase, deliver, takeItem } from '../economy/store.js';
import { publisherTier } from '../economy/subscriptions.js';
import { Catalog } from '../catalog/catalog.js';
import { Block } from '../social/relations.js';
import { Admin, can } from '../auth/auth.models.js';
import { NetworkBan } from '../auth/bans.js';
import { inTransaction } from '../../lib/infra.js';
import { Subscription, UserBadge, live } from '../engagement/appearance.js';
import { Ticket } from '../support/support.js';
import { audit } from './admin.service.js';

const api = createApi('Admin platform', '/api/v1/admin/platform');
export default api;
const reason = z.string().trim().min(3).max(300);
const spaces = { rooms, groups };
const Space = z.looseObject({ id: z.string(), name: z.string(), memberCount: z.number(), owner: z.object({ id: z.string(), displayName: z.string(), publicId: z.string() }).nullable(), createdAt: z.string() });

for (const [plural, s] of Object.entries(spaces)) {
  const isRoom = plural === 'rooms';
  const toRows = async (rows) => {
    const [owners, reports] = await Promise.all([User.find({ _id: { $in: rows.map((r) => r.owner) } }).select('displayName publicId').lean(), Report.aggregate([{ $match: { targetType: s.kind, targetId: { $in: rows.map((r) => r._id) }, status: 'open' } }, { $group: { _id: '$targetId', n: { $sum: 1 } } }])]);
    const o = new Map(owners.map((u) => [String(u._id), { id: u._id, displayName: u.displayName, publicId: u.publicId }]));
    return rows.map((r) => ({ id: r._id, name: r.name, description: r.description, imageUrl: r.imageUrl, memberCount: r.memberCount, maxMembers: r.maxMembers, joinMode: r.joinMode, locked: r.locked, status: r.status, lastMessageAt: r.lastMessageAt, createdAt: r.createdAt, owner: o.get(String(r.owner)) ?? null, openReports: reports.find((x) => x._id.equals(r._id))?.n ?? 0, ...(isRoom && { featured: r.featured, boostedUntil: r.boostedUntil > new Date() ? r.boostedUntil : null, audioLive: r.audioLive, category: r.category }) }));
  };
  api.route({
    method: 'get', path: `/${plural}`, auth: 'admin', permission: 'spaces.read', summary: `Search ${plural}`, description: isRoom ? undefined : 'Shows facts about a group, never its messages.', query: pageQuery(100).extend({ q: z.string().trim().max(60).optional(), status: z.enum(['active', 'removed']).default('active'), ...(isRoom && { live: z.enum(['true']).optional(), boosted: z.enum(['true']).optional() }) }), response: page(Space),
    handler: async ({ query }) => { const p = paginate(await s.Space.find({ status: query.status, ...(query.q && { nameKey: { $regex: escapeRegex(nameKey(query.q)) } }), ...(query.live && { audioLive: true }), ...(query.boosted && { boostedUntil: { $gt: new Date() } }), ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean(), query.limit, '_id'); return { nextCursor: p.nextCursor, items: await toRows(p.items) }; },
  });
  api.route({
    method: 'patch', path: `/${plural}/:id`, auth: 'admin', permission: 'spaces.manage', summary: `Change a ${s.kind}${isRoom ? ', feature it, or stop its boost' : ''}`, params: z.object({ id }), response: ok,
    body: z.strictObject({ name: z.string().trim().min(2).max(60).optional(), locked: z.boolean().optional(), maxMembers: z.number().int().min(2).optional(), ownerId: id.optional(), ...(isRoom && { featured: z.boolean().optional(), listed: z.boolean().optional(), category: id.nullable().optional(), stopBoost: z.boolean().optional(), endAudio: z.boolean().optional() }), reason }),
    handler: async (ctx) => {
      const space = await s.getSpace(ctx.params.id);
      const { reason: why, ownerId, stopBoost, endAudio, ...set } = ctx.body;
      if (set.name) set.nameKey = nameKey(set.name);
      if (stopBoost) { set.boostedUntil = null; await RoomBoost.updateMany({ room: space._id, endsAt: { $gt: new Date() } }, { stopped: true }); }
      if (endAudio) { const live = await AudioSession.findOne({ room: space._id, status: 'live' }).lean(); if (live) await endSession(live); }
      if (Object.keys(set).length) await s.Space.updateOne({ _id: space._id }, { $set: set });
      if (ownerId) {
        // The creator keeps the place. Only a closed account gives it up, so that a room is never left without anyone.
        if (await User.exists({ _id: space.owner, status: { $in: ['active', 'suspended'] } })) throw new AppError('OWNER_PROTECTED');
        await s.transfer(space, ownerId);
      }
      await audit(ctx, `${s.kind}.update`, { targetType: s.kind, targetId: ctx.params.id, reason: why, before: Object.fromEntries(Object.keys(set).map((k) => [k, space[k]])), after: { ...set, ...(ownerId && { ownerId }), ...(endAudio && { endAudio }) } });
      return OK;
    },
  });
  api.route({
    method: 'delete', path: `/${plural}/:id`, auth: 'admin', permission: 'spaces.manage', summary: `Remove a ${s.kind} that breaks the rules`, params: z.object({ id }), body: z.object({ reason }), response: ok,
    handler: async (ctx) => { const space = await s.getSpace(ctx.params.id); await s.remove(space); await audit(ctx, `${s.kind}.remove`, { targetType: s.kind, targetId: ctx.params.id, reason: ctx.body.reason, before: { name: space.name } }); return OK; },
  });
}

api.route({
  method: 'post', path: '/content/remove', auth: 'admin', permission: 'content.moderate', summary: 'Remove a reported post, comment, story or message', response: ok,
  body: z.object({ type: z.enum(['tweet', 'comment', 'story', 'room_message', 'group_message']), id, reason }),
  handler: async (ctx) => {
    const { type, id: target, reason: why } = ctx.body;
    const find = { tweet: () => Tweet.findById(target).lean(), comment: () => TweetComment.findById(target).lean(), story: () => Story.findById(target).lean(), room_message: () => rooms.Msg.findById(target).lean(), group_message: () => groups.Msg.findById(target).lean() };
    const doc = await find[type]();
    if (!doc) throw new AppError('NOT_FOUND');
    if (type === 'tweet') await removeTweet(doc);
    if (type === 'comment') await removeComment(doc);
    if (type === 'story') await removeStory(doc);
    if (type === 'room_message') await rooms.eraseMessage(await rooms.getSpace(doc.space), doc);
    if (type === 'group_message') await groups.eraseMessage(await groups.getSpace(doc.space), doc);
    await audit(ctx, 'content.remove', { targetType: type, targetId: target, reason: why, before: { text: doc.text } });
    return OK;
  },
});
api.route({
  method: 'get', path: '/tweets', auth: 'admin', permission: 'content.moderate', summary: 'Public posts and their numbers', query: pageQuery(100).extend({ featured: z.enum(['true']).optional() }), response: page(z.looseObject({ id: z.string() })),
  handler: async ({ query }) => { const p = paginate(await Tweet.find({ audience: 'public', repostOf: null, removed: false, ...(query.featured && { featured: true }), ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).populate({ path: 'user', model: 'User', select: 'displayName publicId' }).lean(), query.limit, '_id'); return { nextCursor: p.nextCursor, items: p.items.map((t) => ({ id: t._id, text: t.text, author: t.user && { id: t.user._id, displayName: t.user.displayName, publicId: t.user.publicId }, likes: t.likes, comments: t.comments, reposts: t.reposts, featured: t.featured, mediaCount: t.media.length, createdAt: t.createdAt })) }; },
});
api.route({ method: 'post', path: '/tweets/:id/feature', auth: 'admin', permission: 'content.moderate', summary: 'Feature a post, or stop', params: z.object({ id }), body: z.object({ featured: z.boolean() }), response: ok, handler: async (ctx) => { if (!(await Tweet.updateOne({ _id: ctx.params.id, audience: 'public', removed: false }, { featured: ctx.body.featured })).matchedCount) throw new AppError('NOT_FOUND'); await audit(ctx, 'tweet.feature', { targetType: 'tweet', targetId: ctx.params.id, after: ctx.body }); return OK; } });

api.route({
  method: 'post', path: '/uploads', auth: 'admin', permission: 'catalog.write', summary: 'Authorize an artwork or animation upload', body: z.object({ mime: z.string().max(120), bytes: z.number().int().positive(), name: z.string().max(200).default('') }), response: z.object({ mediaId: z.string(), uploadUrl: z.string(), fields: z.record(z.string(), z.string()), maxBytes: z.number() }),
  handler: ({ admin, body }) => signUpload(admin._id, { ...body, purpose: 'catalog' }),
});
api.route({ method: 'post', path: '/uploads/:id/confirm', auth: 'admin', permission: 'catalog.write', summary: 'Check the upload and get its address', params: z.object({ id }), response: MediaDto, handler: async ({ admin, params }) => { const m = await confirmUpload(admin._id, params.id); m.refs = 1; await m.save(); return toMedia(m); } });

// ---------- One person, everything public they have ----------
const byId = z.object({ id });
const Named = z.object({ id: z.string(), nameAr: z.string(), icon: z.string() });
/** A team member's app account opens the team tools, so only who manages the team may touch it. */
const assertNotTeam = async (ctx) => { if (!can(ctx.admin, 'admins.manage') && await Admin.exists({ user: ctx.params.id, active: true })) throw new AppError('FORBIDDEN'); };
api.route({
  method: 'get', path: '/users/:id', auth: 'admin', permission: 'users.read', summary: 'Rooms, belongings and public content of a user', params: byId,
  description: 'Public rooms only: groups and private chats are counted elsewhere and never opened.',
  response: z.object({
    plan: z.object({ nameAr: z.string(), tier: z.string(), status: z.string(), expiresAt: z.string() }).nullable(), publishing: z.string().nullable(),
    badges: z.array(Named.extend({ source: z.string(), expiresAt: z.string().nullable() })), items: z.array(Named.extend({ kind: z.string(), productId: z.string(), quantity: z.number(), expiresAt: z.string().nullable() })),
    rooms: z.array(z.object({ id: z.string(), name: z.string(), role: z.string(), state: z.string(), mutedUntil: z.string().nullable(), bannedUntil: z.string().nullable() })),
    counts: z.object({ roomMessages: z.number(), tweets: z.number(), comments: z.number(), stories: z.number(), giftsSent: z.number(), giftsReceived: z.number(), purchases: z.number(), blockedBy: z.number() }),
    networkBan: z.string().nullable(), entryMessage: z.string(),
  }),
  handler: async ({ params }) => {
    const user = await User.findById(params.id).lean();
    if (!user) throw new AppError('USER_NOT_FOUND');
    const u = user._id;
    const [plan, publishing, badges, items, members, ban, ...counts] = await Promise.all([
      Subscription.findOne({ user: u, status: { $ne: 'expired' } }).lean(), publisherTier(u), UserBadge.find({ user: u, scope: 'global', ...live() }).populate('badge').sort({ _id: -1 }).lean(),
      Inventory.find({ $and: [{ user: u }, live()] }).populate({ path: 'product', model: 'StoreProduct' }).sort({ _id: -1 }).limit(200).lean(),
      rooms.Member.find({ user: u, state: { $in: ['active', 'banned'] } }).sort({ _id: -1 }).limit(100).lean(), NetworkBan.findOne({ user: u, until: { $gt: new Date() } }).lean(),
      rooms.Msg.countDocuments({ sender: u, type: { $ne: 'system' }, deletedAt: null }), Tweet.countDocuments({ user: u, removed: false }), TweetComment.countDocuments({ user: u, removed: false }), Story.countDocuments({ user: u, removed: false }),
      GiftTransaction.countDocuments({ from: u }), GiftTransaction.countDocuments({ to: u }), Purchase.countDocuments({ user: u }), Block.countDocuments({ blocked: u }),
    ]);
    const spaces = new Map((await rooms.Space.find({ _id: { $in: members.map((m) => m.space) }, status: 'active' }).select('name').lean()).map((s) => [String(s._id), s.name]));
    const names = ['roomMessages', 'tweets', 'comments', 'stories', 'giftsSent', 'giftsReceived', 'purchases', 'blockedBy'];
    return {
      plan: plan && { nameAr: plan.nameAr, tier: plan.tier, status: plan.status, expiresAt: plan.expiresAt }, publishing,
      badges: badges.filter((b) => b.badge).map((b) => ({ id: b.badge._id, nameAr: b.badge.nameAr, icon: b.badge.icon, source: b.source, expiresAt: b.expiresAt })),
      items: items.filter((i) => i.product).map((i) => ({ id: i._id, productId: i.product._id, nameAr: i.product.nameAr, icon: '', kind: i.kind, quantity: i.quantity, expiresAt: i.expiresAt })),
      rooms: members.filter((m) => spaces.has(String(m.space))).map((m) => ({ id: m.space, name: spaces.get(String(m.space)), role: m.role, state: m.state, mutedUntil: m.mutedUntil, bannedUntil: m.bannedUntil })),
      counts: Object.fromEntries(names.map((n, i) => [n, counts[i]])), networkBan: ban?.until ?? null, entryMessage: user.entryMessage?.text ?? '',
    };
  },
});
api.route({
  method: 'post', path: '/users/:id/items', auth: 'admin', permission: 'badges.assign', summary: 'Give a store product, or take one back', params: byId, response: ok,
  body: z.object({ productId: id, give: z.boolean(), reason }),
  handler: async (ctx) => {
    const { productId, give, reason: why } = ctx.body;
    const [user, product] = await Promise.all([User.exists({ _id: ctx.params.id }), Catalog.products.findById(productId).lean()]);
    if (!user) throw new AppError('USER_NOT_FOUND');
    if (!product) throw new AppError('NOT_FOUND');
    if (give) await inTransaction((session) => deliver(session, ctx.params.id, product));
    else await takeItem(ctx.params.id, product);
    await audit(ctx, give ? 'item.give' : 'item.take', { targetType: 'user', targetId: ctx.params.id, reason: why, after: { product: productId, name: product.nameAr } });
    return OK;
  },
});
api.route({
  method: 'post', path: '/users/:id/rooms', auth: 'admin', permission: 'spaces.manage', summary: 'Remove or ban a user in one public room, or in all of them', params: byId, response: z.object({ rooms: z.number() }),
  body: z.object({ roomId: id.nullable().describe('null: every room'), action: z.enum(['remove', 'ban', 'unban']), hours: z.number().int().min(0).max(8760).default(0), reason }),
  handler: async (ctx) => {
    await assertNotTeam(ctx);
    const { roomId, action, hours, reason: why } = ctx.body;
    const user = ctx.params.id;
    const list = await rooms.Member.find({ user, ...(roomId && { space: roomId }), state: action === 'unban' ? 'banned' : 'active' }).lean();
    let n = 0;
    for (const m of list) {
      // A creator keeps their own room; to close that room use its page.
      if (m.role === 'owner') { if (roomId) throw new AppError('OWNER_PROTECTED'); continue; }
      const space = await rooms.Space.findOne({ _id: m.space, status: 'active' }).lean();
      if (!space) continue;
      if (action === 'unban') await rooms.Member.deleteOne({ _id: m._id, state: 'banned' });
      else {
        await rooms.dropMember(space, user, action === 'ban' ? { state: 'banned', role: 'member', bannedUntil: hours ? new Date(Date.now() + hours * 36e5) : null } : undefined);
        await rooms.announce(space, null, action === 'ban' ? 'team_ban' : 'team_remove', user, hours);
      }
      n += 1;
    }
    await audit(ctx, `user.room_${action}`, { targetType: 'user', targetId: user, reason: why, after: { room: roomId ?? 'all', rooms: n, hours } });
    return { rooms: n };
  },
});
api.route({
  method: 'post', path: '/users/:id/erase', auth: 'admin', permission: 'content.moderate', summary: 'Erase the public content of a user', params: byId, response: z.object({ erased: z.number() }), limit: [20, 3600],
  body: z.object({ what: z.array(z.enum(['roomMessages', 'tweets', 'comments', 'stories'])).min(1), reason }),
  handler: async (ctx) => {
    await assertNotTeam(ctx);
    const user = ctx.params.id;
    const steps = {
      tweets: async () => { const rows = await Tweet.find({ user, removed: false }).limit(5000).lean(); for (const t of rows) await removeTweet(t); return rows.length; },
      comments: async () => { const rows = await TweetComment.find({ user, removed: false }).limit(5000).lean(); for (const c of rows) await removeComment(c); return rows.length; },
      stories: async () => { const rows = await Story.find({ user, removed: false }).limit(1000).lean(); for (const s of rows) await removeStory(s); return rows.length; },
      roomMessages: async () => {
        const rows = await rooms.Msg.find({ sender: user, type: { $ne: 'system' }, deletedAt: null }).sort({ _id: -1 }).limit(5000).lean();
        const known = new Map((await rooms.Space.find({ _id: { $in: rows.map((m) => m.space) } }).lean()).map((s) => [String(s._id), s]));
        for (const m of rows) if (known.has(String(m.space))) await rooms.eraseMessage(known.get(String(m.space)), m);
        return rows.length;
      },
    };
    let erased = 0;
    for (const w of new Set(ctx.body.what)) erased += await steps[w]();
    await audit(ctx, 'user.erase', { targetType: 'user', targetId: user, reason: ctx.body.reason, after: { what: ctx.body.what, erased } });
    return { erased };
  },
});
const BanDto = z.object({ id: z.string(), ip: z.string(), until: z.string(), reason: z.string(), userId: z.string().nullable() });
api.route({ method: 'get', path: '/network-bans', auth: 'admin', permission: 'users.moderate', summary: 'Networks that cannot sign in now', response: z.array(BanDto), handler: async () => (await NetworkBan.find({ until: { $gt: new Date() } }).sort({ _id: -1 }).limit(200).lean()).map((b) => ({ id: b._id, ip: b.ip, until: b.until, reason: b.reason ?? '', userId: b.user ?? null })) });
api.route({ method: 'delete', path: '/network-bans/:id', auth: 'admin', permission: 'users.moderate', summary: 'Open a network again', params: byId, response: ok, handler: async (ctx) => { const b = await NetworkBan.findByIdAndDelete(ctx.params.id).lean(); if (!b) throw new AppError('NOT_FOUND'); await audit(ctx, 'network.open', { targetType: 'network', targetId: b.ip }); return OK; } });

const Money = z.record(z.string(), z.number());
api.route({
  method: 'get', path: '/overview', auth: 'admin', permission: 'stats.read', summary: 'Numbers of rooms, groups, content, economy and support for a period', query: z.object({ from: z.iso.datetime().optional(), to: z.iso.datetime().optional() }),
  response: z.object({ now: Money, period: Money, revenue: z.array(z.object({ currency: z.string(), provider: z.string(), amountMinor: z.number(), count: z.number() })), spending: z.array(z.object({ type: z.string(), coins: z.number(), count: z.number() })) }),
  handler: async ({ query }) => {
    const range = { $gte: new Date(query.from ?? Date.now() - 30 * 864e5), $lte: new Date(query.to ?? Date.now()) };
    const at = { createdAt: range };
    const [roomsN, activeRooms, groupsN, live, stories, tweets, subs, tickets, frozen, holdings, roomMessages, groupMessages, gifts, boosts, sales, newTweets, newTickets, revenue, spending] = await Promise.all([
      rooms.Space.countDocuments({ status: 'active' }), rooms.Space.countDocuments({ status: 'active', lastMessageAt: { $gt: new Date(Date.now() - 864e5) } }), groups.Space.countDocuments({ status: 'active' }), AudioSession.countDocuments({ status: 'live' }),
      Story.countDocuments({ removed: false, expiresAt: { $gt: new Date() } }), Tweet.countDocuments({ removed: false }), Subscription.countDocuments({ status: { $ne: 'expired' } }), Ticket.countDocuments({ status: { $ne: 'closed' } }), Wallet.countDocuments({ frozen: true }),
      Wallet.aggregate([{ $group: { _id: null, purchased: { $sum: '$purchased' }, promo: { $sum: '$promo' } } }]), rooms.Msg.countDocuments(at), groups.Msg.countDocuments(at), GiftTransaction.countDocuments(at), RoomBoost.countDocuments(at), Purchase.countDocuments(at), Tweet.countDocuments(at), Ticket.countDocuments(at),
      Payment.aggregate([{ $match: { status: 'completed', ...at } }, { $group: { _id: { c: '$currency', p: '$provider' }, amountMinor: { $sum: '$amountMinor' }, count: { $sum: 1 } } }]), Ledger.aggregate([{ $match: at }, { $group: { _id: '$type', coins: { $sum: '$amount' }, count: { $sum: 1 } } }]),
    ]);
    return {
      now: { rooms: roomsN, activeRooms, groups: groupsN, liveAudio: live, activeStories: stories, tweets, subscriptions: subs, openTickets: tickets, frozenWallets: frozen, purchasedCoins: holdings[0]?.purchased ?? 0, promoCoins: holdings[0]?.promo ?? 0 },
      period: { roomMessages, groupMessages, gifts, boosts, storeSales: sales, tweets: newTweets, tickets: newTickets },
      revenue: revenue.map((r) => ({ currency: r._id.c ?? '', provider: r._id.p, amountMinor: r.amountMinor ?? 0, count: r.count })), spending: spending.map((r) => ({ type: r._id, coins: r.coins, count: r.count })),
    };
  },
});

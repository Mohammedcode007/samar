import mongoose from 'mongoose';
import { z } from 'zod';
import { id, OK, ok, page, pageQuery, cursorFilter, paginate } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { escapeRegex, nameKey } from '../../lib/names.js';
import { emitAll, emitTo, onLogout } from '../../lib/bus.js';
import { UserCard, cardMap, publicCards } from '../users/users.dto.js';
import { getSettings } from '../settings/settings.js';
import { Catalog, Item, SLOTS, view } from '../catalog/catalog.js';
import { ownedItem, usedElsewhere } from '../economy/store.js';
import { giftPlaces } from '../economy/gifts.js';
import { ensureWallet, idempotencyKey, once, pushWallet, spend } from '../economy/wallet.js';
import { notify } from '../notifications/notifications.service.js';
import { defineSpace } from './space.js';
import { depart, hereCounts, hereIds, presenceSteps } from './here.js';
import { redis } from '../../lib/infra.js';

const { Schema } = mongoose;
/** Where each room look is kept on the room. */
const LOOK_FIELD = { theme: 'theme', decoration: 'decoration', frame: 'frame', name: 'nameLook', badge: 'badge' };

const favoriteSchema = new Schema({ user: Schema.Types.ObjectId, room: Schema.Types.ObjectId }, { timestamps: true, collection: 'room_favorites' });
favoriteSchema.index({ user: 1, room: 1 }, { unique: true });
const Favorite = mongoose.model('RoomFavorite', favoriteSchema);

const boostSchema = new Schema({ room: { type: Schema.Types.ObjectId, ref: 'Room', required: true }, user: { type: Schema.Types.ObjectId, required: true }, package: Schema.Types.ObjectId, nameAr: String, nameEn: String, hours: Number, price: Number, startsAt: Date, endsAt: Date, stopped: { type: Boolean, default: false }, told: { type: Boolean, default: false }, key: { type: String, unique: true } }, { timestamps: true, collection: 'room_boosts' });
boostSchema.index({ room: 1, _id: -1 });
export const RoomBoost = mongoose.model('RoomBoost', boostSchema);

const boosted = () => ({ boostedUntil: { $gt: new Date() } });
const listed = { status: 'active', listed: true };

/** What the creator allows in the room. */
export const GameRules = z.object({ enabled: z.boolean(), who: z.enum(['everyone', 'staff']), battles: z.boolean(), off: z.array(z.string()) });
export const gameRules = (room) => ({ enabled: true, who: 'everyone', battles: true, off: [], ...room.games });

export const rooms = defineSpace({
  kind: 'room', plural: 'rooms', tag: 'Rooms',
  roles: { owner: 6, super_admin: 5, admin: 4, moderator: 2, member: 1 },
  defaults: { editInfo: 4, invite: 1, approve: 2, deleteMessages: 2, pin: 2, mute: 2, kick: 2, ban: 4, assignRoles: 4, assignBadges: 5, announce: 4, audio: 2, boost: 4, viewLog: 2 },
  joinMode: 'open',
  uniqueNames: true,
  creatorTools: true,
  onClear: [async (space, ids) => { for (const step of rooms.clearSteps) await step(space, ids); }],
  clearsOnExit: true,
  mediaParts: ['background'], // a picture behind the whole room, set by its administrators
  guardOn: true,
  guardRank: 5, // the creator and owners
  teamManages: true,
  filterWords: true, // public places: the banned list applies to messages too
  extra: {
    category: { type: Schema.Types.ObjectId, default: null }, country: { type: String, default: null }, language: { type: String, enum: ['ar', 'en', 'other'], default: 'ar' },
    games: { type: Schema.Types.Mixed, default: {} }, playing: { type: Number, default: 0 }, battleUntil: { type: Date, default: null }, watch: { type: Schema.Types.Mixed, default: null },
    music: { type: String, enum: ['everyone', 'staff', 'off'], default: 'everyone' }, songs: { type: [Schema.Types.Mixed], default: [] },
    listed: { type: Boolean, default: true }, featured: { type: Boolean, default: false }, boostedUntil: { type: Date, default: null },
    theme: { type: Schema.Types.Mixed, default: null }, decoration: { type: Schema.Types.Mixed, default: null },
    frame: { type: Schema.Types.Mixed, default: null }, nameLook: { type: Schema.Types.Mixed, default: null }, badge: { type: Schema.Types.Mixed, default: null }, // bought in the store, shown in the list of rooms
 seatCount: { type: Number, default: null }, audioLive: { type: Boolean, default: false },
    backgroundUrl: { type: String, default: null }, backgroundMedia: { type: Schema.Types.ObjectId, default: null },
    radio: { type: Schema.Types.Mixed, default: null }, // growth/lively.js: songs from links, heard together
    party: { type: Schema.Types.Mixed, default: null }, // growth/lively.js: a celebration with its decorations, for a while
    board: { type: String, default: 'everyone' }, // who plays the sound board
  },
  indexes: [{ status: 1, listed: 1, memberCount: -1 }, { boostedUntil: 1 }, { status: 1, listed: 1, lastMessageAt: -1 }],
  input: { category: id.nullable(), country: z.string().regex(/^[A-Z]{2}$/).nullable(), language: z.enum(['ar', 'en', 'other']), listed: z.boolean(), music: z.enum(['everyone', 'staff', 'off']), board: z.enum(['everyone', 'stage', 'staff', 'off']).describe('who plays the sound board (applause, zaghrouta…)') },
  view: { category: z.string().nullable(), country: z.string().nullable(), language: z.string(), listed: z.boolean(), featured: z.boolean(), boostedUntil: z.string().nullable(), theme: z.any(), decoration: z.any(), frame: z.any(), nameLook: z.any(), badge: z.any(), audioLive: z.boolean(), favorite: z.boolean(), here: z.number().describe('people with the room open right now'), games: GameRules, playing: z.number().describe('games running now'), battle: z.boolean(), watch: z.boolean(), music: z.string(), board: z.string(), backgroundUrl: z.string().nullable(), radio: z.boolean(), party: z.object({ kind: z.string(), name: z.string(), byName: z.string(), until: z.string() }).nullable() },
  async extraView(viewer, rows) {
    const fav = new Set((await Favorite.find({ user: viewer, room: { $in: rows.map((r) => r._id) } }).distinct('room')).map(String));
    const here = await hereCounts(rows.map((r) => r._id));
    return (r) => ({ category: r.category, country: r.country, language: r.language, listed: r.listed, featured: r.featured, boostedUntil: r.boostedUntil > new Date() ? r.boostedUntil : null, theme: r.theme, decoration: r.decoration, frame: r.frame ?? null, nameLook: r.nameLook ?? null, badge: r.badge ?? null, audioLive: r.audioLive, favorite: fav.has(String(r._id)), here: here.get(String(r._id)) ?? 0, games: gameRules(r), playing: r.playing ?? 0, battle: Boolean(r.battleUntil > new Date()), watch: Boolean(r.watch), music: r.music ?? 'everyone', board: r.board ?? 'everyone', backgroundUrl: r.backgroundUrl ?? null, radio: Boolean(r.radio?.now), party: r.party && r.party.until > new Date() ? { kind: r.party.kind, name: r.party.name ?? '', byName: r.party.byName ?? '', until: r.party.until } : null });
  },
  guestRead: (room) => room.joinMode === 'open',
  afterMessage: async (room, user, message) => { for (const step of rooms.onMessage) await step(room, user, message); },
  onLeave: async (room, userId) => { await depart(room._id, userId); await rooms.hooks.leave?.(room, userId); },
  onRemove: (room) => rooms.hooks.remove?.(room),
  routes: {
    before({ api, Space, SpaceDto, toSpaces }) {
      api.route({ method: 'get', path: '/categories', summary: 'Room categories', response: z.array(Item), handler: async () => (await Catalog['room-categories'].find({ active: true, archived: false }).sort({ order: 1 }).lean()).map(view) });
      api.route({
        method: 'get', path: '/discover', summary: 'Find rooms by section, category, country or words',
        description: 'Boosted rooms are picked at random among the active boosts on each request, so every paid room gets a fair share of the top places.',
        query: pageQuery(30).extend({ section: z.enum(['popular', 'boosted', 'featured', 'new', 'active', 'live', 'recommended', 'favorites']).default('popular'), category: id.optional(), country: z.string().regex(/^[A-Z]{2}$/).optional(), q: z.string().trim().max(60).optional() }),
        response: page(SpaceDto).extend({ boosted: z.array(SpaceDto) }),
        handler: async ({ user, query }) => {
          const { section, cursor, limit } = query;
          const filter = { ...listed, ...(query.category && { category: query.category }), ...(query.country && { country: query.country }) };
          if (query.q) filter.nameKey = { $regex: escapeRegex(nameKey(query.q)) };
          if (section === 'boosted') Object.assign(filter, boosted());
          if (section === 'featured') filter.featured = true;
          if (section === 'live') filter.audioLive = true;
          if (section === 'favorites') filter._id = { $in: await Favorite.find({ user: user._id }).distinct('room') };
          if (section === 'recommended') filter.language = user.lang;
          const byMembers = ['popular', 'recommended'].includes(section);
          const field = section === 'new' ? '_id' : 'lastMessageAt';
          let rows; let nextCursor;
          if (byMembers) { // numbers are not dates, so this list pages by position
            const skip = /^\d{1,4}$/.test(cursor ?? '') ? Number(cursor) : 0;
            rows = await Space.find(filter).sort({ memberCount: -1, _id: -1 }).skip(skip).limit(limit + 1).lean();
            nextCursor = rows.length > limit && skip < 2000 ? String(skip + limit) : null;
            rows = rows.slice(0, limit);
          } else {
            const found = await Space.find({ $and: [filter, cursorFilter(cursor, field)] }).sort({ [field]: -1, _id: -1 }).limit(limit + 1).lean();
            ({ items: rows, nextCursor } = paginate(found, limit, field));
          }
          const slots = (await getSettings()).rooms.boostedSlots;
          const top = cursor || section === 'boosted' ? [] : await Space.aggregate([{ $match: { ...listed, ...boosted(), ...(query.category && { category: new mongoose.Types.ObjectId(query.category) }) } }, { $sample: { size: slots } }]);
          return { items: await toSpaces(user._id, rows), nextCursor, boosted: await toSpaces(user._id, top) };
        },
      });
      api.route({
        method: 'get', path: '/here', summary: 'How many people have each room open right now', description: 'For lists that stay on the screen: ask again every half minute.',
        query: z.object({ ids: z.string().max(25 * 25).transform((v) => v.split(',').filter(Boolean)).pipe(z.array(id).max(25)) }), response: z.record(z.string(), z.number()),
        handler: async ({ query }) => Object.fromEntries(await hereCounts(query.ids)),
      });
      api.route({ method: 'get', path: '/boost-packages', summary: 'Boost packages', response: z.array(Item), handler: async () => (await Catalog['boost-packages'].find({ active: true, archived: false }).sort({ order: 1, hours: 1 }).lean()).map(view) });
    },
    after({ api, Space, SpaceDto, Member, enter, can, log, channel, one }) {
      const byId = z.object({ id });
      api.route({
        method: 'get', path: '/:id/online', summary: 'Who has the room open now', params: byId, response: z.object({ count: z.number(), users: z.array(UserCard.extend({ role: z.string().nullable() })) }),
        handler: async ({ user, params }) => {
          await enter(user._id, params.id, { read: true });
          const ids = await hereIds(params.id);
          // Everyone inside is listed: being in a public room is seen by all, whatever one shows of being online.
          const [cards, members] = await Promise.all([cardMap(user._id, ids.slice(0, 100)), Member.find({ space: params.id, user: { $in: ids.slice(0, 100) }, state: 'active' }).select('user role').lean()]);
          const role = new Map(members.map((m) => [String(m.user), m.role]));
          return { count: ids.length, users: [...cards.values()].sort((a, b) => b.look.level - a.look.level).map((c) => ({ ...c, role: role.get(c.id) ?? null })) };
        },
      });
      for (const [method, on] of [['put', true], ['delete', false]]) {
        api.route({
          method, path: '/:id/favorite', summary: `${on ? 'Add to' : 'Remove from'} favorites`, params: byId, response: ok,
          handler: async ({ user, params }) => { if (on) { await enter(user._id, params.id, { read: true }); await Favorite.updateOne({ user: user._id, room: params.id }, {}, { upsert: true }); } else await Favorite.deleteOne({ user: user._id, room: params.id }); return OK; },
        });
      }
      const BoostDto = z.object({ id: z.string(), nameAr: z.string(), nameEn: z.string(), hours: z.number(), price: z.number(), startsAt: z.string(), endsAt: z.string(), stopped: z.boolean(), createdAt: z.string() });
      const toBoost = (b) => ({ id: b._id, nameAr: b.nameAr, nameEn: b.nameEn, hours: b.hours, price: b.price, startsAt: b.startsAt, endsAt: b.endsAt, stopped: b.stopped, createdAt: b.createdAt });
      api.route({
        method: 'post', path: '/:id/boosts', summary: 'Boost a public room with coins', description: 'Adds to the time that is left. There is no such endpoint for private groups.', limit: [10, 60], params: byId, body: z.object({ packageId: id, idempotencyKey }), response: BoostDto,
        handler: async ({ user, params, body }) => {
          const { space } = await enter(user._id, params.id, { action: 'boost' });
          if (!space.listed) throw new AppError('NOT_AVAILABLE');
          const { maxBoostHours } = (await getSettings()).economy;
          await ensureWallet(user._id);
          const key = `boost:${user._id}:${body.idempotencyKey}`;
          const boost = await once(key, () => RoomBoost.findOne({ key }).lean(), async (session) => {
            const p = await Catalog['boost-packages'].findOne({ _id: body.packageId, active: true, archived: false }).session(session).lean();
            if (!p) throw new AppError('NOT_AVAILABLE');
            await spend(session, { user: user._id, amount: p.price, type: 'boost', key, to: 'platform:boosts', ref: { kind: 'room', id: space._id } });
            const now = new Date();
            const room = await Space.findById(space._id).session(session).lean();
            const startsAt = room.boostedUntil > now ? room.boostedUntil : now;
            const endsAt = new Date(+startsAt + p.hours * 36e5);
            if (endsAt - now > maxBoostHours * 36e5) throw new AppError('LIMIT_REACHED', { maxHours: maxBoostHours });
            await Space.updateOne({ _id: space._id }, { boostedUntil: endsAt }, { session });
            const [doc] = await RoomBoost.create([{ room: space._id, user: user._id, package: p._id, nameAr: p.nameAr, nameEn: p.nameEn, hours: p.hours, price: p.price, startsAt, endsAt, key }], { session });
            return doc.toObject();
          });
          await log(space, user._id, 'boost', null, { hours: boost.hours });
          await pushWallet(user._id);
          emitTo(channel(space._id), 'room:update', { id: String(space._id) });
          // Everyone inside sees who lifted the room, with its own effect, and the line stays in the chat.
          if (!boost.told) {
            await RoomBoost.updateOne({ _id: boost._id }, { told: true });
            await rooms.announce(space, user._id, 'boosted', null, { hours: boost.hours, until: boost.endsAt });
            const card = (await publicCards([user._id])).get(String(user._id));
            emitTo(channel(space._id), 'room:boosted', { id: String(space._id), user: card, hours: boost.hours });
          }
          return toBoost(boost);
        },
      });
      api.route({
        method: 'get', path: '/:id/boosts', summary: 'Boost history of a room', params: byId, query: pageQuery(), response: page(BoostDto),
        handler: async ({ user, params, query }) => { const { space } = await enter(user._id, params.id, { action: 'boost' }); const p = paginate(await RoomBoost.find({ room: space._id, ...cursorFilter(query.cursor, '_id') }).sort({ _id: -1 }).limit(query.limit + 1).lean(), query.limit, '_id'); return { ...p, items: p.items.map(toBoost) }; },
      });
      api.route({
        method: 'put', path: '/:id/theme', summary: 'Use an owned room look: theme, decoration, frame, name colors or badge (null removes it)', params: byId, body: z.object({ slot: z.enum(['theme', 'decoration', 'frame', 'name', 'badge']), itemId: id.nullable() }), response: SpaceDto,
        handler: async ({ user, params, body }) => {
          const { space } = await enter(user._id, params.id, { action: 'editInfo' });
          let value = null;
          if (body.itemId) {
            const { item, product } = await ownedItem(user._id, body.itemId);
            if (SLOTS[product.kind] !== `room:${body.slot}`) throw new AppError('NOT_AVAILABLE');
            value = { ...product.render, item: item._id, expiresAt: item.expiresAt };
          }
          await Space.updateOne({ _id: space._id }, { [LOOK_FIELD[body.slot]]: value });
          emitTo(channel(space._id), 'room:update', { id: String(space._id) });
          return one(user._id, space._id);
        },
      });
    },
  },
});
/** Steps of other modules when someone leaves a room, when it is deleted, and after a gift or a message in it. */
rooms.hooks = {};
rooms.onGift = [];
rooms.onMessage = [];
/** Steps after the creator empties the members list. */
rooms.clearSteps = [];
onLogout.push((userId) => rooms.exitAll(userId));

giftPlaces.room = {
  async check(user, target, roomId) {
    await rooms.enter(user._id, roomId);
    if ((await rooms.getMember(roomId, target._id))?.state !== 'active') throw new AppError('NOT_MEMBER');
  },
  /** Counted for the room (the seats' charm, the room's top), without a message of its own. */
  async quiet(user, target, row, roomId) {
    const space = await rooms.getSpace(roomId);
    for (const step of rooms.onGift) await step(space, user, target, row);
  },
  /** One message and one effect for a gift that went to every microphone. */
  async showAll(user, rows, roomId, names) {
    const space = await rooms.getSpace(roomId);
    const first = rows[0];
    const gift = { ...first.snapshot, quantity: first.quantity, toAll: true, toCount: rows.length, toName: names.slice(0, 3).join('، ') };
    await rooms.broadcast(space, 'message:new', await rooms.persist(space, user._id, { type: 'gift', gift }));
    emitTo(rooms.channel(roomId), 'gift:effect', { roomId: String(roomId), fromId: String(user._id), fromName: user.displayName, gift: JSON.parse(JSON.stringify(gift)) });
    const total = rows.reduce((a, r) => a + r.total, 0);
    const { bigGiftCoins } = (await getSettings()).economy;
    if (bigGiftCoins && total >= bigGiftCoins && space.listed) emitAll('gift:news', { roomId: String(roomId), roomName: space.name, fromName: user.displayName, gift: JSON.parse(JSON.stringify(gift)) });
  },
  async show(user, target, row, roomId) {
    const space = await rooms.getSpace(roomId);
    const gift = { ...row.snapshot, quantity: row.quantity, toId: String(target._id), toName: target.displayName };
    await rooms.broadcast(space, 'message:new', await rooms.persist(space, user._id, { type: 'gift', gift }));
    emitTo(rooms.channel(roomId), 'gift:effect', { roomId: String(roomId), fromId: String(user._id), fromName: user.displayName, gift: JSON.parse(JSON.stringify(gift)) });
    for (const step of rooms.onGift) await step(space, user, target, row);
    const { bigGiftCoins } = (await getSettings()).economy;
    if (bigGiftCoins && row.total >= bigGiftCoins && space.listed) emitAll('gift:news', { roomId: String(roomId), roomName: space.name, fromName: user.displayName, gift: JSON.parse(JSON.stringify(gift)) });
  },
};

/** Tells owners when a boost ends, once, and clears expired room themes. */
export async function expireBoosts(now = new Date()) {
  const ended = await rooms.Space.find({ boostedUntil: { $ne: null, $lte: now } }).limit(500).lean();
  let n = 0;
  for (const r of ended) {
    if (!(await rooms.Space.updateOne({ _id: r._id, boostedUntil: r.boostedUntil }, { boostedUntil: null })).modifiedCount) continue;
    n += 1;
    emitTo(rooms.channel(r._id), 'boost:update', { id: String(r._id), boostedUntil: null });
    await notify({ user: r.owner, kind: 'boost', data: { event: 'boost_expired', route: `/rooms/${r._id}`, name: r.name } });
  }
  for (const slot of Object.values(LOOK_FIELD)) await rooms.Space.updateMany({ [`${slot}.expiresAt`]: { $ne: null, $lte: now } }, { [slot]: null });
  return n;
}

// A room look bought by its owner shows as "in use" in their items, and taking it off there clears it from the room.
const LOOKS = Object.values(LOOK_FIELD);
usedElsewhere.worn.push(async (_user, ids) => {
  const found = await rooms.Space.find({ status: 'active', $or: LOOKS.map((f) => ({ [`${f}.item`]: { $in: ids } })) }).select(LOOKS.join(' ')).lean();
  return found.flatMap((r) => LOOKS.filter((f) => r[f]?.item).map((f) => ({ item: r[f].item, scope: `room:${r._id}` })));
});
usedElsewhere.off.push(async (_user, id) => {
  const itemId = new mongoose.Types.ObjectId(String(id)); // a look keeps the id as an ObjectId, and a mixed field is not cast
  for (const f of LOOKS) {
    const ids = await rooms.Space.find({ [`${f}.item`]: itemId }).distinct('_id');
    if (!ids.length) continue;
    await rooms.Space.updateMany({ _id: { $in: ids } }, { [f]: null });
    for (const id of ids) emitTo(rooms.channel(id), 'room:update', { id: String(id) });
  }
});

// "… came in" and "… went out" stay in the room's history. The same person is written at most once a minute each way.
presenceSteps.push(async (roomId, userId, inside) => {
  if (await mongoose.model('User').exists({ _id: userId, botRole: 'member' })) return; // the room's own accounts come in quietly
  // Removed or banned: the room already says so in its own words.
  if (!inside && !await rooms.Member.exists({ space: roomId, user: userId, state: 'active' })) return;
  if (!await redis.set(`herenote:${roomId}:${userId}:${inside ? 1 : 0}`, '1', 'EX', 60, 'NX')) return;
  const room = await rooms.Space.findById(roomId).select('status lastSeq').lean();
  if (room?.status === 'active') await rooms.announce(room, null, inside ? 'here_in' : 'here_out', userId);
});

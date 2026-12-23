import mongoose from 'mongoose';
import { z } from 'zod';

const { Schema } = mongoose;
const oid = (ref) => ({ type: Schema.Types.ObjectId, ref, required: true });

/** What a user wears now. Rendering data is copied in, so showing people needs no extra lookups. */
const equippedSchema = new Schema({
  user: oid('User'),
  slot: { type: String, required: true },
  scope: { type: String, default: 'global' }, // or chat:<conversation id>
  item: oid('UserInventory'),
  product: oid('StoreProduct'),
  render: { type: Schema.Types.Mixed, default: {} },
  expiresAt: { type: Date, default: null },
}, { timestamps: true, collection: 'user_equipped_items', minimize: false });
equippedSchema.index({ user: 1, slot: 1, scope: 1 }, { unique: true });
equippedSchema.index({ item: 1 });
export const Equipped = mongoose.model('UserEquippedItem', equippedSchema);

const familySchema = new Schema({
  name: String, nameKey: { type: String, unique: true }, tag: String, about: { type: String, default: '' }, emblem: String, colors: [String], owner: oid('User'), joinMode: { type: String, enum: ['open', 'approval'], default: 'approval' },
  members: { type: Number, default: 0 }, maxMembers: Number, points: { type: Number, default: 0 }, week: { type: Number, default: 0 }, weekKey: String,
}, { timestamps: true, collection: 'families' });
familySchema.index({ weekKey: 1, week: -1 });
familySchema.index({ points: -1 });
export const Family = mongoose.model('Family', familySchema);

const userBadgeSchema = new Schema({
  user: oid('User'),
  badge: { type: Schema.Types.ObjectId, ref: 'Badge', required: true },
  scope: { type: String, default: 'global' }, // or room:<id>, group:<id>
  source: { type: String, enum: ['earned', 'purchased', 'assigned'], required: true },
  shown: { type: Boolean, default: true },
  by: { type: Schema.Types.ObjectId, default: null },
  expiresAt: { type: Date, default: null },
}, { timestamps: true, collection: 'user_badges' });
userBadgeSchema.index({ user: 1, badge: 1, scope: 1 }, { unique: true });
export const UserBadge = mongoose.model('UserBadge', userBadgeSchema);

const subscriptionSchema = new Schema({
  user: { ...oid('User'), unique: true },
  plan: oid('SubscriptionPlan'),
  tier: String, nameAr: String, nameEn: String,
  status: { type: String, enum: ['active', 'grace', 'expired'], default: 'active' },
  source: { type: String, enum: ['coins', 'google', 'apple', 'web', 'admin'], required: true },
  autoRenew: { type: Boolean, default: false },
  startedAt: Date,
  expiresAt: { type: Date, required: true, index: true },
  graceUntil: Date,
}, { timestamps: true, collection: 'subscriptions' });
export const Subscription = mongoose.model('Subscription', subscriptionSchema);

const statSchema = new Schema({
  user: { ...oid('User'), unique: true },
  c: { type: Schema.Types.Mixed, default: {} },
  points: { type: Number, default: 0 },
  day: String, // last active day, Africa/Cairo
  dayXp: { type: Number, default: 0 }, // counted points of that day, for the daily cap
  openDay: String, // last day the app was opened
}, { collection: 'user_stats', minimize: false });
export const UserStat = mongoose.model('UserStat', statSchema);

/** One family for each person. `points` and `week` are what this member brought. */
const familyMemberSchema = new Schema({
  family: { type: Schema.Types.ObjectId, ref: 'Family', required: true }, user: { ...oid('User'), unique: true }, role: { type: String, enum: ['owner', 'admin', 'member'], default: 'member' }, state: { type: String, enum: ['active', 'pending'], default: 'active' },
  points: { type: Number, default: 0 }, week: { type: Number, default: 0 }, weekKey: String,
}, { timestamps: true, collection: 'family_members' });
familyMemberSchema.index({ family: 1, state: 1, week: -1 });
export const FamilyMember = mongoose.model('FamilyMember', familyMemberSchema);

export const levelOf = (points) => Math.floor(Math.sqrt((points ?? 0) / 50)) + 1;
export const live = (now = new Date()) => ({ $or: [{ expiresAt: null }, { expiresAt: { $gt: now } }] });

export const BadgeView = z.object({ id: z.string(), nameAr: z.string(), nameEn: z.string(), icon: z.string(), imageUrl: z.string().nullable(), animationUrl: z.string().nullable(), color: z.string(), rarity: z.string(), emblem: z.string(), colors: z.array(z.string()) });
export const toBadge = (b) => ({ id: String(b._id), nameAr: b.nameAr, nameEn: b.nameEn, icon: b.icon, imageUrl: b.imageUrl || null, animationUrl: b.animationUrl || null, color: b.color, rarity: b.rarity, emblem: b.emblem ?? '', colors: b.colors ?? [] });

export const Appearance = z.object({
  items: z.record(z.string(), z.any()).describe('slot → render data of the equipped item'),
  badges: z.array(BadgeView), vip: z.string().nullable(), level: z.number(), family: z.object({ id: z.string(), tag: z.string(), emblem: z.string(), colors: z.array(z.string()) }).nullable(),
  mark: z.any().describe('the one thing shown beside the name: { type: pet|badge|status|family|vip, … } or null'),
});

/** What a person may show beside their name. Only one of them is shown. */
export const MARKS = ['auto', 'none', 'pet', 'status', 'family', 'vip'];
export const validMark = (v) => v == null || MARKS.includes(v) || /^badge:[a-f0-9]{24}$/.test(v);

/** The one sign beside a name: the person's own choice when they still have it, otherwise the first they have. */
function markOf(look, chosen) {
  const options = {
    pet: look.items.name_pet && { type: 'pet', ...look.items.name_pet },
    status: look.items.status_icon?.value && { type: 'status', value: look.items.status_icon.value },
    family: look.family && { type: 'family', family: look.family },
    vip: look.vip && { type: 'vip', tier: look.vip },
  };
  if (chosen === 'none') return null;
  if (chosen?.startsWith('badge:')) {
    const badge = look.badges.find((b) => b.id === chosen.slice(6));
    if (badge) return { type: 'badge', badge };
  } else if (chosen && options[chosen]) return options[chosen];
  return options.pet || (look.badges[0] && { type: 'badge', badge: look.badges[0] }) || options.status || options.family || options.vip || null;
}

/** user id → { items, badges, vip, level }. Expired things are simply not returned. */
export async function appearances(ids) {
  const now = new Date();
  const [items, badges, subs, stats, families, choices] = await Promise.all([
    Equipped.find({ user: { $in: ids }, scope: 'global', ...live(now) }).lean(),
    UserBadge.find({ user: { $in: ids }, scope: 'global', shown: true, ...live(now) }).populate('badge').sort({ _id: -1 }).lean(),
    Subscription.find({ user: { $in: ids }, status: { $ne: 'expired' }, graceUntil: { $gt: now } }).select('user tier').lean(),
    UserStat.find({ user: { $in: ids } }).select('user points').lean(),
    FamilyMember.find({ user: { $in: ids }, state: 'active' }).select('user family').populate({ path: 'family', select: 'tag emblem colors', model: 'Family' }).lean(),
    mongoose.model('User').find({ _id: { $in: ids }, nameMark: { $ne: null } }).select('nameMark').lean(),
  ]);
  const map = new Map(ids.map((i) => [String(i), { items: {}, badges: [], vip: null, level: 1, family: null }]));
  for (const e of items) map.get(String(e.user)).items[e.slot] = e.render ?? {};
  for (const b of badges) {
    const list = map.get(String(b.user)).badges;
    if (b.badge?.active && list.length < 5) list.push(toBadge(b.badge));
  }
  for (const s of subs) map.get(String(s.user)).vip = s.tier;
  for (const s of stats) map.get(String(s.user)).level = levelOf(s.points);
  for (const m of families) if (m.family) map.get(String(m.user)).family = { id: String(m.family._id), tag: m.family.tag, emblem: m.family.emblem, colors: m.family.colors };
  const chosen = new Map(choices.map((u) => [String(u._id), u.nameMark]));
  for (const [id, look] of map) look.mark = markOf(look, chosen.get(id));
  return map;
}

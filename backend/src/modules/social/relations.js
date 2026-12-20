import mongoose from 'mongoose';
import { pairKey, sameId } from '../../lib/infra.js';
import { PRIVACY_DEFAULTS } from '../users/user.model.js';

const { Schema } = mongoose;
const user = { type: Schema.Types.ObjectId, ref: 'User', required: true };

/** One document per pair, whoever asked first: duplicates are impossible by index. */
const friendshipSchema = new Schema({
  pair: { type: String, required: true, unique: true },
  users: { type: [user], required: true },
  requester: user,
  status: { type: String, enum: ['pending', 'accepted'], default: 'pending' },
  acceptedAt: { type: Date, default: null },
}, { timestamps: true, collection: 'friendships' });
friendshipSchema.index({ users: 1, status: 1, _id: -1 });
export const Friendship = mongoose.model('Friendship', friendshipSchema);

const followSchema = new Schema({ follower: user, followee: user }, { timestamps: true, collection: 'follows' });
followSchema.index({ follower: 1, followee: 1 }, { unique: true });
followSchema.index({ followee: 1, _id: -1 });
followSchema.index({ follower: 1, _id: -1 });
export const Follow = mongoose.model('Follow', followSchema);

const blockSchema = new Schema({ blocker: user, blocked: user }, { timestamps: true, collection: 'blocks' });
blockSchema.index({ blocker: 1, blocked: 1 }, { unique: true });
blockSchema.index({ blocked: 1 });
export const Block = mongoose.model('Block', blockSchema);

/** "Hide their messages": lighter than a block. It changes what I see in rooms and groups, and nothing else. */
const hiddenSchema = new Schema({ owner: user, target: user }, { timestamps: true, collection: 'hidden_people' });
hiddenSchema.index({ owner: 1, target: 1 }, { unique: true });
export const Hidden = mongoose.model('HiddenPerson', hiddenSchema);

/** Whose messages this viewer does not want to see in rooms and groups. */
export async function unseenIds(viewer) {
  const [blocked, hidden] = await Promise.all([Block.find({ blocker: viewer }).distinct('blocked'), Hidden.find({ owner: viewer }).distinct('target')]);
  return { blocked, hidden, all: [...blocked, ...hidden] };
}

export const otherOf = (users, me) => users.find((u) => !sameId(u, me));

/** viewer ↔ each id: { self, friend, blockedByMe, blockedMe, request: 'sent'|'received'|null, following, followsMe } */
export async function relationsFor(viewer, ids) {
  const me = String(viewer);
  const list = ids.map(String);
  const [friendships, blocks, follows] = await Promise.all([
    Friendship.find({ pair: { $in: list.map((i) => pairKey(me, i)) } }).lean(),
    Block.find({ $or: [{ blocker: me, blocked: { $in: list } }, { blocked: me, blocker: { $in: list } }] }).lean(),
    Follow.find({ $or: [{ follower: me, followee: { $in: list } }, { followee: me, follower: { $in: list } }] }).lean(),
  ]);
  const map = new Map(list.map((i) => [i, { self: i === me, friend: false, blockedByMe: false, blockedMe: false, request: null, following: false, followsMe: false }]));
  for (const f of friendships) {
    const rel = map.get(String(otherOf(f.users, me)));
    if (!rel) continue;
    if (f.status === 'accepted') rel.friend = true;
    else rel.request = sameId(f.requester, me) ? 'sent' : 'received';
  }
  for (const b of blocks) {
    if (sameId(b.blocker, me)) map.get(String(b.blocked)).blockedByMe = true;
    else map.get(String(b.blocker)).blockedMe = true;
  }
  for (const f of follows) {
    if (sameId(f.follower, me)) map.get(String(f.followee)).following = true;
    else map.get(String(f.follower)).followsMe = true;
  }
  return map;
}

export const relationTo = async (viewer, id) => (await relationsFor(viewer, [id])).get(String(id));

/** The single place that decides whether `owner` lets this relation see or do `field`. */
export function allows(owner, field, rel) {
  if (rel.self) return true;
  if (rel.blockedByMe || rel.blockedMe || owner.status === 'deleted') return false;
  const rule = owner.privacy?.[field] ?? PRIVACY_DEFAULTS[field];
  return rule === 'everyone' || (rule === 'friends' && rel.friend);
}

/** Everyone hidden from the viewer, in either direction. */
export async function blockedIds(viewer) {
  const rows = await Block.find({ $or: [{ blocker: viewer }, { blocked: viewer }] }).lean();
  return rows.map((b) => (sameId(b.blocker, viewer) ? b.blocked : b.blocker));
}

export async function friendIds(userId) {
  const rows = await Friendship.find({ users: userId, status: 'accepted' }).select('users').lean();
  return rows.map((f) => otherOf(f.users, userId));
}

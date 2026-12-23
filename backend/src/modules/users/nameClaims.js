import mongoose from 'mongoose';
import { AppError } from '../../config/errors.js';
import { isDuplicate, redis } from '../../lib/infra.js';
import { nameKey } from '../../lib/names.js';
import { getSettings } from '../settings/settings.js';
import { User } from './user.model.js';

/**
 * One owner for every name. A username and a display name share the same space: the key of
 * "Ali.2" and of "علي 2" never collide with each other, but "ali2" and "Ali 2" are one name and
 * belong to whoever took it first. The key itself is the _id, so two people can never hold it.
 */
const claimSchema = new mongoose.Schema({ _id: String, user: { type: mongoose.Schema.Types.ObjectId, index: true } }, { timestamps: true, collection: 'name_claims' });
export const NameClaim = mongoose.model('NameClaim', claimSchema);

export const keysOf = (u) => [...new Set([nameKey(u.username ?? ''), nameKey(u.displayName ?? '')].filter(Boolean))];
const unique = async () => (await getSettings()).registration.uniqueNames;

/** Is the name free for this person (or already theirs)? */
export async function nameFree(text, userId) {
  if (!await unique()) return true;
  const key = nameKey(text);
  const c = key && await NameClaim.findById(key).lean();
  return !c || String(c.user) === String(userId);
}

/** Takes the names, or throws with the error of the first one that is someone else's. */
export async function claimNames(userId, names) {
  if (!await unique()) return;
  for (const [text, error] of names) {
    const key = nameKey(text);
    if (!key) continue;
    try {
      await NameClaim.create({ _id: key, user: userId });
    } catch (err) {
      if (!isDuplicate(err)) throw err;
      const c = await NameClaim.findById(key).lean();
      if (String(c?.user) !== String(userId)) throw new AppError(error);
    }
  }
}

/** Gives back the names this person no longer uses. */
export async function releaseNames(userId) {
  const u = await User.findById(userId).select('username displayName status').lean();
  const keep = u && u.status !== 'deleted' ? keysOf(u) : [];
  await NameClaim.deleteMany({ user: userId, _id: { $nin: keep } });
}

/** Names that were there before this rule: the older account keeps a shared name. Runs once. */
export async function claimExistingNames() {
  if (!await redis.set('names:claimed:v1', '1', 'NX')) return 0;
  let n = 0;
  for await (const u of User.find({ status: { $ne: 'deleted' } }).select('username displayName').sort({ _id: 1 }).lean().cursor()) {
    for (const key of keysOf(u)) {
      try { await NameClaim.create({ _id: key, user: u._id }); n += 1; } catch (err) { if (!isDuplicate(err)) throw err; }
    }
  }
  return n;
}

/**
 * Names saved before the cleaning rule may still carry invisible characters, which some phones draw as an
 * empty box. They are cleaned once; what shows stays the same, and the name's key does not change.
 */
export async function cleanHiddenInNames() {
  const { User } = await import('./user.model.js');
  const { cleanName, hasHidden } = await import('../../lib/names.js');
  // The database reads the characters themselves, not \u escapes.
  const hidden = new RegExp(`[${'\u00AD\u115F\u1160\u200B\u200E\u200F\u3164\uFEFF\uFFA0'}${'\u202A'}-${'\u202E'}${'\u2060'}-${'\u2069'}]`);
  let n = 0;
  for await (const u of User.find({ displayName: { $regex: hidden } }).select('displayName').lean().cursor()) {
    if (!hasHidden(u.displayName)) continue;
    const name = cleanName(u.displayName);
    if (name && name !== u.displayName) { await User.updateOne({ _id: u._id }, { displayName: name }); n += 1; }
  }
  return n;
}

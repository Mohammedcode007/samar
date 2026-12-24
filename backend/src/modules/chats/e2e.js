import crypto from 'node:crypto';
import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, id, OK, ok } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { logger } from '../../lib/infra.js';
import { getSettings } from '../settings/settings.js';
import { releaseMedia } from '../media/media.service.js';
import { Message } from './chat.models.js';

/*
 * Private chats between two people are encrypted on the phones. The server only carries what it
 * cannot read, keeps it for a limited time, and keeps nothing it would need to read it:
 *
 *  - every phone makes an X25519 key; only the public half comes here (one current key per account,
 *    the older ones kept so old messages can still be opened);
 *  - a message is AES-256-GCM with a fresh key, and that key is wrapped once for the other person
 *    and once for the sender (X25519 with a one-time key and with the sender's own key, then HKDF);
 *  - a backup is encrypted on the phone with a key made from a password the server never sees.
 */

const { Schema } = mongoose;
const b64 = /^[A-Za-z0-9_-]+$/;
const b64len = (bytes) => Math.ceil((bytes * 4) / 3);
const fixed = (bytes) => z.string().regex(b64).length(b64len(bytes));
export const keyId = z.string().regex(b64).length(16);
export const idOfKey = (key) => crypto.createHash('sha256').update(Buffer.from(key, 'base64url')).digest('base64url').slice(0, 16);

/** What the server stores for an encrypted message: nothing in it can be read here. */
export const Sealed = z.strictObject({
  v: z.literal(1),
  s: keyId.describe("the sender's key"),
  e: fixed(32).describe('one-time public key'),
  n: fixed(12),
  c: z.string().regex(b64).min(22).max(120_000).describe('the message, encrypted'),
  to: z.array(z.strictObject({ k: keyId, n: fixed(12), w: fixed(48) })).min(1).max(4).describe('the message key, once per reader'),
});

const keysSchema = new Schema({
  user: { type: Schema.Types.ObjectId, required: true, unique: true },
  keys: { type: [new Schema({ id: String, key: String, at: Date }, { _id: false })], default: [] }, // newest last
}, { timestamps: true, collection: 'e2e_keys' });
export const E2eKeys = mongoose.model('E2eKeys', keysSchema);

const backupSchema = new Schema({
  user: { type: Schema.Types.ObjectId, required: true, unique: true },
  upload: { type: String, required: true },
  parts: { type: Number, required: true },
  bytes: { type: Number, required: true },
  sha256: { type: String, required: true },
}, { timestamps: true, collection: 'e2e_backups' });
export const E2eBackup = mongoose.model('E2eBackup', backupSchema);

const partSchema = new Schema({
  user: { type: Schema.Types.ObjectId, required: true },
  upload: { type: String, required: true },
  n: { type: Number, required: true },
  data: { type: Buffer, required: true },
  done: { type: Boolean, default: false },
}, { timestamps: true, collection: 'e2e_backup_parts' });
partSchema.index({ user: 1, upload: 1, n: 1 }, { unique: true });
// Pieces of an upload that never finished go after a day; those of the saved backup stay.
partSchema.index({ createdAt: 1 }, { expireAfterSeconds: 86400, partialFilterExpression: { done: false } });
const Part = mongoose.model('E2eBackupPart', partSchema);

/** When the 30-day rule started, so messages already there get the full time before they go. */
const KeepState = mongoose.model('ChatKeepState', new Schema({ _id: String, since: Date }, { collection: 'chat_keep_state' }));

export const PART_BYTES = 180 * 1024;

/** The key the other side must encrypt to, or null when that phone has not made one yet (an older version). */
export async function currentKey(userId) {
  const row = await E2eKeys.findOne({ user: userId }).lean();
  return row?.keys.at(-1) ?? null;
}

/** Throws unless the message is encrypted to the current keys of both sides. */
export async function assertSealed(sender, peerId, sealed) {
  const [mine, theirs] = await Promise.all([currentKey(sender._id), currentKey(peerId)]);
  if (!mine || mine.id !== sealed.s) throw new AppError('E2E_KEY_CHANGED', { userId: String(sender._id), keyId: mine?.id ?? null });
  if (!theirs) throw new AppError('E2E_NO_KEY');
  const readers = new Set(sealed.to.map((t) => t.k));
  if (!readers.has(theirs.id)) throw new AppError('E2E_KEY_CHANGED', { userId: String(peerId), keyId: theirs.id });
  if (!readers.has(mine.id)) throw new AppError('VALIDATION_ERROR', { issues: [{ path: 'sealed.to', message: 'encrypt to yourself too' }] });
}

/**
 * Evidence for a report: the reporter gives the message key, and the server opens the exact text the
 * sender stored. AES-GCM fails on any change, so a reporter cannot put words in the sender's mouth.
 */
export function openWithKey(sealed, key) {
  try {
    const k = Buffer.from(key, 'base64url');
    if (k.length !== 32) return null;
    const all = Buffer.from(sealed.c, 'base64url');
    const decipher = crypto.createDecipheriv('aes-256-gcm', k, Buffer.from(sealed.n, 'base64url'));
    decipher.setAAD(Buffer.from(`samar1|${sealed.s}`));
    decipher.setAuthTag(all.subarray(all.length - 16));
    const plain = Buffer.concat([decipher.update(all.subarray(0, all.length - 16)), decipher.final()]);
    return JSON.parse(plain.toString('utf8'));
  } catch {
    return null;
  }
}

/** Private messages older than the setting leave the server; the phones keep their own copies. No event is sent. */
export async function purgeOldPrivate(now = new Date()) {
  const { messages } = await getSettings();
  if (!messages.keepDays) return 0;
  let state = await KeepState.findById('private').lean();
  if (!state) state = await KeepState.findOneAndUpdate({ _id: 'private' }, { $setOnInsert: { since: now } }, { upsert: true, returnDocument: 'after' }).lean();
  const cutoff = new Date(+now - messages.keepDays * 864e5);
  if (state.since > cutoff) return 0; // still inside the first period after this was turned on
  let removed = 0;
  for (let round = 0; round < 20; round += 1) {
    const rows = await Message.find({ createdAt: { $lt: cutoff } }).select('media').limit(500).lean();
    if (!rows.length) break;
    const files = rows.map((r) => r.media).filter(Boolean);
    if (files.length) await releaseMedia(files);
    removed += (await Message.deleteMany({ _id: { $in: rows.map((r) => r._id) } })).deletedCount;
  }
  if (removed) logger.info({ removed }, 'old private messages left the server');
  return removed;
}

/** Account deletion: the keys and the backup go too. */
export async function forgetE2e(userId) {
  await Promise.all([E2eKeys.deleteOne({ user: userId }), E2eBackup.deleteOne({ user: userId }), Part.deleteMany({ user: userId })]);
}

const api = createApi('Encryption', '/api/v1/e2e');
export default api;

const KeyDto = z.object({ id: z.string(), key: z.string(), at: z.string() });

api.route({
  method: 'put', path: '/key', summary: "This phone's public key for private chats", limit: [20, 3600],
  description: 'Sent at every start. A new key means this phone cannot read messages made for the old one, unless a backup brought the old key back.',
  body: z.object({ key: fixed(32) }), response: z.object({ id: z.string(), changed: z.boolean() }),
  handler: async ({ user, body }) => {
    const kid = idOfKey(body.key);
    const row = await E2eKeys.findOne({ user: user._id }).lean();
    if (row?.keys.at(-1)?.id === kid) return { id: kid, changed: false };
    const keys = [...(row?.keys ?? []).filter((k) => k.id !== kid), { id: kid, key: body.key, at: new Date() }].slice(-10);
    await E2eKeys.updateOne({ user: user._id }, { $set: { keys } }, { upsert: true });
    return { id: kid, changed: Boolean(row?.keys.length) };
  },
});

api.route({
  method: 'get', path: '/keys/:userId', summary: "Someone's public keys, newest last", limit: [600, 3600],
  params: z.object({ userId: id }), response: z.object({ current: KeyDto.nullable(), keys: z.array(KeyDto) }),
  handler: async ({ params }) => {
    const row = await E2eKeys.findOne({ user: params.userId }).lean();
    const keys = (row?.keys ?? []).map((k) => ({ id: k.id, key: k.key, at: k.at.toISOString() }));
    return { current: keys.at(-1) ?? null, keys };
  },
});

const BackupDto = z.object({ upload: z.string(), parts: z.number(), bytes: z.number(), sha256: z.string(), at: z.string() });
const upload = z.string().regex(/^[A-Za-z0-9_-]{8,40}$/);

api.route({
  method: 'get', path: '/backup', summary: 'My encrypted backup, if there is one', response: BackupDto.nullable(),
  handler: async ({ user }) => {
    const b = await E2eBackup.findOne({ user: user._id }).lean();
    return b && { upload: b.upload, parts: b.parts, bytes: b.bytes, sha256: b.sha256, at: b.updatedAt.toISOString() };
  },
});

api.route({
  method: 'put', path: '/backup/parts/:n', summary: 'One piece of a new backup (180 KB at most)', limit: [400, 3600],
  params: z.object({ n: z.coerce.number().int().min(0).max(2000) }),
  body: z.object({ upload, data: z.string().regex(b64).max(b64len(PART_BYTES)) }), response: ok,
  handler: async ({ user, params, body }) => {
    const { e2e } = await getSettings();
    if (await E2eBackup.exists({ user: user._id, upload: body.upload })) throw new AppError('CONFLICT'); // a saved backup never changes
    if ((params.n + 1) * PART_BYTES > e2e.backupMb * 1024 * 1024 + PART_BYTES) throw new AppError('BACKUP_TOO_LARGE', { maxMb: e2e.backupMb });
    await Part.updateOne({ user: user._id, upload: body.upload, n: params.n }, { $set: { data: Buffer.from(body.data, 'base64url') } }, { upsert: true });
    return OK;
  },
});

api.route({
  method: 'post', path: '/backup/commit', summary: 'Make the uploaded pieces my backup; the old one is removed', limit: [30, 3600],
  body: z.object({ upload, parts: z.number().int().min(1).max(2000), sha256: z.string().regex(/^[a-f0-9]{64}$/) }), response: BackupDto,
  handler: async ({ user, body }) => {
    const parts = await Part.find({ user: user._id, upload: body.upload, n: { $lt: body.parts } }).sort({ n: 1 }).lean();
    if (parts.length !== body.parts) throw new AppError('VALIDATION_ERROR', { issues: [{ path: 'parts', message: `${parts.length} of ${body.parts} arrived` }] });
    const hash = crypto.createHash('sha256');
    let bytes = 0;
    for (const p of parts) {
      const data = Buffer.from(p.data.buffer ?? p.data);
      hash.update(data);
      bytes += data.length;
    }
    if (hash.digest('hex') !== body.sha256) throw new AppError('VALIDATION_ERROR', { issues: [{ path: 'sha256', message: 'the pieces do not match' }] });
    await Part.updateMany({ user: user._id, upload: body.upload }, { $set: { done: true } });
    await E2eBackup.updateOne({ user: user._id }, { $set: { upload: body.upload, parts: body.parts, bytes, sha256: body.sha256 } }, { upsert: true });
    // Pieces of the old backup and of uploads that never finished.
    await Part.deleteMany({ user: user._id, upload: { $ne: body.upload } });
    const b = await E2eBackup.findOne({ user: user._id }).lean();
    return { upload: b.upload, parts: b.parts, bytes: b.bytes, sha256: b.sha256, at: b.updatedAt.toISOString() };
  },
});

api.route({
  method: 'get', path: '/backup/parts/:n', summary: 'One piece of my backup', limit: [400, 3600],
  params: z.object({ n: z.coerce.number().int().min(0).max(2000) }), response: z.object({ data: z.string() }),
  handler: async ({ user, params }) => {
    const b = await E2eBackup.findOne({ user: user._id }).lean();
    const p = b && await Part.findOne({ user: user._id, upload: b.upload, n: params.n }).lean();
    if (!p) throw new AppError('NOT_FOUND');
    return { data: Buffer.from(p.data.buffer ?? p.data).toString('base64url') };
  },
});

api.route({
  method: 'delete', path: '/backup', summary: 'Delete my backup from the server', response: ok,
  handler: async ({ user }) => {
    await Promise.all([E2eBackup.deleteOne({ user: user._id }), Part.deleteMany({ user: user._id })]);
    return OK;
  },
});

import dns from 'node:dns/promises';
import net from 'node:net';
import https from 'node:https';
import crypto from 'node:crypto';
import mongoose from 'mongoose';
import { z } from 'zod';
import { createApi, id, OK, ok } from '../../lib/http.js';
import { AppError } from '../../config/errors.js';
import { env } from '../../config/env.js';
import { logger, redis } from '../../lib/infra.js';
import { User } from '../users/user.model.js';
import { SendInput } from '../chats/chat.dto.js';
import * as chat from '../chats/chat.service.js';
import { rooms } from '../spaces/rooms.js';
import { groups } from '../spaces/groups.js';

// ---------- Link previews ----------
const blocked = new net.BlockList();
for (const [a, n] of [['0.0.0.0', 8], ['10.0.0.0', 8], ['100.64.0.0', 10], ['127.0.0.0', 8], ['169.254.0.0', 16], ['172.16.0.0', 12], ['192.0.0.0', 24], ['192.168.0.0', 16], ['198.18.0.0', 15], ['224.0.0.0', 4], ['240.0.0.0', 4]]) blocked.addSubnet(a, n);
for (const [a, n] of [['::', 128], ['::1', 128], ['64:ff9b::', 96], ['fc00::', 7], ['fe80::', 10], ['ff00::', 8], ['2002::', 16]]) blocked.addSubnet(a, n, 'ipv6');
export const isPublicIp = (ip) => {
  const mapped = /^::ffff:(\d+\.\d+\.\d+\.\d+)$/i.exec(ip)?.[1];
  const value = mapped ?? ip;
  return net.isIP(value) !== 0 && !/^::ffff:/i.test(value) && !blocked.check(value, net.isIPv6(value) ? 'ipv6' : 'ipv4');
};
/**
 * Reads the top of a public web page. The address is resolved once, checked, and then used for the connection
 * itself, so a name cannot point to our own network between the check and the request.
 */
async function readPage(raw, hops = 3) {
  const url = new URL(raw);
  if (url.protocol !== 'https:' || url.username || (url.port && url.port !== '443')) throw new AppError('LINK_UNAVAILABLE');
  const { address, family } = await dns.lookup(url.hostname.replace(/^\[|\]$/g, ''));
  if (!isPublicIp(address)) throw new AppError('LINK_UNAVAILABLE');
  const { status, location, type, body } = await new Promise((resolve, reject) => {
    const req = https.get(url, { timeout: 5000, headers: { 'User-Agent': 'SamarPreview/1.0', Accept: 'text/html' }, lookup: (_h, o, cb) => (o.all ? cb(null, [{ address, family }]) : cb(null, address, family)) }, (res) => {
      const out = { status: res.statusCode, location: res.headers.location, type: res.headers['content-type'] ?? '' };
      const chunks = []; let size = 0;
      const done = () => resolve({ ...out, body: Buffer.concat(chunks).toString('utf8') });
      res.on('data', (c) => { chunks.push(c); size += c.length; if (size > 300_000) { done(); req.destroy(); } });
      res.on('end', done); res.on('error', reject);
    });
    req.on('timeout', () => req.destroy(new Error('timeout'))); req.on('error', reject);
    setTimeout(() => req.destroy(new Error('timeout')), 8000).unref();
  });
  if (status >= 300 && status < 400 && location && hops) return readPage(new URL(location, url).href, hops - 1);
  if (status !== 200 || !type.includes('html')) throw new AppError('LINK_UNAVAILABLE');
  return { url: url.href, body };
}
const decode = (s) => s.replace(/&(amp|lt|gt|quot|#39|#x27);/g, (_, e) => ({ amp: '&', lt: '<', gt: '>', quot: '"', '#39': "'", '#x27': "'" })[e]).replace(/\s+/g, ' ').trim();
export function parsePreview(html, base) {
  const meta = {};
  for (const [tag] of html.matchAll(/<meta\s[^>]{1,2000}>/gi)) {
    const key = /(?:property|name)\s*=\s*["']([^"']+)["']/i.exec(tag)?.[1]?.toLowerCase();
    const value = /content\s*=\s*(?:"([^"]*)"|'([^']*)')/i.exec(tag);
    if (key && value && !meta[key]) meta[key] = decode(value[1] ?? value[2]);
  }
  const title = meta['og:title'] || decode(/<title[^>]*>([^<]{1,500})/i.exec(html)?.[1] ?? '');
  if (!title) return null;
  let image = null;
  try { const u = new URL(meta['og:image'], base); if (u.protocol === 'https:') image = u.href; } catch { /* no image */ }
  return { url: base, title: title.slice(0, 200), description: (meta['og:description'] || meta.description || '').slice(0, 300), imageUrl: image, site: (meta['og:site_name'] || new URL(base).hostname).slice(0, 80) };
}

const links = createApi('Links and translation', '/api/v1/tools');
export default links;
const Preview = z.object({ url: z.string(), title: z.string(), description: z.string(), imageUrl: z.string().nullable(), site: z.string() });
links.route({
  method: 'get', path: '/link-preview', summary: 'Title and picture of a public web page', limit: [60, 60], query: z.object({ url: z.url({ protocol: /^https$/ }).max(2000) }), response: Preview,
  handler: async ({ query }) => {
    const key = `preview:${crypto.createHash('sha256').update(query.url).digest('hex')}`;
    const saved = await redis.get(key);
    if (saved === '-') throw new AppError('LINK_UNAVAILABLE');
    if (saved) return JSON.parse(saved);
    let result = null;
    try { const p = await readPage(query.url); result = parsePreview(p.body, p.url); } catch (err) { if (!(err instanceof AppError)) logger.debug({ err: err.message }, 'preview failed'); }
    await redis.set(key, result ? JSON.stringify(result) : '-', 'EX', result ? 86400 : 600);
    if (!result) throw new AppError('LINK_UNAVAILABLE');
    return result;
  },
});
links.route({
  method: 'post', path: '/translate', summary: 'Translate a text', description: 'The text goes to the translation service set in TRANSLATE_URL, only when a person asks for it.', limit: [30, 60], body: z.object({ text: z.string().trim().min(1).max(4000), to: z.enum(['ar', 'en']) }), response: z.object({ text: z.string() }),
  handler: async ({ body }) => {
    if (!env.TRANSLATE_URL) throw new AppError('TRANSLATE_NOT_CONFIGURED');
    const res = await fetch(`${env.TRANSLATE_URL.replace(/\/$/, '')}/translate`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, signal: AbortSignal.timeout(10_000), body: JSON.stringify({ q: body.text, source: 'auto', target: body.to, format: 'text', api_key: env.TRANSLATE_API_KEY }) });
    if (!res.ok) throw new AppError('INTERNAL_ERROR');
    return { text: (await res.json()).translatedText };
  },
});

// ---------- Scheduled messages ----------
const schema = new mongoose.Schema({ user: { type: mongoose.Schema.Types.ObjectId, required: true }, place: { kind: String, id: mongoose.Schema.Types.ObjectId }, payload: mongoose.Schema.Types.Mixed, sendAt: Date, status: { type: String, enum: ['waiting', 'sending', 'sent', 'failed'], default: 'waiting' }, error: String }, { timestamps: true, collection: 'scheduled_messages' });
schema.index({ status: 1, sendAt: 1 });
schema.index({ user: 1, status: 1, sendAt: 1 });
export const Scheduled = mongoose.model('ScheduledMessage', schema);
const senders = { chat: (u, where, m) => chat.sendMessage(u, where, m), room: (u, where, m) => rooms.send(u, where, m), group: (u, where, m) => groups.send(u, where, m) };
const enter = { chat: (u, where) => chat.getConversation(u._id, where), room: (u, where) => rooms.enter(u._id, where), group: (u, where) => groups.enter(u._id, where) };

const api = createApi('Scheduled messages', '/api/v1/scheduled');
export { api as scheduled };
const Dto = z.object({ id: z.string(), place: z.object({ kind: z.string(), id: z.string() }), text: z.string(), sendAt: z.string(), status: z.string(), error: z.string().nullable() });
const toDto = (s) => ({ id: s._id, place: { kind: s.place.kind, id: s.place.id }, text: s.payload.text, sendAt: s.sendAt, status: s.status, error: s.error ?? null });
api.route({ method: 'get', path: '/', summary: 'My scheduled messages', response: z.array(Dto), handler: async ({ user }) => (await Scheduled.find({ user: user._id, status: { $in: ['waiting', 'failed'] } }).sort({ sendAt: 1 }).limit(100).lean()).map(toDto) });
api.route({
  method: 'post', path: '/', summary: 'Send a text later', status: 201, body: z.object({ place: z.object({ kind: z.enum(['chat', 'room', 'group']), id }), text: z.string().trim().min(1).max(4000), sendAt: z.iso.datetime() }), response: Dto,
  handler: async ({ user, body }) => {
    const wait = new Date(body.sendAt) - Date.now();
    if (wait < 30_000 || wait > 366 * 864e5) throw new AppError('VALIDATION_ERROR', { issues: [{ path: 'sendAt', message: 'between 30 seconds and one year from now' }] });
    await enter[body.place.kind](user, body.place.id);
    if (await Scheduled.countDocuments({ user: user._id, status: 'waiting' }) >= 50) throw new AppError('LIMIT_REACHED');
    return toDto(await Scheduled.create({ user: user._id, place: body.place, sendAt: body.sendAt, payload: { type: 'text', text: body.text, clientId: `later-${crypto.randomUUID()}` } }));
  },
});
api.route({ method: 'delete', path: '/:id', summary: 'Cancel a scheduled message', params: z.object({ id }), response: ok, handler: async ({ user, params }) => { if (!(await Scheduled.deleteOne({ _id: params.id, user: user._id, status: { $in: ['waiting', 'failed'] } })).deletedCount) throw new AppError('NOT_FOUND'); return OK; } });

/** All the rules are checked again at sending time. The fixed clientId makes a repeated run harmless. */
export async function sendScheduled(now = new Date()) {
  let n = 0;
  for (;;) {
    const job = await Scheduled.findOneAndUpdate({ $or: [{ status: 'waiting', sendAt: { $lte: now } }, { status: 'sending', updatedAt: { $lt: new Date(now - 120_000) } }] }, { status: 'sending' }, { sort: { sendAt: 1 } }).lean();
    if (!job) return n;
    try {
      const user = await User.findOne({ _id: job.user, status: 'active' }).lean();
      if (!user) throw new AppError('USER_NOT_FOUND');
      const input = job.place.kind === 'chat' ? SendInput.parse(job.payload) : rooms.SendInput.parse(job.payload);
      await senders[job.place.kind](user, job.place.id, input);
      await Scheduled.updateOne({ _id: job._id }, { status: 'sent' });
      n += 1;
    } catch (err) {
      if (!(err instanceof AppError)) logger.error({ err }, 'scheduled message failed');
      await Scheduled.updateOne({ _id: job._id }, { status: 'failed', error: err.code ?? 'INTERNAL_ERROR' });
    }
  }
}

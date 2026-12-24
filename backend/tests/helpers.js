import crypto from 'node:crypto';
import http from 'node:http';
import mongoose from 'mongoose';
import request from 'supertest';
import { io as connect } from 'socket.io-client';
import { createApp } from '../src/app.js';
import { connectDb, redis } from '../src/lib/infra.js';
import { attachRealtime } from '../src/realtime/index.js';
import { clearSettingsCache, updateSettings } from '../src/modules/settings/settings.js';
import { createAdmin } from '../src/modules/admin/admin.service.js';

let server;
let closeRealtime;
let ipCounter = 0;
const sockets = new Set();

export async function start() {
  await connectDb();
  server = http.createServer(createApp());
  closeRealtime = await attachRealtime(server);
  await new Promise((r) => { server.listen(0, r); });
}
export async function reset() {
  for (const s of sockets) s.disconnect();
  sockets.clear();
  await Promise.all(Object.values(mongoose.connection.collections).map((c) => c.deleteMany({})));
  await redis.flushdb();
  clearSettingsCache();
  // Most tests post several times in a row; the wait between posts has its own test (v77).
  await updateSettings({ tweets: { cooldownMinutes: 0 } });
}
export async function stop() {
  for (const s of sockets) s.disconnect();
  await closeRealtime();
  await mongoose.disconnect();
  redis.disconnect();
}

/** A plain request to the server, outside /api/v1. */
export const raw = (path) => request(server).get(path);

/** Calls the API; resolves { status, body, data, error }. */
export async function call(method, path, { token, body, ip, lang, query } = {}) {
  const req = request(server)[method](`/api/v1${path}`).set('X-Forwarded-For', ip ?? `10.0.0.${(ipCounter += 1) % 250}`);
  if (token) req.set('Authorization', `Bearer ${token}`);
  if (lang) req.set('Accept-Language', lang);
  if (query) req.query(query);
  const res = await (body === undefined ? req : req.send(body));
  return { status: res.status, body: res.body, data: res.body.data, error: res.body.error, headers: res.headers };
}

export function newDevice() {
  const { publicKey, privateKey } = crypto.generateKeyPairSync('ed25519');
  return {
    info: { publicKey: publicKey.export({ format: 'jwk' }).x, platform: 'android', name: 'Test phone' },
    sign: (message) => crypto.sign(null, Buffer.from(message), privateKey).toString('base64url'),
  };
}

export const PASSWORD = 'samar-test-pass';
export const account = (extra = {}) => ({ username: `t${crypto.randomBytes(6).toString('hex')}`, password: PASSWORD, device: newDevice().info, ...extra });

let people = 0;
/** Every person has a name of their own, as the app requires; the default adds a number. */
export async function newUser(displayName = `محمد ${people += 1}`, extra = {}) {
  const device = newDevice();
  const res = await call('post', '/auth/register', { body: account({ displayName, device: device.info, ...extra }) });
  if (res.status !== 201) throw new Error(JSON.stringify(res.body));
  const { user, tokens } = res.data;
  const as = (method, path, body, extra) => call(method, path, { token: tokens.accessToken, body, ...extra });
  return { ...user, device, tokens, token: tokens.accessToken, as };
}

export async function befriend(a, b) {
  await a.as('post', `/social/friends/${b.id}`);
  await b.as('post', `/social/friends/${a.id}/accept`);
}

export const openChat = async (a, b) => (await a.as('post', '/chats', { userId: b.id })).data;
export const text = (value, extra = {}) => ({ clientId: crypto.randomUUID(), type: 'text', text: value, ...extra });

export async function newAdmin(role = 'superadmin') {
  const email = `${role}-${crypto.randomUUID().slice(0, 8)}@test.dev`;
  const password = 'correct-horse-battery';
  const admin = await createAdmin({ email, password, role, name: role });
  const { data } = await call('post', '/admin/login', { body: { email, password } });
  return { id: String(admin._id), email, password, token: data.token, as: (m, p, body, extra) => call(m, p, { token: data.token, body, ...extra }) };
}

/** A connected socket with promise helpers. `next` also sees events that already arrived. */
export function openSocket(token) {
  const { port } = server.address();
  const socket = connect(`http://127.0.0.1:${port}`, { auth: { token }, transports: ['websocket'], reconnection: false, forceNew: true });
  sockets.add(socket);
  const seen = [];
  const waiting = [];
  socket.onAny((event, payload) => {
    const i = waiting.findIndex((w) => w.event === event && w.match(payload));
    if (i >= 0) waiting.splice(i, 1)[0].resolve(payload);
    else seen.push({ event, payload });
  });
  const next = (event, match = () => true, ms = 3000) => {
    const i = seen.findIndex((s) => s.event === event && match(s.payload));
    if (i >= 0) return Promise.resolve(seen.splice(i, 1)[0].payload);
    return new Promise((resolve, reject) => {
      const t = setTimeout(() => reject(new Error(`no ${event}`)), ms);
      waiting.push({ event, match, resolve: (p) => { clearTimeout(t); resolve(p); } });
    });
  };
  return {
    socket, next,
    ask: (event, payload) => socket.timeout(5000).emitWithAck(event, payload),
    silent: async (event, ms = 300) => { await new Promise((r) => { setTimeout(r, ms); }); return !seen.some((s) => s.event === event); },
    ready: () => new Promise((resolve, reject) => { socket.once('connect_error', reject); next('ready').then(resolve, reject); }),
    closed: () => (socket.disconnected && !socket.active ? Promise.resolve() : new Promise((r) => { socket.once('disconnect', r); })),
  };
}
export { updateSettings };

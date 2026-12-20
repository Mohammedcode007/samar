import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { AuditLog } from '../src/modules/admin/admin.service.js';
import { can } from '../src/modules/auth/auth.models.js';
import { registry } from '../src/lib/http.js';
import { buildOpenapi } from '../src/lib/openapi.js';
import { call, newAdmin, newUser, openChat, openSocket, reset, start, stop, text } from './helpers.js';

beforeAll(start);
beforeEach(reset);
afterAll(stop);
const why = { reason: 'اختبار' };

describe('admin access', () => {
  it('refuses a wrong password and slows guessing', async () => {
    const admin = await newAdmin();
    const tryLogin = (password) => call('post', '/admin/login', { body: { email: admin.email, password } });
    for (let i = 0; i < 9; i += 1) expect((await tryLogin('wrong')).status).toBe(401);
    expect((await tryLogin(admin.password)).status).toBe(429);
  });
  it('every admin route refuses users, strangers, and roles without the permission', async () => {
    const user = await newUser();
    const finance = await newAdmin('finance');
    const admins = registry.filter((r) => r.auth === 'admin');
    expect(admins.length).toBeGreaterThan(15);
    for (const r of admins) {
      const path = r.fullPath.replace('/api/v1', '').replace(/:\w+/g, 'a'.repeat(24));
      expect([path, (await call(r.method, path)).status]).toEqual([path, 401]);
      expect([path, (await user.as(r.method, path)).status]).toEqual([path, 403]);
      if (r.permission && !can({ role: 'finance' }, r.permission)) expect([path, (await finance.as(r.method, path)).status]).toEqual([path, 403]);
    }
  });
  it('every user route refuses strangers', async () => {
    for (const r of registry.filter((x) => x.auth === 'user')) {
      const path = r.fullPath.replace('/api/v1', '').replace(/:\w+/g, 'a'.repeat(24));
      expect([path, (await call(r.method, path)).status]).toEqual([path, 401]);
    }
  });
});

describe('moderation', () => {
  it('a ban ends live sockets and requests at once, and is audited', async () => {
    const admin = await newAdmin('moderator');
    const u = await newUser();
    const s = openSocket(u.token); await s.ready();
    const res = await admin.as('post', `/admin/users/${u.id}/status`, { status: 'banned', ...why });
    expect(res.data.status).toBe('banned');
    await s.closed();
    expect((await u.as('get', '/users/me')).error).toMatchObject({ code: 'ACCOUNT_BANNED', details: { reason: 'اختبار' } });
    expect((await admin.as('get', `/admin/users/${u.id}`)).data.history[0]).toMatchObject({ action: 'user.ban', before: { status: 'active' }, after: { status: 'banned' }, reason: 'اختبار' });
    await admin.as('post', `/admin/users/${u.id}/status`, { status: 'active', ...why });
    expect((await u.as('get', '/users/me')).status).toBe(200);
  });
  it('a suspension ends by itself', async () => {
    const admin = await newAdmin(); const u = await newUser();
    const suspend = (ms) => admin.as('post', `/admin/users/${u.id}/status`, { status: 'suspended', until: new Date(Date.now() + ms).toISOString(), ...why });
    await suspend(60_000);
    expect((await u.as('get', '/users/me')).error.code).toBe('ACCOUNT_SUSPENDED');
    await suspend(-1);
    expect((await u.as('get', '/users/me')).status).toBe(200);
  });
  it('a messaging restriction blocks sending only', async () => {
    const admin = await newAdmin(); const [u, v] = [await newUser('uu'), await newUser('vv')];
    const chat = await openChat(u, v);
    await admin.as('post', `/admin/users/${u.id}/restrict`, { until: new Date(Date.now() + 6e4).toISOString(), ...why });
    expect((await u.as('post', `/chats/${chat.id}/messages`, text('hi'))).error.code).toBe('MESSAGING_RESTRICTED');
    expect((await u.as('get', '/chats')).status).toBe(200);
  });
  it('a reported message keeps its evidence after the sender deletes it', async () => {
    const admin = await newAdmin(); const [u, v] = [await newUser('uu'), await newUser('vv')];
    const chat = await openChat(u, v);
    const { data: m } = await u.as('post', `/chats/${chat.id}/messages`, text('كلام سيئ'));
    const report = () => v.as('post', '/reports', { targetType: 'message', targetId: m.id, reason: 'harassment' });
    expect((await report()).status).toBe(201);
    expect((await report()).status).toBe(409);
    await u.as('post', `/chats/${chat.id}/messages/delete`, { messageIds: [m.id], scope: 'everyone' });
    const [item] = (await admin.as('get', '/admin/reports')).data.items;
    expect(item).toMatchObject({ snapshot: { text: 'كلام سيئ' }, reported: { displayName: 'uu' }, reporter: { displayName: 'vv' } });
    const resolve = () => admin.as('post', `/admin/reports/${item.id}/resolve`, { status: 'actioned', note: 'تم' });
    expect((await resolve()).status).toBe(200);
    expect((await resolve()).status).toBe(409);
  });
});

describe('settings, audit, stats', () => {
  it('changes apply to the app and are recorded', async () => {
    const admin = await newAdmin(); const u = await newUser();
    expect((await admin.as('patch', '/admin/settings', { registration: { nameMax: 12 } })).data.registration).toMatchObject({ nameMax: 12, nameMin: 2 });
    expect((await call('get', '/config')).data.registration.nameMax).toBe(12);
    expect((await admin.as('patch', '/admin/settings', { registration: { nameMax: 9999 } })).status).toBe(400);
    expect((await admin.as('patch', '/admin/settings', { wallet: {} })).status).toBe(400);
    await admin.as('patch', '/admin/settings', { app: { maintenance: true } });
    expect((await u.as('get', '/users/me')).status).toBe(503);
    expect((await admin.as('get', '/admin/settings')).status).toBe(200); // the dashboard must stay usable
    const log = (await admin.as('get', '/admin/audit', undefined, { query: { action: 'settings' } })).data.items;
    expect(log[1]).toMatchObject({ before: { registration: { nameMax: 30 } }, after: { registration: { nameMax: 12 } } });
  });
  it('the audit log cannot be changed through the models', async () => {
    await newAdmin();
    await expect(AuditLog.deleteMany({})).rejects.toThrow('append-only');
    await expect(AuditLog.updateOne({}, { action: 'x' })).rejects.toThrow('append-only');
  });
  it('totals come from real data', async () => {
    const admin = await newAdmin(); const [u, v] = [await newUser('uu'), await newUser('vv')];
    const chat = await openChat(u, v);
    await u.as('post', `/chats/${chat.id}/messages`, text('hi'));
    const s = openSocket(u.token); await s.ready();
    const { data } = await admin.as('get', '/admin/stats');
    expect(data.totals).toMatchObject({ users: 2, online: 1, privateMessages: 1, conversations: 1 });
    expect(data.series).toHaveLength(30);
    expect(data.series.at(-1)).toMatchObject({ users: 2, messages: 1 });
  });
  it('an owner manages the team but cannot lock themselves out', async () => {
    const owner = await newAdmin();
    const { data } = await owner.as('post', '/admin/team', { email: 'Mod@x.com', name: 'Mod', password: 'long-password-1', role: 'moderator' });
    expect(data).toMatchObject({ email: 'mod@x.com', role: 'moderator' });
    expect((await owner.as('patch', `/admin/team/${owner.id}`, { active: false })).status).toBe(422);
    const { data: login } = await call('post', '/admin/login', { body: { email: 'mod@x.com', password: 'long-password-1' } });
    await owner.as('patch', `/admin/team/${data.id}`, { active: false });
    expect((await call('get', '/admin/me', { token: login.token })).status).toBe(401);
  });
});

it('documents every endpoint', () => {
  const spec = buildOpenapi('http://x');
  expect(Object.values(spec.paths).flatMap((p) => Object.keys(p))).toHaveLength(registry.length);
  for (const path of Object.values(spec.paths)) for (const op of Object.values(path)) expect(op.summary).toBeTruthy();
});

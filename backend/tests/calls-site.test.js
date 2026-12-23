import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import request from 'supertest';
import { befriend, newAdmin, newUser, reset, start, stop, updateSettings } from './helpers.js';

const log = console.log; console.log = () => {};
let app;
beforeAll(async () => {
  await start();
  const { env } = await import('../src/config/env.js');
  Object.assign(env, { LIVEKIT_URL: 'wss://lk.test', LIVEKIT_API_KEY: 'key', LIVEKIT_API_SECRET: 'secret-secret-secret-secret-secret' });
  app = (await import('../src/app.js')).createApp();
});
afterAll(async () => { console.log = log; await stop(); });
beforeEach(reset);
const grant = (token) => JSON.parse(Buffer.from(token.split('.')[1], 'base64url').toString()).video;

describe('video calls', () => {
  it('rings with the camera only where both the team and the person allow it', async () => {
    const [a, b] = [await newUser('أحمد'), await newUser('بسمة')];
    await befriend(a, b);
    const rung = await a.as('post', '/calls', { userId: b.id, video: true });
    expect(rung.status).toBe(201);
    expect(rung.data.call).toMatchObject({ video: true, camera: true });
    expect(rung.data.media).toEqual({ camera: true, quality: 540, maxMinutes: 60 });
    expect(grant(rung.data.token).canPublishSources).toEqual(['microphone', 'camera']);
    const took = await b.as('post', `/calls/${rung.data.call.id}/accept`);
    expect(grant(took.data.token).canPublishSources).toEqual(['microphone', 'camera']);
    await a.as('post', `/calls/${rung.data.call.id}/end`);
    const note = (await a.as('get', `/chats/${rung.data.call.conversationId}/messages`)).data.items.find((m) => m.system?.key === 'call');
    expect(note.system.value.video).toBe(true);

    // The person allows voice but not the camera: a voice call has no camera, a video call is refused.
    await b.as('patch', '/users/me/privacy', { videoCalls: 'nobody' });
    expect((await a.as('post', '/calls', { userId: b.id, video: true })).error.code).toBe('VIDEO_NOT_ALLOWED');
    const voice = await a.as('post', '/calls', { userId: b.id });
    expect(voice.data.call.camera).toBe(false);
    expect(grant(voice.data.token).canPublishSources).toEqual(['microphone']);
    await a.as('post', `/calls/${voice.data.call.id}/end`);
    await b.as('patch', '/users/me/privacy', { videoCalls: 'friends' });

    // The team turns video off, then all calls off.
    await updateSettings({ calls: { video: false } });
    expect((await a.as('post', '/calls', { userId: b.id, video: true })).error.code).toBe('VIDEO_OFF');
    await updateSettings({ calls: { voice: false } });
    expect((await a.as('post', '/calls', { userId: b.id })).error.code).toBe('CALLS_OFF');
    const config = (await a.as('get', '/config')).data.features;
    expect(config).toMatchObject({ calls: false, video: false });
  });

  it('keeps to the number of video calls at once and to the longest call', async () => {
    const { expireCalls } = await import('../src/modules/chats/calls.js');
    await updateSettings({ calls: { maxVideoLive: 1, maxMinutes: 5, quality: 720 } });
    const [a, b, c, d] = [await newUser('أحمد'), await newUser('بسمة'), await newUser('كريم'), await newUser('دينا')];
    await befriend(a, b); await befriend(c, d);
    const first = await a.as('post', '/calls', { userId: b.id, video: true });
    expect(first.data.media.quality).toBe(720);
    expect((await c.as('post', '/calls', { userId: d.id, video: true })).error.code).toBe('VIDEO_FULL');
    expect((await c.as('post', '/calls', { userId: d.id })).status).toBe(201); // voice still goes
    await b.as('post', `/calls/${first.data.call.id}/accept`);
    await expireCalls(new Date(Date.now() + 6 * 60_000));
    expect((await a.as('get', `/calls/${first.data.call.id}`)).data).toMatchObject({ status: 'ended', why: 'limit' });
  });

  it('the team sees the calls and can end one, written in the log', async () => {
    const admin = await newAdmin();
    const [a, b] = [await newUser('أحمد'), await newUser('بسمة')];
    await befriend(a, b);
    const rung = await a.as('post', '/calls', { userId: b.id, video: true });
    const list = (await admin.as('get', '/admin/calls', undefined, { query: { live: 'true' } })).data;
    expect(list.now).toEqual({ voice: 0, video: 1 });
    expect(list.items[0]).toMatchObject({ video: true, caller: { id: a.id }, callee: { id: b.id } });
    expect((await admin.as('post', `/admin/calls/${rung.data.call.id}/end`, { reason: 'اختبار الإنهاء' })).data.ended).toBe(true);
    expect((await a.as('get', `/calls/${rung.data.call.id}`)).data.why).toBe('team');
    const logs = (await admin.as('get', '/admin/audit')).data.items;
    expect(logs.some((l) => l.action === 'call.end')).toBe(true);
  });
});

describe('the website', () => {
  it('shows the front page and every policy page Google Play asks for, in both languages', async () => {
    const home = await request(app).get('/site/');
    expect(home.status).toBe(200);
    expect(home.text).toContain('dir="rtl"');
    expect(home.text).toContain('سياسة الخصوصية');
    expect(home.headers['content-security-policy']).toContain("default-src 'none'");
    expect(home.text).not.toMatch(/<script/i);
    for (const page of ['privacy', 'terms', 'child-safety', 'delete-account']) {
      const ar = await request(app).get(`/site/${page}`);
      const en = await request(app).get(`/site/${page}?lang=en`);
      expect(ar.status, page).toBe(200);
      expect(en.text).toContain('dir="ltr"');
      expect(ar.text).not.toMatch(/\{(app|owner|email|site|date)\}/);
    }
    expect((await request(app).get('/site/child-safety?lang=en')).text).toContain('zero tolerance');
    expect((await request(app).get('/site/icon.png')).headers['content-type']).toBe('image/png');
  });

  it('says what the team wrote in the dashboard, and nothing it may not', async () => {
    const admin = await newAdmin();
    const first = (await admin.as('get', '/admin/site')).data;
    expect(first.defaults.privacyAr).toContain('{app}');
    const saved = await admin.as('put', '/admin/site', {
      owner: 'شركة سمر', email: 'help@samar.example', taglineAr: 'سهرتك <b>هنا</b>', playUrl: 'javascript:alert(1)',
      features: [{ icon: '🦁', titleAr: 'ميزة جديدة', titleEn: 'New', bodyAr: 'وصف', bodyEn: 'About' }],
      privacyAr: '## عنوان خاص\n- نقطة **مهمة**',
    });
    expect(saved.status).toBe(200);
    const home = (await request(app).get('/site/')).text;
    expect(home).toContain('ميزة جديدة');
    expect(home).toContain('سهرتك &#60;b&#62;هنا&#60;/b&#62;');
    expect(home).not.toContain('javascript:');
    const privacy = (await request(app).get('/site/privacy')).text;
    expect(privacy).toContain('<h2>عنوان خاص</h2>');
    expect(privacy).toContain('<li>نقطة <strong>مهمة</strong></li>');
    // English was left empty: the first text, with the team's name and email in it.
    expect((await request(app).get('/site/privacy?lang=en')).text).toContain('help@samar.example');
    expect([401, 403]).toContain((await (await newUser('عادي')).as('get', '/admin/site')).status);
  });
});

describe('the first policy texts', () => {
  it('are kept empty when sent back unchanged, so they follow the app', async () => {
    const { LEGAL } = await import('../src/modules/site/legal.js');
    const admin = await newAdmin();
    const saved = await admin.as('put', '/admin/site', { privacyAr: `${LEGAL.privacy.ar.replace(/\n/g, '\r\n')}\n`, termsAr: 'شروطي' });
    expect(saved.data).toMatchObject({ privacyAr: '', termsAr: 'شروطي' });
  });
});

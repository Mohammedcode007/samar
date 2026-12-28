import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import jwt from 'jsonwebtoken';
import { foldText, nameKey } from '../src/lib/names.js';
import { User } from '../src/modules/users/user.model.js';
import { Session } from '../src/modules/auth/auth.models.js';
import { PASSWORD, account, call, newAdmin, newDevice, newUser, reset, start, stop, updateSettings } from './helpers.js';

beforeAll(start);
beforeEach(reset);
afterAll(stop);

const register = (displayName, extra = {}) => call('post', '/auth/register', { body: account({ displayName }), ...extra });
const login = async (device) => {
  const { data } = await call('post', '/auth/device/challenge', { body: { publicKey: device.info.publicKey } });
  return call('post', '/auth/device/login', { body: { publicKey: device.info.publicKey, signature: device.sign(data.message) } });
};

describe('display names', () => {
  it.each(['محمد', 'مـحـمـد', '𝑴𝒐𝒉𝒂𝒎𝒎𝒆𝒅', '𝓜𝓸𝓱𝓪𝓶𝓶𝓮𝓭', '★ محمد ★', 'سمر', 'خولة', 'Scunthorpe', '👨‍👩‍👧 عيلة'])('accepts %s unchanged', async (name) => {
    const res = await register(name);
    expect(res.status).toBe(201);
    expect(res.data.user.displayName).toBe(name.normalize('NFC'));
  });

  it('folds styled text so look-alikes compare equal', () => {
    expect(foldText('𝓜𝓸𝓱𝓪𝓶𝓶𝓮𝓭')).toBe('mohammed');
    expect(nameKey('★ مـحـمّـد ★')).toBe('محمد');
    expect(nameKey('أحمد')).toBe(nameKey('احمد'));
    expect(nameKey('аdmin')).toBe('admin'); // Cyrillic а
  });

  it.each([
    ['Admin', 'NAME_RESERVED'], ['𝓐𝓭𝓶𝓲𝓷', 'NAME_RESERVED'], ['★ аdmin ★', 'NAME_RESERVED'], ['4dm1n', 'NAME_RESERVED'], ['a d m i n', 'NAME_RESERVED'],
    ['الدعـم الفني', 'NAME_RESERVED'], ['أدمن', 'NAME_RESERVED'], ['Samar Team', 'NAME_RESERVED'],
    ['𝒇𝒖𝒄𝒌 you', 'NAME_NOT_ALLOWED'], ['★★★', 'NAME_INVALID'], ['م', 'NAME_TOO_SHORT'], ['x'.repeat(31), 'NAME_TOO_LONG'],
    [`a${'\u0301'.repeat(40)}b`, 'NAME_INVALID'],
  ])('rejects %s with %s', async (name, code) => {
    const res = await register(name);
    expect(res.status).toBe(422);
    expect(res.error.code).toBe(code);
  });

  it('removes characters that reorder or hide text', async () => {
    expect((await register('mo\u202Ehamed\u200B')).data.user.displayName).toBe('mohamed');
  });

  it('gives every name one owner, with suggestions, unless the team allows duplicates', async () => {
    expect((await register('محمد')).status).toBe(201);
    const c = await register('★محمد★');
    expect(c.status).toBe(409);
    expect(c.error.details.suggestions).toHaveLength(3);
    const race = await Promise.all([register('سارة'), register('ساره'), register('سـارة')]);
    expect(race.filter((r) => r.status === 201)).toHaveLength(1);
    await updateSettings({ registration: { uniqueNames: false } });
    const [a, b] = [await register('مـحـمـد'), await register('𝓜𝓸𝓱𝓪𝓶𝓶𝓮𝓭')];
    expect(a.status).toBe(201);
    expect(b.status).toBe(201);
  });
});

describe('registration', () => {
  it('answers errors in their language', async () => {
    const res = await call('post', '/auth/register', { body: account({ displayName: ' ' }), lang: 'en' });
    expect(res.error.message).toBe('The name is too short.');
    expect((await register(' ')).error.message).toBe('الاسم قصير جدًا.');
  });
  it('limits accounts per IP', async () => {
    await updateSettings({ registration: { maxPerIpPerHour: 2 } });
    const from = { ip: '9.9.9.9' };
    await register('one', from); await register('two', from);
    const third = await register('three', from);
    expect(third.status).toBe(429);
    expect(Number(third.headers['retry-after'])).toBeGreaterThan(0);
  });
  it('can be closed, and the same device key cannot register twice', async () => {
    const u = await newUser();
    const again = await call('post', '/auth/register', { body: account({ displayName: 'other', device: u.device.info }) });
    expect(again.error.code).toBe('DEVICE_EXISTS');
    await updateSettings({ registration: { enabled: false } });
    expect((await register('late')).error.code).toBe('REGISTRATION_CLOSED');
  });
});

describe('device sign-in', () => {
  it('returns the same account when the key signs the challenge', async () => {
    const u = await newUser();
    const res = await login(u.device);
    expect(res.data.user.id).toBe(u.id);
  });
  it('refuses a wrong key, a replayed challenge, and an unknown device alike', async () => {
    const u = await newUser();
    const { publicKey } = u.device.info;
    const { data } = await call('post', '/auth/device/challenge', { body: { publicKey } });
    const forged = await call('post', '/auth/device/login', { body: { publicKey, signature: newDevice().sign(data.message) } });
    expect(forged.error.code).toBe('INVALID_CREDENTIALS');
    const replay = await call('post', '/auth/device/login', { body: { publicKey, signature: u.device.sign(data.message) } });
    expect(replay.error.code).toBe('INVALID_CREDENTIALS');
    expect((await login(newDevice())).error.code).toBe('INVALID_CREDENTIALS');
  });
});

describe('tokens and sessions', () => {
  const refresh = (refreshToken) => call('post', '/auth/refresh', { body: { refreshToken } });

  it('rotates, forgives one immediate retry, and ends the session on real reuse', async () => {
    const u = await newUser();
    const second = await refresh(u.tokens.refreshToken);
    expect(second.status).toBe(200);
    expect((await refresh(u.tokens.refreshToken)).status).toBe(200); // lost answer
    await Session.updateMany({}, { rotatedAt: new Date(Date.now() - 10 * 60_000) });
    expect((await refresh(u.tokens.refreshToken)).status).toBe(200); // a weak network: the retry came minutes later
    await Session.updateMany({}, { rotatedAt: new Date(Date.now() - 16 * 60_000) });
    const reused = await refresh(u.tokens.refreshToken);
    expect(reused.error.code).toBe('SESSION_REVOKED');
    expect(reused.error.details).toEqual({ reason: 'refresh_reuse' });
    expect((await refresh(second.data.refreshToken)).error.code).toBe('SESSION_REVOKED');
    expect((await u.as('get', '/users/me')).error.code).toBe('SESSION_REVOKED');
  });
  it('refuses expired tokens, foreign signatures, and a refresh token used as access', async () => {
    const u = await newUser();
    const { sid } = jwt.decode(u.token);
    const expired = jwt.sign({ sid }, process.env.JWT_ACCESS_SECRET, { subject: u.id, audience: 'user', expiresIn: -1 });
    const forged = jwt.sign({ sid }, 'x'.repeat(40), { subject: u.id, audience: 'user' });
    const none = jwt.sign({ sid }, '', { subject: u.id, audience: 'user', algorithm: 'none' });
    for (const token of [expired, forged, none, u.tokens.refreshToken, undefined]) {
      expect((await call('get', '/users/me', { token })).status).toBe(401);
    }
  });
  it('logs out, and revokes other devices', async () => {
    const u = await newUser();
    const phone2 = newDevice();
    const second = await call('post', '/auth/login', { body: { username: u.username, password: PASSWORD, device: phone2.info } });
    expect(second.data.user.id).toBe(u.id);
    const { data: devices } = await u.as('get', '/auth/devices');
    expect(devices).toHaveLength(2);
    const other = devices.find((d) => !d.current);
    expect((await u.as('delete', `/auth/devices/${devices.find((d) => d.current).id}`)).status).toBe(422);
    await u.as('delete', `/auth/devices/${other.id}`);
    expect((await call('get', '/users/me', { token: second.data.tokens.accessToken })).status).toBe(401);
    expect((await login(phone2)).error.code).toBe('INVALID_CREDENTIALS');
    await u.as('post', '/auth/logout');
    expect((await u.as('get', '/users/me')).status).toBe(401);
    expect((await login(u.device)).error.code).toBe('INVALID_CREDENTIALS'); // the password is needed again
  });
});

describe('recovery code', () => {
  it('is stored hashed, replaced by a new one, and limited against guessing', async () => {
    const u = await newUser();
    const first = (await u.as('post', '/auth/recovery-code')).data.recoveryCode;
    const second = (await u.as('post', '/auth/recovery-code')).data.recoveryCode;
    const stored = await User.findById(u.id).select('+recoveryHash').lean();
    expect(stored.recoveryHash).toMatch(/^\$argon2id/);
    const attempt = (recoveryCode) => call('post', '/auth/recover', { body: { account: u.publicId, recoveryCode, password: 'a-new-pass-1', device: newDevice().info } });
    expect((await attempt(first)).error.code).toBe('INVALID_CREDENTIALS');
    expect((await attempt(second)).status).toBe(200);
    for (let i = 0; i < 3; i += 1) await attempt('AAAAA-AAAAA-AAAAA-AAAAA');
    expect((await attempt(second)).error.code).toBe('RATE_LIMITED'); // different IPs, same account
  });
  it('never lets a display name sign anyone in', async () => {
    await newUser('محمد');
    const res = await call('post', '/auth/recover', { body: { account: 'محمد', recoveryCode: 'x'.repeat(23), password: 'a-new-pass-1', device: newDevice().info } });
    expect(res.status).toBe(400);
  });
});

describe('username and password', () => {
  const signIn = (username, password, device = newDevice().info, extra = {}) => call('post', '/auth/login', { body: { username, password, device }, ...extra });

  it('signs in on any phone, whatever the case of the username, and stores only a hash', async () => {
    const u = await newUser('محمد', { username: 'mo.hamed' });
    expect(u).toMatchObject({ username: 'mo.hamed', displayName: 'محمد', hasPassword: true });
    expect((await signIn(' Mo.Hamed ', PASSWORD)).data.user.id).toBe(u.id);
    const same = await signIn('mo.hamed', PASSWORD, u.device.info);
    expect(same.status).toBe(200);
    expect((await u.as('get', '/auth/devices')).data).toHaveLength(2);
    expect((await User.findById(u.id).select('+passwordHash').lean()).passwordHash).toMatch(/^\$argon2id/);
    expect(JSON.stringify(same.body)).not.toMatch(/argon2|passwordHash/);
  });
  it('uses the username as the first display name', async () => {
    expect((await call('post', '/auth/register', { body: account({ username: 'salma22' }) })).data.user.displayName).toBe('salma22');
  });
  it('gives the same answer for a wrong password and an unknown name, and limits guessing', async () => {
    const u = await newUser('محمد', { username: 'target1' });
    const wrong = await signIn('target1', 'not-the-password'); const unknown = await signIn('nobody1', 'not-the-password');
    expect(wrong.status).toBe(401);
    expect(wrong.body).toEqual(unknown.body);
    for (let i = 0; i < 9; i += 1) await signIn('target1', 'not-the-password');
    expect((await signIn('target1', PASSWORD)).error.code).toBe('RATE_LIMITED');
    expect((await u.as('get', '/users/me')).status).toBe(200);
  });
  it('refuses taken, reserved and malformed usernames, and weak passwords', async () => {
    const add = async (extra) => (await call('post', '/auth/register', { body: account(extra) })).error?.code;
    await newUser('محمد', { username: 'taken1' });
    expect(await add({ username: 'Taken1' })).toBe('USERNAME_TAKEN');
    expect(await add({ username: 'admin' })).toBe('NAME_RESERVED');
    expect(await add({ username: 'u123456789' })).toBe('NAME_RESERVED');
    for (const username of ['ab', 'محمد', 'a b c', 'a..b', '1abc']) expect(await add({ username })).toBe('VALIDATION_ERROR');
    expect(await add({ password: 'short' })).toBe('VALIDATION_ERROR');
    for (const password of ['12345678', 'aaaaaaaa', 'Password']) expect(await add({ password })).toBe('PASSWORD_WEAK');
    const race = await Promise.all([1, 2, 3].map(() => add({ username: 'racer1' })));
    expect(race.filter((c) => c === 'USERNAME_TAKEN')).toHaveLength(2);
  });
  it('a phone key that belongs to another account is refused, so the app makes a new one', async () => {
    const [a, b] = [await newUser(), await newUser()];
    expect((await signIn(b.username, PASSWORD, a.device.info)).error.code).toBe('DEVICE_EXISTS');
  });
  it('changing it needs the old one and signs the other phones out for good', async () => {
    const u = await newUser(); const phone2 = newDevice();
    const other = (await signIn(u.username, PASSWORD, phone2.info)).data.tokens.accessToken;
    expect((await u.as('put', '/auth/password', { current: 'wrong-one', password: 'a-new-pass-1' })).error.code).toBe('WRONG_PASSWORD');
    expect((await u.as('put', '/auth/password', { password: 'a-new-pass-1' })).error.code).toBe('WRONG_PASSWORD');
    expect((await u.as('put', '/auth/password', { current: PASSWORD, password: 'a-new-pass-1' })).status).toBe(200);
    expect((await call('get', '/users/me', { token: other })).status).toBe(401);
    expect((await login(phone2)).error.code).toBe('INVALID_CREDENTIALS');
    expect((await u.as('get', '/users/me')).status).toBe(200);
    expect((await signIn(u.username, PASSWORD)).error.code).toBe('WRONG_LOGIN');
    expect((await signIn(u.username, 'a-new-pass-1')).status).toBe(200);
  });
  it('an account from before passwords sets one before it can sign out', async () => {
    const u = await newUser();
    await User.updateOne({ _id: u.id }, { passwordHash: null, passwordSetAt: null });
    expect((await u.as('get', '/users/me')).data.hasPassword).toBe(false);
    expect((await signIn(u.username, '')).error.code).toBe('WRONG_LOGIN');
    expect((await u.as('post', '/auth/logout')).error.code).toBe('PASSWORD_REQUIRED');
    expect((await u.as('put', '/auth/password', { password: 'a-new-pass-1' })).data.hasPassword).toBe(true);
    expect((await u.as('post', '/auth/logout')).status).toBe(200);
    expect((await signIn(u.username, 'a-new-pass-1')).status).toBe(200);
  });
  it('the recovery code sets a new password, by username too', async () => {
    const u = await newUser();
    const { recoveryCode } = (await u.as('post', '/auth/recovery-code')).data;
    const res = await call('post', '/auth/recover', { body: { account: u.username, recoveryCode, password: 'a-new-pass-1', device: newDevice().info } });
    expect(res.data.user.id).toBe(u.id);
    expect((await call('get', '/users/me', { token: res.data.tokens.accessToken })).status).toBe(200);
    expect((await u.as('get', '/users/me')).status).toBe(401);
    expect((await signIn(u.username, 'a-new-pass-1')).status).toBe(200);
  });
  it('the team can give a temporary password; support agents cannot', async () => {
    const u = await newUser(); const path = `/admin/users/${u.id}/password`; const body = { reason: 'اتصل وأثبت هويته' };
    expect((await (await newAdmin('support')).as('post', path, body)).status).toBe(403);
    const boss = await newAdmin();
    const { data } = await boss.as('post', path, body);
    expect((await u.as('get', '/users/me')).status).toBe(401);
    expect((await signIn(u.username, data.password)).data.user.id).toBe(u.id);
    const log = JSON.stringify((await boss.as('get', '/admin/audit')).body);
    expect(log).toContain('user.password');
    expect(log).not.toContain(data.password);
  });
});

import crypto from 'node:crypto';
import argon2 from 'argon2';
import mongoose from 'mongoose';
import jwt from 'jsonwebtoken';
import { env } from '../../config/env.js';
import { AppError } from '../../config/errors.js';
import { inTransaction, isDuplicate, redis } from '../../lib/infra.js';
import { rateLimit } from '../../lib/rateLimit.js';
import { containsWord, parseDisplayName } from '../../lib/names.js';
import { disconnectSession, disconnectUser, onLogout, openElsewhere } from '../../lib/bus.js';
import { getSettings } from '../settings/settings.js';
import { User } from '../users/user.model.js';
import { Wallet, credit } from '../economy/wallet.js';
import { notify } from '../notifications/notifications.service.js';
import { Device, Session } from './auth.models.js';
import { assertNetwork } from './bans.js';
import { assertUsable } from './guards.js';
import { claimNames, releaseNames } from '../users/nameClaims.js';

const ACCESS_TTL = 15 * 60;
const REFRESH_DAYS = 60;
// The answer to a refresh can be lost on a weak network, and the phone may only try again minutes later
// (asleep, no signal). One step back stays good this long; anything older is still treated as theft.
const REFRESH_GRACE_MS = 15 * 60_000;
const sessionExpiry = () => new Date(Date.now() + REFRESH_DAYS * 864e5);

const signAccess = (session) => jwt.sign({ sid: String(session._id) }, env.JWT_ACCESS_SECRET, { subject: String(session.user), audience: 'user', expiresIn: ACCESS_TTL });
const signRefresh = (session) => jwt.sign({ sid: String(session._id), ver: session.version }, env.JWT_REFRESH_SECRET, { subject: String(session.user), audience: 'refresh', expiresIn: `${REFRESH_DAYS}d` });
const tokensFor = (session) => ({ accessToken: signAccess(session), refreshToken: signRefresh(session), expiresIn: ACCESS_TTL });

const openSession = async (userId, deviceId, ip, dbSession) => {
  const [session] = await Session.create([{ user: userId, device: deviceId, ip, expiresAt: sessionExpiry() }], { session: dbSession });
  return session;
};

const randomPublicId = () => String(crypto.randomInt(100_000_000, 1_000_000_000));

export async function suggestNames(name, max) {
  const base = name.slice(0, Math.max(1, max - 5));
  return Array.from({ length: 3 }, () => `${base} ${crypto.randomInt(10, 9999)}`);
}

export function assertUsername(username, registration, publicId) {
  if (containsWord(username, registration.bannedWords)) throw new AppError('NAME_NOT_ALLOWED');
  // u + digits is the automatic form: taking it would imitate another account's default.
  if (containsWord(username, registration.reservedWords) || (/^u\d+$/.test(username) && username !== `u${publicId}`)) throw new AppError('NAME_RESERVED');
}

const COMMON = new Set(['password', 'password1', 'passw0rd', 'qwerty123', 'qwertyuiop', 'iloveyou', '12345678', '123456789', '1234567890', '11111111', '00000000', '123123123', '87654321', 'abcd1234', 'abc12345', '1q2w3e4r']);
async function hashPassword(password, username) {
  const plain = password.toLowerCase();
  if (COMMON.has(plain) || plain === username || new Set(plain).size < 3) throw new AppError('PASSWORD_WEAK');
  return argon2.hash(password);
}

export async function register({ username, password, displayName = username, lang, device }, ip) {
  const { registration, economy: { signupCoins } } = await getSettings();
  if (!registration.enabled) throw new AppError('REGISTRATION_CLOSED');
  await assertNetwork(ip);
  assertUsername(username, registration);
  const { name, key } = parseDisplayName(displayName, registration);
  const passwordHash = await hashPassword(password, username);
  if (await User.exists({ username })) throw new AppError('USERNAME_TAKEN');
  if (await Device.exists({ publicKey: device.publicKey })) throw new AppError('DEVICE_EXISTS');
  await rateLimit(`register:${ip}`, registration.maxPerIpPerHour, 3600);

  // The names are taken before the account exists, under a claim of their own, so two people never get one.
  const holder = new mongoose.Types.ObjectId();
  try {
    await claimNames(holder, [[username, 'USERNAME_TAKEN'], [name, 'NAME_TAKEN']]);
  } catch (err) {
    await releaseNames(holder);
    if (err.code === 'NAME_TAKEN') throw new AppError('NAME_TAKEN', { suggestions: await suggestNames(name, registration.nameMax) });
    throw err;
  }

  for (let attempt = 0; ; attempt += 1) {
    const publicId = randomPublicId();
    try {
      return await inTransaction(async (db) => {
        const [user] = await User.create([{ _id: holder, publicId, username, passwordHash, passwordSetAt: new Date(), displayName: name, nameKey: key, lang }], { session: db });
        const [dev] = await Device.create([{ ...device, user: user._id }], { session: db });
        const session = await openSession(user._id, dev._id, ip, db);
        if (signupCoins) {
          await Wallet.create([{ user: user._id }], { session: db });
          await credit(db, { user: user._id, promo: signupCoins, type: 'promo', key: `welcome:${user._id}`, from: 'platform:promo' });
        }
        return { user: user.toObject(), tokens: tokensFor(session) };
      });
    } catch (err) {
      if (!isDuplicate(err) || attempt > 4 || err.keyPattern?.username || err.keyPattern?.publicKey) await releaseNames(holder);
      if (!isDuplicate(err) || attempt > 4) throw err;
      if (err.keyPattern?.username) throw new AppError('USERNAME_TAKEN');
      if (err.keyPattern?.publicKey) throw new AppError('DEVICE_EXISTS');
    }
  }
}

/** Trusts this phone for the account, or finds that it already is. */
async function trustDevice(user, device) {
  const known = await Device.findOne({ publicKey: device.publicKey }).lean();
  if (known) {
    // A key belongs to one account for good; the app makes a new one when it sees this.
    if (known.revokedAt || !known.user.equals(user._id)) throw new AppError('DEVICE_EXISTS');
    await Device.updateOne({ _id: known._id }, { lastUsedAt: new Date() });
    return known;
  }
  try {
    const created = await Device.create({ ...device, user: user._id });
    await notify({ user: user._id, kind: 'security', data: { event: 'new_device', device: device.name } });
    return created;
  } catch (err) {
    if (isDuplicate(err)) throw new AppError('DEVICE_EXISTS');
    throw err;
  }
}

export async function passwordLogin({ username, password, device }, ip) {
  await assertNetwork(ip);
  await rateLimit(`login:ip:${ip}`, 30, 900);
  await rateLimit(`login:user:${username}`, 10, 900);
  const user = await User.findOne({ username, status: { $ne: 'deleted' } }).select('+passwordHash').lean();
  // The same work and the same answer for an unknown name, so names cannot be probed here.
  const valid = await argon2.verify(user?.passwordHash ?? DUMMY_HASH, password);
  if (!valid || !user?.passwordHash) throw new AppError('WRONG_LOGIN');
  delete user.passwordHash;
  assertUsable(user);
  const trusted = await trustDevice(user, device);
  return { user, tokens: tokensFor(await openSession(user._id, trusted._id, ip)) };
}

/** Ends every other sign-in. Device keys go too, because a key alone can sign in. */
async function keepOnly(userId, session) {
  await Device.updateMany({ user: userId, revokedAt: null, ...(session && { _id: { $ne: session.device } }) }, { revokedAt: new Date(), pushToken: null });
  await revokeAllSessions(userId, 'password_changed', session?._id);
}

export async function checkPassword(user, password) {
  await rateLimit(`password:${user._id}`, 10, 900);
  const { passwordHash } = await User.findById(user._id).select('+passwordHash').lean();
  if (!passwordHash || !await argon2.verify(passwordHash, password)) throw new AppError('WRONG_PASSWORD');
}

export async function changePassword(user, session, { current, password }) {
  const { passwordHash } = await User.findById(user._id).select('+passwordHash').lean();
  if (passwordHash) {
    await checkPassword(user, current ?? '');
  }
  await User.updateOne({ _id: user._id }, { passwordHash: await hashPassword(password, user.username), passwordSetAt: new Date() });
  await keepOnly(user._id, session);
  await notify({ user: user._id, kind: 'security', data: { event: 'password_changed' } });
  return User.findById(user._id).lean();
}

/** For someone who lost the password and has no recovery code. The team gives it to them; it ends every sign-in. */
export async function resetPassword(userId) {
  const password = Array.from(crypto.randomBytes(12), (b) => ALPHABET[b & 31]).join('').toLowerCase().match(/.{4}/g).join('-');
  const user = await User.findOneAndUpdate({ _id: userId, status: { $ne: 'deleted' } }, { passwordHash: await argon2.hash(password), passwordSetAt: new Date() }).lean();
  if (!user) throw new AppError('USER_NOT_FOUND');
  await keepOnly(user._id);
  await notify({ user: user._id, kind: 'security', data: { event: 'password_changed' } });
  return { username: user.username, password };
}

export async function logout(user, session) {
  if (!user.passwordSetAt) throw new AppError('PASSWORD_REQUIRED');
  await Device.updateOne({ _id: session.device }, { pushToken: null, revokedAt: new Date() });
  // Signing out leaves every public room. A second phone that is still open keeps its rooms.
  if (!await openElsewhere(user._id, session._id)) for (const step of onLogout) await step(user._id);
  await revokeSession(user._id, session._id, 'logout');
}

/** Answers the same way whether or not the key is known, so it cannot be used to probe accounts. */
export async function createChallenge(publicKey) {
  const challenge = crypto.randomBytes(32).toString('base64url');
  await redis.set(`challenge:${publicKey}`, challenge, 'EX', 120);
  return { challenge, message: `samar-login:${challenge}` };
}

function signatureValid(publicKey, message, signature) {
  try {
    const key = crypto.createPublicKey({ key: { kty: 'OKP', crv: 'Ed25519', x: publicKey }, format: 'jwk' });
    return crypto.verify(null, Buffer.from(message), key, Buffer.from(signature, 'base64url'));
  } catch {
    return false;
  }
}

export async function deviceLogin({ publicKey, signature }, ip) {
  const challenge = await redis.getdel(`challenge:${publicKey}`); // one use only
  if (!challenge || !signatureValid(publicKey, `samar-login:${challenge}`, signature)) throw new AppError('INVALID_CREDENTIALS');
  const device = await Device.findOneAndUpdate({ publicKey, revokedAt: null }, { lastUsedAt: new Date() }).lean();
  if (!device) throw new AppError('INVALID_CREDENTIALS');
  const user = await User.findById(device.user).lean();
  assertUsable(user);
  return { user, tokens: tokensFor(await openSession(user._id, device._id, ip)) };
}

export async function refresh(token) {
  let claims;
  try {
    claims = jwt.verify(token, env.JWT_REFRESH_SECRET, { algorithms: ['HS256'], audience: 'refresh' });
  } catch {
    throw new AppError('UNAUTHENTICATED');
  }
  const now = new Date();
  const live = { _id: claims.sid, revokedAt: null, expiresAt: { $gt: now } };
  const rotated = await Session.findOneAndUpdate(
    { ...live, version: claims.ver },
    { $inc: { version: 1 }, rotatedAt: now, expiresAt: sessionExpiry() },
    { returnDocument: 'after' },
  ).lean();
  const session = rotated ?? await Session.findOne(live).lean();
  if (!session) {
    const gone = await Session.findById(claims.sid).select('revokedReason').lean();
    throw new AppError('SESSION_REVOKED', { reason: gone?.revokedReason ?? 'expired' });
  }
  if (!rotated) {
    // The phone may have lost the previous answer: allow one step back for a few seconds. Anything older is theft.
    const retry = claims.ver === session.version - 1 && now - session.rotatedAt < REFRESH_GRACE_MS;
    if (!retry) {
      await revokeSession(session.user, session._id, 'refresh_reuse');
      throw new AppError('SESSION_REVOKED', { reason: 'refresh_reuse' });
    }
  }
  assertUsable(await User.findById(session.user).lean());
  return tokensFor(session);
}

export async function revokeSession(userId, sessionId, reason = 'user') {
  const res = await Session.updateOne({ _id: sessionId, user: userId, revokedAt: null }, { revokedAt: new Date(), revokedReason: reason });
  if (!res.matchedCount) throw new AppError('NOT_FOUND');
  disconnectSession(sessionId);
}

export async function revokeAllSessions(userId, reason, exceptSession) {
  const filter = { user: userId, revokedAt: null, ...(exceptSession && { _id: { $ne: exceptSession } }) };
  const ids = await Session.distinct('_id', filter);
  await Session.updateMany({ _id: { $in: ids } }, { revokedAt: new Date(), revokedReason: reason });
  if (exceptSession) ids.forEach(disconnectSession);
  else disconnectUser(userId);
  return ids.length;
}

export async function revokeDevice(userId, deviceId) {
  const device = await Device.findOneAndUpdate({ _id: deviceId, user: userId, revokedAt: null }, { revokedAt: new Date(), pushToken: null });
  if (!device) throw new AppError('NOT_FOUND');
  const sessions = await Session.distinct('_id', { device: deviceId, revokedAt: null });
  await Session.updateMany({ _id: { $in: sessions } }, { revokedAt: new Date(), revokedReason: 'device_revoked' });
  sessions.forEach(disconnectSession);
}

const ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ'; // Crockford base32: no I, L, O, U
const normalizeCode = (c) => c.toUpperCase().replace(/[^0-9A-Z]/g, '').replace(/[IL]/g, '1').replace(/O/g, '0');

/** 100 random bits, shown once, stored only as an Argon2 hash. Creating a new one cancels the old one. */
export async function createRecoveryCode(user) {
  const raw = Array.from(crypto.randomBytes(20), (b) => ALPHABET[b & 31]).join('');
  await User.updateOne({ _id: user._id }, { recoveryHash: await argon2.hash(raw), recoverySetAt: new Date() });
  await notify({ user: user._id, kind: 'security', data: { event: 'recovery_code_created' } });
  return { publicId: user.publicId, recoveryCode: raw.match(/.{5}/g).join('-') };
}

const DUMMY_HASH = await argon2.hash('no-such-account');

export async function recover({ account, recoveryCode, password, device }, ip) {
  await rateLimit(`recover:ip:${ip}`, 10, 900);
  await rateLimit(`recover:id:${account}`, 5, 900);
  const user = await User.findOne(/^\d{9}$/.test(account) ? { publicId: account } : { username: account }).select('+recoveryHash').lean();
  const valid = await argon2.verify(user?.recoveryHash ?? DUMMY_HASH, normalizeCode(recoveryCode));
  if (!valid || !user?.recoveryHash) throw new AppError('INVALID_CREDENTIALS');
  assertUsable(user);
  const passwordHash = await hashPassword(password, user.username);
  const trusted = await trustDevice(user, device);
  await User.updateOne({ _id: user._id }, { passwordHash, passwordSetAt: new Date() });
  await keepOnly(user._id, { device: trusted._id });
  return { user: await User.findById(user._id).lean(), tokens: tokensFor(await openSession(user._id, trusted._id, ip)) };
}

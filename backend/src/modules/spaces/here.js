import { redis } from '../../lib/infra.js';
import { emitTo } from '../../lib/bus.js';
import { publicCards } from '../users/users.dto.js';
import { User } from '../users/user.model.js';

/**
 * Who has a room open right now, not who is a member of it. here:<room> is a sorted set of
 * "user|socket" scored by expiry. Each open screen refreshes its line, so a phone that dies
 * or a server that stops leaves nobody inside for more than a minute.
 */
const TTL = 60_000;
const key = (roomId) => `here:${roomId}`;
const who = (entry) => entry.slice(0, entry.indexOf('|'));

async function live(roomId) {
  const k = key(roomId);
  await redis.zremrangebyscore(k, 0, Date.now());
  return redis.zrange(k, 0, -1);
}

/** Distinct people inside each room. */
export async function hereCounts(roomIds) {
  if (!roomIds.length) return new Map();
  const now = Date.now();
  const pipe = redis.pipeline();
  for (const id of roomIds) pipe.zrangebyscore(key(id), now, '+inf').scard(botsKey(id));
  const rows = await pipe.exec();
  return new Map(roomIds.map((id, i) => [String(id), new Set((rows[i * 2][1] ?? []).map(who)).size + (rows[i * 2 + 1][1] ?? 0)]));
}
/** Whether this person has the room open on some screen now. */
export const isHere = async (roomId, userId) => (await live(roomId)).some((e) => e.startsWith(`${userId}|`));
export const hereIds = async (roomId) => [...new Set([...(await live(roomId)).map(who), ...await redis.smembers(botsKey(roomId))])];

/** The accounts the bot put in a room stay inside until their creator takes them out. */
const botsKey = (roomId) => `bots:${roomId}`;
export async function botsArrive(roomId, ids) {
  if (!ids.length) return;
  await redis.sadd(botsKey(roomId), ...ids.map(String));
  for (const id of ids) await tell(roomId, id, true);
}
export async function botsLeave(roomId, ids) {
  if (!ids.length) return;
  await redis.srem(botsKey(roomId), ...ids.map(String));
  for (const id of ids) await tell(roomId, id, false);
}

async function tell(roomId, userId, inside) {
  const count = (await hereCounts([roomId])).get(String(roomId));
  emitTo(`room:${roomId}`, 'room:here', { id: String(roomId), count });
  // Whoever turned the line off is still counted, just not announced.
  if (inside === null || await User.exists({ _id: userId, roomPresence: false })) return;
  const card = (await publicCards([userId])).get(String(userId));
  if (card) emitTo(`room:${roomId}`, 'room:presence', { id: String(roomId), in: inside, user: card });
  if (card) for (const step of presenceSteps) await step(roomId, userId, inside);
}

/** After someone really came in or went out: the room writes it down as a line from the system. */
export const presenceSteps = [];

// Each step reads and changes the set in one go, so two screens opening or closing together are told once.
const ARRIVE = `
redis.call('zremrangebyscore', KEYS[1], 0, ARGV[1])
local had = 0
for _, m in ipairs(redis.call('zrange', KEYS[1], 0, -1)) do if string.sub(m, 1, #ARGV[3]) == ARGV[3] then had = 1 end end
redis.call('zadd', KEYS[1], ARGV[2], ARGV[4])
redis.call('pexpire', KEYS[1], ARGV[5])
return had`;
const DEPART = `
redis.call('zremrangebyscore', KEYS[1], 0, ARGV[1])
local had, left = 0, 0
for _, m in ipairs(redis.call('zrange', KEYS[1], 0, -1)) do
  if string.sub(m, 1, #ARGV[2]) == ARGV[2] then
    had = 1
    if ARGV[3] == '' or m == ARGV[3] then redis.call('zrem', KEYS[1], m) else left = 1 end
  end
end
if had == 1 and left == 0 then return 1 end
if had == 1 then return 0 end
return -1`;

/** The screen of the room opened. Everyone inside hears about it when this is the person's first screen there. */
export async function arrive(roomId, userId, socketId) {
  const now = Date.now();
  const had = await redis.eval(ARRIVE, 1, key(roomId), now, now + TTL, `${userId}|`, `${userId}|${socketId}`, TTL * 2);
  await tell(roomId, userId, had ? null : true);
}

/** One screen closed, or with socketId null every screen of the person (exit, kick, ban, sign out). */
export async function depart(roomId, userId, socketId = null) {
  const out = await redis.eval(DEPART, 1, key(roomId), Date.now(), `${userId}|`, socketId ? `${userId}|${socketId}` : '');
  if (out >= 0) await tell(roomId, userId, out === 1 ? false : null);
}

/** Keeps the lines of an open socket alive; a line that is already gone is not made again. */
export async function stillHere(roomIds, userId, socketId) {
  if (!roomIds.length) return;
  const pipe = redis.pipeline();
  for (const id of roomIds) pipe.zadd(key(id), 'XX', Date.now() + TTL, `${userId}|${socketId}`).pexpire(key(id), TTL * 2);
  await pipe.exec();
}

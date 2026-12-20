import { redis } from '../lib/infra.js';

/**
 * presence:<user> is a sorted set of socket ids scored by expiry time. If a server dies without
 * cleaning up, its sockets simply lapse, so nobody stays "online" forever.
 */
const TTL = 60_000;
const key = (userId) => `presence:${userId}`;

/** Returns true when the user was offline before this call. */
export async function touch(userId, socketId) {
  const now = Date.now();
  const [, [, before]] = await redis.multi()
    .zremrangebyscore(key(userId), 0, now)
    .zcard(key(userId))
    .zadd(key(userId), now + TTL, socketId)
    .pexpire(key(userId), TTL)
    .exec();
  return before === 0;
}

/** Returns true when that was the user's last socket. */
export async function leave(userId, socketId) {
  const [, , [, left]] = await redis.multi()
    .zrem(key(userId), socketId)
    .zremrangebyscore(key(userId), 0, Date.now())
    .zcard(key(userId))
    .exec();
  return left === 0;
}

export async function onlineSet(ids) {
  if (!ids.length) return new Set();
  const pipe = redis.pipeline();
  const now = Date.now();
  ids.forEach((i) => pipe.zcount(key(i), now, '+inf'));
  const rows = await pipe.exec();
  return new Set(ids.map(String).filter((_, i) => rows[i][1] > 0));
}

export const isOnline = async (id) => (await onlineSet([id])).size === 1;

export async function countOnline() {
  let cursor = '0';
  const ids = new Set();
  do {
    const [next, keys] = await redis.scan(cursor, 'MATCH', 'presence:*', 'COUNT', 500);
    cursor = next;
    keys.forEach((k) => ids.add(k.slice('presence:'.length)));
  } while (cursor !== '0');
  return (await onlineSet([...ids])).size;
}

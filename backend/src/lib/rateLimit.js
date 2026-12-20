import { redis } from './infra.js';
import { AppError } from '../config/errors.js';

// Atomic, so a crash between INCR and PEXPIRE cannot leave a key that never expires.
redis.defineCommand('hit', {
  numberOfKeys: 1,
  lua: `local n = redis.call('INCR', KEYS[1])
        if n == 1 then redis.call('PEXPIRE', KEYS[1], ARGV[1]) end
        return {n, redis.call('PTTL', KEYS[1])}`,
});

/** Fixed-window limiter shared by every instance. Throws RATE_LIMITED above max. */
export async function rateLimit(key, max, windowSeconds) {
  const [count, ttl] = await redis.hit(`rl:${key}`, windowSeconds * 1000);
  if (count > max) throw new AppError('RATE_LIMITED', { retryAfter: Math.ceil(ttl / 1000) });
}

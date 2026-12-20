import pino from 'pino';
import mongoose from 'mongoose';
import { Redis } from 'ioredis';
import { env, isTest } from '../config/env.js';

export const logger = pino({
  level: isTest ? 'silent' : env.LOG_LEVEL,
  redact: ['req.headers.authorization', 'req.headers.cookie', '*.refreshToken', '*.accessToken', '*.recoveryCode', '*.password'],
});

// maxRetriesPerRequest: null is required by BullMQ blocking connections.
export const createRedis = (options = {}) => {
  const client = new Redis(env.REDIS_URL, options);
  client.on('error', (err) => logger.error({ err }, 'redis error'));
  return client;
};
export const redis = createRedis();

mongoose.set('strictQuery', 'throw');

export async function connectDb() {
  await mongoose.connect(env.MONGODB_URI, { autoIndex: false, maxPoolSize: 50 });
  // Unique indexes are part of correctness (duplicates, idempotency), so build them before serving.
  await Promise.all(Object.values(mongoose.models).map((m) => m.createIndexes()));
}

/** Runs fn inside a MongoDB transaction; retried automatically on write conflicts. */
export const inTransaction = (fn) => mongoose.connection.transaction(fn);

export const oid = (v) => new mongoose.Types.ObjectId(String(v));
export const sameId = (a, b) => String(a) === String(b);
export const isDuplicate = (err) => err?.code === 11000;

/** Order-independent key for a pair of users; one unique index then guards the pair. */
export const pairKey = (a, b) => [String(a), String(b)].sort().join(':');

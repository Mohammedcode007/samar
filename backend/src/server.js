import http from 'node:http';
import mongoose from 'mongoose';
import { env } from './config/env.js';
import { connectDb, logger, redis } from './lib/infra.js';
import { createApp } from './app.js';
import { attachRealtime } from './realtime/index.js';
import { startPush } from './modules/notifications/notifications.service.js';
import { startGames } from './modules/play/games.js';
import { startMaintenance } from './jobs/maintenance.js';

const server = http.createServer(createApp());
await connectDb();
const closeRealtime = await attachRealtime(server);
const closePush = startPush();
const closeJobs = await startMaintenance();
const closeGames = startGames();

server.listen(env.PORT, () => logger.info(`Samar API on :${env.PORT} — docs at /docs`));

let stopping = false;
async function shutdown(signal) {
  if (stopping) return;
  stopping = true;
  logger.info({ signal }, 'shutting down');
  setTimeout(() => process.exit(1), 15_000).unref();
  closeGames();
  await closeRealtime(); // also stops the HTTP server
  await Promise.allSettled([closePush(), closeJobs()]);
  await mongoose.disconnect();
  redis.disconnect();
  process.exit(0);
}
process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));
process.on('unhandledRejection', (err) => logger.error({ err }, 'unhandled rejection'));

import { Queue, Worker } from 'bullmq';
import { createRedis, logger } from '../lib/infra.js';
import { purgeExpired } from '../modules/chats/chat.service.js';
import { sendScheduled } from '../modules/extras/extras.js';
import { superviseAudio } from '../modules/spaces/audio.js';
import { expireBoosts } from '../modules/spaces/rooms.js';
import { purgeGroupMessages } from '../modules/spaces/groups.js';
import { expireItems } from '../modules/economy/store.js';
import { renewSubscriptions } from '../modules/economy/subscriptions.js';
import { syncGoogleRefunds } from '../modules/economy/payments.js';
import { reconcile } from '../modules/economy/wallet.js';
import { expireStories } from '../modules/stories/stories.js';
import { startMeets } from '../modules/growth/together.js';
import { expireCalls } from '../modules/chats/calls.js';
import { advanceSongs } from '../modules/growth/music.js';
import { advanceRadio } from '../modules/growth/lively.js';
import { liftSilence } from '../modules/spaces/audio.js';
import { cleanupMedia } from '../modules/media/media.service.js';
import { purgeOldPrivate } from '../modules/chats/e2e.js';

const JOBS = {
  'scheduled-messages': { every: 10_000, run: () => sendScheduled() },
  'start-meets': { every: 15_000, run: () => startMeets() },
  'expire-calls': { every: 5_000, run: () => expireCalls() },
  'room-songs': { every: 5_000, run: () => advanceSongs() },
  'room-radio': { every: 5_000, run: () => advanceRadio() },
  'mic-silence': { every: 5_000, run: () => liftSilence() },
  'audio-supervisor': { every: 10_000, run: () => superviseAudio() },
  'expire-items': { every: 60_000, run: () => expireItems() },
  'expire-boosts': { every: 60_000, run: () => expireBoosts() },
  'expire-stories': { every: 60_000, run: () => expireStories() },
  'renew-subscriptions': { every: 300_000, run: () => renewSubscriptions() },
  'google-refunds': { every: 3_600_000, run: () => syncGoogleRefunds() },
  'reconcile-wallets': { every: 86_400_000, run: async () => { const bad = await reconcile(); if (bad.length) logger.fatal({ bad }, 'WALLETS DO NOT MATCH THE LEDGER'); } },
  'purge-expired-messages': { every: 60_000, run: () => purgeExpired() },
  'purge-group-messages': { every: 3_600_000, run: () => purgeGroupMessages() },
  'cleanup-media': { every: 3_600_000, run: () => cleanupMedia() },
  'purge-old-private': { every: 3_600_000, run: () => purgeOldPrivate() },
};

/** Schedules live in Redis, so each job runs once per period however many servers are up. */
export async function startMaintenance() {
  const queue = new Queue('maintenance', { connection: createRedis({ maxRetriesPerRequest: null }) });
  for (const [name, { every }] of Object.entries(JOBS)) {
    await queue.upsertJobScheduler(name, { every }, { name, opts: { removeOnComplete: true, removeOnFail: 100 } });
  }
  const worker = new Worker('maintenance', (job) => JOBS[job.name]?.run(), { connection: createRedis({ maxRetriesPerRequest: null }) });
  worker.on('failed', (job, err) => logger.error({ err, job: job?.name }, 'maintenance job failed'));
  return async () => { await worker.close(); await queue.close(); };
}

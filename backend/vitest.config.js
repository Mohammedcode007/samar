import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    fileParallelism: false, // files share one real database and Redis
    testTimeout: 20_000,
    hookTimeout: 60_000,
    env: {
      NODE_ENV: 'test',
      MONGODB_URI: process.env.TEST_MONGODB_URI ?? 'mongodb://127.0.0.1:27017/samar_test?replicaSet=rs0',
      REDIS_URL: process.env.TEST_REDIS_URL ?? 'redis://127.0.0.1:6379/15',
      JWT_ACCESS_SECRET: 'test-access-secret-test-access-secret-1',
      JWT_REFRESH_SECRET: 'test-refresh-secret-test-refresh-secret',
      JWT_ADMIN_SECRET: 'test-admin-secret-test-admin-secret-123',
      CLOUDINARY_CLOUD_NAME: 'test', CLOUDINARY_API_KEY: 'key', CLOUDINARY_API_SECRET: 'secret',
      TRUST_PROXY: '1', // lets tests choose a client IP
    },
  },
});

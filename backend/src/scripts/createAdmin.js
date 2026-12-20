// npm run admin:create -- you@example.com "Your Name"
// The password comes from ADMIN_PASSWORD, or a strong one is generated and shown once.
import crypto from 'node:crypto';
import mongoose from 'mongoose';
import { connectDb, redis } from '../lib/infra.js';
import { createAdmin } from '../modules/admin/admin.service.js';

const [email, name = 'Owner'] = process.argv.slice(2);
if (!/^\S+@\S+\.\S+$/.test(email ?? '')) {
  console.error('Usage: npm run admin:create -- you@example.com "Your Name"');
  process.exit(1);
}
const given = process.env.ADMIN_PASSWORD;
if (given && given.length < 12) {
  console.error('ADMIN_PASSWORD must have at least 12 characters');
  process.exit(1);
}
const password = given || crypto.randomBytes(12).toString('base64url');
try {
  await connectDb();
  await createAdmin({ email: email.toLowerCase(), name, password, role: 'superadmin' });
  console.log(`Created superadmin ${email}`);
  if (!given) console.log(`Password (shown once): ${password}`);
} catch (err) {
  console.error(err.code === 'CONFLICT' ? 'An admin with this email already exists' : err);
  process.exitCode = 1;
}
await mongoose.disconnect();
redis.disconnect();

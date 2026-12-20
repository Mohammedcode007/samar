// npm run support:create                       creates the customer service account
// npm run support:create -- you@example.com    the same, with another email
// Running it again gives the same account a new password and signs it out everywhere.
import crypto from 'node:crypto';
import argon2 from 'argon2';
import mongoose from 'mongoose';
import { connectDb, redis } from '../lib/infra.js';
import { Admin, AdminSession } from '../modules/auth/auth.models.js';
import { createAdmin } from '../modules/admin/admin.service.js';

const email = (process.argv[2] ?? 'support@samar.app').toLowerCase();
if (!/^\S+@\S+\.\S+$/.test(email)) {
  console.error('Usage: npm run support:create -- support@example.com');
  process.exit(1);
}
const password = crypto.randomBytes(9).toString('base64url');
try {
  await connectDb();
  const known = await Admin.findOne({ email }).lean();
  if (known && known.role !== 'support') {
    console.error(`${email} is already a ${known.role} account. Use another email.`);
    process.exitCode = 1;
  } else {
    if (known) {
      await Admin.updateOne({ _id: known._id }, { passwordHash: await argon2.hash(password), active: true });
      await AdminSession.deleteMany({ admin: known._id });
    } else await createAdmin({ email, name: 'خدمة العملاء', password, role: 'support' });
    console.log(`\n  Customer service account ${known ? '(new password)' : 'created'}`);
    console.log('  Dashboard: http://localhost:3000');
    console.log(`  Email:     ${email}`);
    console.log(`  Password:  ${password}\n`);
    console.log('  The password is shown once. Run this command again for a new one.\n');
  }
} catch (err) {
  console.error(err);
  process.exitCode = 1;
}
await mongoose.disconnect();
redis.disconnect();

// npm run accounts                           creates (or renews) the two team accounts
// npm run accounts -- merchantname adminname  the same, with other usernames
// Each account works in the app (username + password) and in the dashboard (email + the same password).
// Running it again gives both a new password and signs them out everywhere.
import crypto from 'node:crypto';
import argon2 from 'argon2';
import mongoose from 'mongoose';
import { connectDb, redis } from '../lib/infra.js';
import { USERNAME, nameKey } from '../lib/names.js';
import { Admin, AdminSession, Device, Session } from '../modules/auth/auth.models.js';
import { Catalog } from '../modules/catalog/catalog.js';
import { giveBadge } from '../modules/engagement/engagement.js';
import { User } from '../modules/users/user.model.js';
import { NameClaim } from '../modules/users/nameClaims.js';

const TEAM = [
  { role: 'support', username: process.argv[2] ?? 'samar.merchant', email: 'merchant@samar.app', name: 'خدمة عملاء سمر', title: 'Merchant (customer service)' },
  { role: 'superadmin', username: process.argv[3] ?? 'samar.admin', email: 'admin@samar.app', name: 'إدارة سمر', title: 'Admin (can do everything)' },
];

export async function teamAccount({ role, username, email, name }) {
  if (!USERNAME.test(username)) throw new Error(`"${username}" is not a valid username: 3 to 20 English letters, digits, dots or underscores`);
  const password = crypto.randomBytes(12).toString('base64url');
  const passwordHash = await argon2.hash(password);
  const known = await Admin.findOne({ email }).lean();
  if (known && known.role !== role) throw new Error(`${email} is already a ${known.role} account`);
  let user = known?.user && await User.findById(known.user).lean();
  const taken = await User.findOne({ username }).lean();
  // Never take over the account of a person who happens to have this name.
  if (taken && String(taken._id) !== String(user?._id)) throw new Error(`The username "${username}" belongs to someone else. Run again with other names: npm run accounts -- merchantname adminname`);
  const login = { username, passwordHash, passwordSetAt: new Date(), status: 'active', verified: true };
  if (user) await User.updateOne({ _id: user._id }, login);
  else user = (await User.create({ ...login, publicId: String(crypto.randomInt(100_000_000, 1_000_000_000)), displayName: name, nameKey: nameKey(name) })).toObject();
  for (const text of [username, user.displayName]) await NameClaim.updateOne({ _id: nameKey(text) }, { $setOnInsert: { user: user._id } }, { upsert: true }).catch(() => {});
  const admin = await Admin.findOneAndUpdate({ email }, { name, role, passwordHash, active: true, user: user._id }, { upsert: true, returnDocument: 'after' }).lean();
  await Promise.all([
    AdminSession.deleteMany({ admin: admin._id }),
    Session.updateMany({ user: user._id, revokedAt: null }, { revokedAt: new Date(), revokedReason: 'password_changed' }),
    Device.updateMany({ user: user._id, revokedAt: null }, { revokedAt: new Date(), pushToken: null }),
  ]);
  const badge = await Catalog.badges.findOne({ official: true, active: true, archived: false }).lean();
  if (badge) await giveBadge({ user: user._id, badge: badge._id, source: 'assigned', by: admin._id });
  return { username, email, password };
}

if (process.argv[1]?.endsWith('accounts.js')) {
  try {
    await connectDb();
    for (const member of TEAM) {
      const made = await teamAccount(member);
      console.log(`\n  ${member.title}\n    In the app:       ${made.username}\n    In the dashboard: ${made.email}\n    Password (both):  ${made.password}`);
    }
    console.log('\n  Write the passwords down now: they are shown once. Run this command again for new ones.\n');
  } catch (err) {
    console.error(err.message);
    process.exitCode = 1;
  }
  await mongoose.disconnect();
  redis.disconnect();
}

// npm run setup
// Creates .env from .env.example, adds settings a newer version brought, and fills empty JWT secrets.
// Values that are already there are never changed.
import crypto from 'node:crypto';
import fs from 'node:fs';

const [file = '.env', example = '.env.example'] = process.argv.slice(2);
const line = /^([A-Z0-9_]+)=(.*)$/;
const fresh = !fs.existsSync(file);
let text = fs.readFileSync(fresh ? example : file, 'utf8').replace(/\r\n/g, '\n');

const values = () => new Map(text.split('\n').map((l) => l.match(line)).filter(Boolean).map((m) => [m[1], m[2].trim()]));
const before = values();
const added = fs.readFileSync(example, 'utf8').split(/\r?\n/).filter((l) => line.test(l) && !before.has(l.match(line)[1]));
if (added.length) text = `${text.trimEnd()}\n\n# Added by npm run setup\n${added.join('\n')}\n`;

const now = values();
let made = 0;
for (const key of ['JWT_ACCESS_SECRET', 'JWT_REFRESH_SECRET', 'JWT_ADMIN_SECRET']) {
  if (now.get(key)) continue;
  text = text.replace(new RegExp(`^${key}=.*$`, 'm'), `${key}=${crypto.randomBytes(48).toString('hex')}`);
  made += 1;
}
fs.writeFileSync(file, text, { mode: 0o600 });
console.log(`${file}: ${fresh ? 'created' : 'kept'}, ${added.length} settings added, ${made} secrets generated`);

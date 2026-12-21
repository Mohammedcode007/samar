import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';

/** Every event the server sends must be on the list the app listens to, or the phone never hears it. */
const walk = (dir) => fs.readdirSync(dir, { withFileTypes: true }).flatMap((e) => (e.isDirectory() ? walk(path.join(dir, e.name)) : e.name.endsWith('.js') ? [path.join(dir, e.name)] : []));
describe('live events', () => {
  it('reach the app', () => {
    const app = fs.readFileSync(new URL('../../mobile-app/lib/core/socket.dart', import.meta.url), 'utf8');
    const listened = new Set([...app.slice(app.indexOf('static const _events')).split('];')[0].matchAll(/'([a-z_:]+)'/g)].map((m) => m[1]));
    const sent = new Set();
    for (const file of walk(new URL('../src', import.meta.url).pathname)) {
      const src = fs.readFileSync(file, 'utf8');
      for (const m of src.matchAll(/emit(?:To|ToUser|All)?\([^,()]+(?:\([^)]*\))?, '([a-z_:]+)'/g)) sent.add(m[1]);
      for (const m of src.matchAll(/\.emit\('([a-z_:]+)'/g)) sent.add(m[1]);
    }
    sent.delete('ready'); // answered by the connection itself
    for (const kind of ['room', 'group']) for (const e of ['member', 'purged', 'removed', 'update', 'message:new', 'message:update']) if (kind === 'room' || e !== 'purged') sent.add(`${kind}:${e}`);
    const missing = [...sent].filter((e) => !listened.has(e) && !(e === 'room:purged'));
    expect(missing).toEqual([]);
    expect(sent.size).toBeGreaterThan(40);
  });
});

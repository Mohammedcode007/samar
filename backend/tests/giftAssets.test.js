import fs from 'node:fs';
import { describe, expect, it } from 'vitest';
import { EFFECTS, RESOURCES, SOUNDS } from '../src/modules/catalog/catalog.js';

/** A gift names an animation the app draws and a sound the app carries; both must exist on the phone. */
describe('gift animations and sounds', () => {
  const app = (p) => new URL(`../../mobile-app/${p}`, import.meta.url);
  const actors = fs.readFileSync(app('lib/fx/actors.dart'), 'utf8');
  const drawn = [...actors.slice(actors.indexOf('const actors')).split('};')[0].matchAll(/^\s+'([a-z_]+)': Actor\(/gm)].map((m) => m[1]);
  it('every animal and vehicle the app draws can be chosen in the dashboard', () => {
    expect(drawn.length).toBeGreaterThan(30);
    expect(drawn.filter((d) => !EFFECTS.includes(d))).toEqual([]);
  });
  it('every sound has its file, and every animal has a sound', () => {
    const files = fs.readdirSync(app('assets/sounds'), { withFileTypes: true }).filter((e) => e.isFile()).map((e) => e.name.replace(/\.m4a$/, ''));
    expect(SOUNDS.filter((s) => s && s !== 'none' && !files.includes(s))).toEqual([]);
    for (const m of actors.matchAll(/sound: '([a-z]+)'/g)) expect(files).toContain(m[1]);
    const names = fs.readFileSync(app('lib/fx/sounds.dart'), 'utf8');
    for (const f of files) expect(names).toContain(`'${f}'`);
  });
  it('a gift may carry a sound and be an animal', () => {
    const g = RESOURCES.gifts.schema.parse({ nameAr: 'أسد', nameEn: 'Lion', price: 10, effect: 'lion_roar', sound: 'roar', category: 'animals' });
    expect(g.sound).toBe('roar');
    expect(RESOURCES.gifts.schema.parse({ nameAr: 'وردة', nameEn: 'Rose', price: 10 }).sound).toBe('');
    expect(() => RESOURCES.gifts.schema.parse({ nameAr: 'x', nameEn: 'x', price: 1, sound: 'boom' })).toThrow();
  });
});

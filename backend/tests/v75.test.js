import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { parseDisplayName, nameKey } from '../src/lib/names.js';
import { cleanHiddenInNames } from '../src/modules/users/nameClaims.js';
import { User } from '../src/modules/users/user.model.js';
import { newUser, reset, start, stop } from './helpers.js';

const log = console.log; console.log = () => {};
beforeAll(start);
afterAll(async () => { console.log = log; await stop(); });
beforeEach(reset);
const rules = { nameMin: 2, nameMax: 30, bannedWords: [], reservedWords: [] };
const decorated = 'ᯓ𓄂𝐈𝐭𝐬`𝐞𝐯͢𝐢ℓ\u200b𓈒⸼𓆰';

describe('decorated names', () => {
  it('keep every mark that shows, and lose only what is invisible', () => {
    const { name } = parseDisplayName(decorated, rules);
    expect(name).toBe('ᯓ𓄂𝐈𝐭𝐬`𝐞𝐯͢𝐢ℓ𓈒⸼𓆰');
    expect(name).toContain('\u0362'); // the arrow under v→i stays
    expect(nameKey(name)).toBe(nameKey(decorated));
  });

  it('names saved before the rule are cleaned once, and look the same', async () => {
    const u = await newUser('نور');
    await User.updateOne({ _id: u.id }, { displayName: decorated });
    expect(await cleanHiddenInNames()).toBe(1);
    expect((await u.as('get', '/users/me')).data.displayName).toBe('ᯓ𓄂𝐈𝐭𝐬`𝐞𝐯͢𝐢ℓ𓈒⸼𓆰');
    expect(await cleanHiddenInNames()).toBe(0);
  });
});

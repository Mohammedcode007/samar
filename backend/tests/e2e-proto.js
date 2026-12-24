// The encryption of private chats as the phones do it (lib/core/e2e.dart), written again with Node's
// own crypto. The tests use it to play two phones, and to check that both writings agree.
import crypto from 'node:crypto';

const b64 = (buf) => Buffer.from(buf).toString('base64url');
const raw = (s) => Buffer.from(s, 'base64url');
const X25519_SPKI = Buffer.from('302a300506032b656e032100', 'hex');
const X25519_PKCS8 = Buffer.from('302e020100300506032b656e04220420', 'hex');

export function keyPair(seed = crypto.randomBytes(32)) {
  const priv = crypto.createPrivateKey({ key: Buffer.concat([X25519_PKCS8, seed]), format: 'der', type: 'pkcs8' });
  const pub = crypto.createPublicKey(priv).export({ format: 'der', type: 'spki' }).subarray(12);
  return { seed: b64(seed), priv, pub: b64(pub), id: idOf(b64(pub)) };
}
export const idOf = (pub) => crypto.createHash('sha256').update(raw(pub)).digest('base64url').slice(0, 16);
const pubKey = (pub) => crypto.createPublicKey({ key: Buffer.concat([X25519_SPKI, raw(pub)]), format: 'der', type: 'spki' });
const dh = (priv, pub) => crypto.diffieHellman({ privateKey: priv, publicKey: pubKey(pub) });
const hkdf = (ikm, salt, info) => Buffer.from(crypto.hkdfSync('sha256', ikm, salt, Buffer.from(info), 32));
function gcm(key, nonce, data, aad) {
  const c = crypto.createCipheriv('aes-256-gcm', key, nonce);
  if (aad) c.setAAD(aad);
  return Buffer.concat([c.update(data), c.final(), c.getAuthTag()]);
}
function ungcm(key, nonce, all, aad) {
  const d = crypto.createDecipheriv('aes-256-gcm', key, nonce);
  if (aad) d.setAAD(aad);
  d.setAuthTag(all.subarray(all.length - 16));
  return Buffer.concat([d.update(all.subarray(0, all.length - 16)), d.final()]);
}
const wrapKey = (secret1, secret2, eph, sender, reader) => hkdf(Buffer.concat([secret1, secret2]), raw(eph), `samar-e2e-v1|${sender}|${reader}`);

/** `readers`: public keys (base64url). Returns { sealed, key } where key opens the message alone. */
export function seal(payload, me, readers) {
  const key = crypto.randomBytes(32), n = crypto.randomBytes(12);
  const c = gcm(key, n, Buffer.from(JSON.stringify(payload)), Buffer.from(`samar1|${me.id}`));
  const eph = keyPair();
  const to = readers.map((pub) => {
    const wn = crypto.randomBytes(12);
    const wk = wrapKey(dh(eph.priv, pub), dh(me.priv, pub), eph.pub, me.id, idOf(pub));
    return { k: idOf(pub), n: b64(wn), w: b64(gcm(wk, wn, key)) };
  });
  return { sealed: { v: 1, s: me.id, e: eph.pub, n: b64(n), c: b64(c), to }, key: b64(key) };
}

/** `senderPub`: the sender's public key with the id in sealed.s. */
export function open(sealed, me, senderPub) {
  const entry = sealed.to.find((t) => t.k === me.id);
  const wk = wrapKey(dh(me.priv, sealed.e), dh(me.priv, senderPub), sealed.e, sealed.s, me.id);
  const key = ungcm(wk, raw(entry.n), raw(entry.w));
  return JSON.parse(ungcm(key, raw(sealed.n), raw(sealed.c), Buffer.from(`samar1|${sealed.s}`)).toString());
}

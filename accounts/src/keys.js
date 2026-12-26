/**
 * Keys, signatures and fingerprints.
 *
 * What is signed starts with a line that says what for, so that a signature
 * made for one purpose is worth nothing for another. The pass's line is also in
 * `lib/trust/pass.dart` and `server/trust.go`.
 */

export const passContext = 'holdfast pass 1\n';
export const keyContext = 'holdfast key 1\n';
export const askContext = 'holdfast ask 1\n';

const text = new TextEncoder();

/** base64url without the padding, as everywhere in Holdfast. */
export const toText = (bytes) =>
  btoa(String.fromCharCode(...new Uint8Array(bytes))).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');

export function fromText(value) {
  if (typeof value !== 'string' || !/^[A-Za-z0-9_-]*$/.test(value)) throw new TypeError('not base64url');
  const bytes = Uint8Array.from(atob(value.replaceAll('-', '+').replaceAll('_', '/')), (c) => c.charCodeAt(0));
  // The last letter can carry bits that mean nothing. One key must not have two spellings.
  if (toText(bytes) !== value) throw new TypeError('not base64url');
  return bytes;
}

export const randomText = (bytes = 16) => toText(crypto.getRandomValues(new Uint8Array(bytes)));

export const sha256 = async (value) => toText(await crypto.subtle.digest('SHA-256', text.encode(value)));

/** Whether `key` signed `value` for that purpose. Not even a key, or a signature: no. */
export async function isSignedBy(key, context, value, sig) {
  try {
    const raw = fromText(key);
    if (raw.length !== 32) return false;
    const pub = await crypto.subtle.importKey('raw', raw, 'Ed25519', false, ['verify']);
    return await crypto.subtle.verify('Ed25519', pub, fromText(sig), text.encode(context + value));
  } catch {
    return false;
  }
}

/** Signs with `seed`, the 32 secret bytes of an Ed25519 key. */
export async function sign(seed, context, value) {
  // WebCrypto wants them in an envelope, which is the same for every key.
  const envelope = Uint8Array.of(0x30, 0x2e, 2, 1, 0, 0x30, 5, 6, 3, 0x2b, 0x65, 0x70, 4, 0x22, 4, 0x20, ...fromText(seed));
  const key = await crypto.subtle.importKey('pkcs8', envelope, 'Ed25519', false, ['sign']);
  return toText(await crypto.subtle.sign('Ed25519', key, text.encode(context + value)));
}

const macKey = (secret, usages) =>
  crypto.subtle.importKey('raw', text.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, usages);

/** A fingerprint that only this service can make. */
export const mark = async (secret, purpose, value) =>
  toText(await crypto.subtle.sign('HMAC', await macKey(secret, ['sign']), text.encode(`${purpose}\n${value}`)));

/**
 * A note to ourselves that goes by way of somebody else: they can read it, but
 * not change it. It saves writing every started sign-in to the database, which
 * anybody could otherwise fill up.
 */
export async function seal(secret, purpose, note, until) {
  const body = toText(text.encode(JSON.stringify({ ...note, until })));
  return `${body}.${await mark(secret, purpose, body)}`;
}

/** The note in `sealed`, or null when it isn't ours, is for something else, or is too old. */
export async function unseal(secret, purpose, sealed, now) {
  try {
    const [body, mac, ...more] = sealed.split('.');
    const key = await macKey(secret, ['verify']);
    const ours = await crypto.subtle.verify('HMAC', key, fromText(mac), text.encode(`${purpose}\n${body}`));
    if (!ours || more.length) return null;
    const note = JSON.parse(new TextDecoder().decode(fromText(body)));
    return note.until > now ? note : null;
  } catch {
    return null;
  }
}

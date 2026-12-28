/** The service with a real SQLite behind it, a pretend Google and Facebook, and a clock that can be turned. */
import { readdirSync, readFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';

import { service } from '../src/index.js';
import { askContext, keyContext, randomText, sha256, sign, toText } from '../src/keys.js';

const here = 'https://accounts.example';

/** The part of D1 that is used here, which is SQLite too. */
function d1() {
  const db = new DatabaseSync(':memory:');
  const folder = new URL('../migrations/', import.meta.url);
  for (const file of readdirSync(folder).sort()) db.exec(readFileSync(new URL(file, folder), 'utf8'));
  const prepare = (sql, values = []) => {
    const run = () => ({ results: db.prepare(sql).all(...numbered(sql, values)) });
    return {
      bind: (...v) => prepare(sql, v),
      all: async () => run(),
      run: async () => run(),
      first: async () => run().results[0] ?? null,
      now: run,
    };
  };
  return {
    db,
    prepare,
    async batch(statements) {
      db.exec('BEGIN');
      try {
        const results = statements.map((s) => s.now());
        db.exec('COMMIT');
        return results;
      } catch (e) {
        db.exec('ROLLBACK');
        throw e;
      }
    },
  };
}

/** D1 takes ?1 ?2 by place. Node wants those by name. */
const numbered = (sql, values) =>
  /\?\d/.test(sql) ? [Object.fromEntries(values.map((v, i) => [`?${i + 1}`, v]))] : values;

export function world({ enrolment = randomText(32), start = Date.parse('2026-12-26T12:00:00Z') } = {}) {
  const w = {
    time: start,
    /** Who is at the browser, to Google and Facebook. */
    person: { sub: '1001', email: 'ann@example.org', email_verified: true },
    google: {},
    providerDown: false,
    asked: [],
  };
  const codes = new Map();
  const env = {
    DB: d1(),
    SECRET: randomText(32),
    ENROLMENT_SEED: enrolment,
    GOOGLE_ID: 'our-google-id',
    GOOGLE_SECRET: 'google-secret',
    FACEBOOK_ID: 'our-facebook-id',
    FACEBOOK_SECRET: 'facebook-secret',
  };
  const token = (claims) => ['e30', Buffer.from(JSON.stringify(claims)).toString('base64url'), 'sig'].join('.');

  async function pretend(address, { body, headers } = {}) {
    w.asked.push(String(address));
    if (w.providerDown) return new Response('no', { status: 500 });
    const facebook = /^https:\/\/graph\.facebook\.com\/v\d+\.0\/(.*)$/.exec(address)?.[1];
    if (facebook?.startsWith('me?')) {
      const { sub, email } = w.person;
      return headers.authorization === 'Bearer fb' ? Response.json({ id: sub, email }) : new Response('', { status: 401 });
    }
    // Facebook documents this one as a GET, Google as a POST.
    const sent = Object.fromEntries(facebook ? new URL(address).searchParams : body);
    const given = codes.get(sent.code);
    codes.delete(sent.code);
    // As strict as the real ones are.
    const proven = facebook ? sent.client_secret === env.FACEBOOK_SECRET : given?.challenge === (await sha256(sent.code_verifier));
    if (!given || !proven || given.back !== sent.redirect_uri) {
      return new Response('', { status: 400 });
    }
    if (facebook) return Response.json({ access_token: 'fb' });
    return Response.json({
      id_token: token({
        iss: 'https://accounts.google.com', aud: sent.client_id, exp: w.time / 1000 + 3600, nonce: given.nonce,
        ...w.person, ...w.google,
      }),
    });
  }

  const it = service({ now: () => w.time, fetch: pretend });
  const send = (path, options) => it.fetch(new Request(new URL(path, here), options), env);

  /** From the app's button to where the browser ends up. `stopAt` is for looking at what passes by. */
  async function browser(challenge, { how = 'google', to = 'http://127.0.0.1:50123/', state = 'app-state-0123456789', cancel = false, wait = 0 } = {}) {
    const start = await send(`/signin?${new URLSearchParams({ with: how, challenge, state, to })}`);
    if (start.status !== 302) return { status: start.status };
    const page = new URL(start.headers.get('location'));
    const back = await returned(page, { how, cancel, wait });
    if (back.status !== 302) return { status: back.status };
    const end = new URL(back.headers.get('location'));
    return { page, end, to: end.origin + end.pathname, ...Object.fromEntries(end.searchParams) };
  }

  /** What the person does at Google or Facebook, and the answer to the browser coming back. */
  async function returned(page, { how, cancel = false, wait = 0 }) {
    const code = randomText();
    codes.set(code, {
      challenge: page.searchParams.get('code_challenge'),
      nonce: page.searchParams.get('nonce'),
      back: page.searchParams.get('redirect_uri'),
    });
    w.time += wait;
    const answer = new URLSearchParams({ state: page.searchParams.get('state'), ...(cancel ? { error: 'access_denied' } : { code }) });
    return send(`/back/${how}?${answer}`);
  }

  /** Whoever wants to be deleted, with only a browser: to the page that asks if they are sure. */
  async function wantsOut({ how = 'google', cancel = false } = {}) {
    const start = await send(`/delete/${how}`);
    if (start.status !== 302) return { status: start.status };
    const back = await returned(new URL(start.headers.get('location')), { how, cancel });
    const html = await back.text();
    return { status: back.status, html, note: /name="note" value="([^"]+)"/.exec(html)?.[1] };
  }

  const pressDelete = (note) => send('/delete', { method: 'POST', body: new URLSearchParams({ note }) });

  /** A phone or PC with Holdfast on it. */
  async function device(name = 'Windows PC') {
    const pair = await crypto.subtle.generateKey('Ed25519', true, ['sign', 'verify']);
    const seed = toText((await crypto.subtle.exportKey('pkcs8', pair.privateKey)).slice(-32));
    const key = toText(await crypto.subtle.exportKey('raw', pair.publicKey));
    const post = (path, body) => send(path, { method: 'POST', body: JSON.stringify(body) });
    const self = {
      key,
      seed,
      clock: 0,
      /** Signs in through the browser as far as the code. */
      async code(options) {
        const verifier = randomText(32);
        return { verifier, ...(await browser(await sha256(verifier), options)) };
      },
      async session({ code, verifier }, more = {}) {
        return post('/session', { code, verifier, key, name, proof: await sign(seed, keyContext, code), ...more });
      },
      async signIn(options) {
        const response = await self.session(await self.code(options));
        return { status: response.status, ...(await response.json()) };
      },
      async ask(method, path, body = '', { signedPath = path, by = seed } = {}) {
        const text = body && JSON.stringify(body);
        const time = new Date(w.time + self.clock).toISOString();
        const response = await send(path, {
          method,
          body: text || undefined,
          headers: {
            'holdfast-key': key,
            'holdfast-time': time,
            'holdfast-sig': await sign(by, askContext, `${method} ${here}${signedPath}\n${time}\n${text}`),
          },
        });
        return { status: response.status, ...(await response.json()) };
      },
    };
    return self;
  }

  return Object.assign(w, { env, send, device, browser, wantsOut, pressDelete, rows: (sql) => env.DB.db.prepare(sql).all() });
}

export const minutes = (n) => n * 60_000;
export const days = (n) => n * 24 * 60 * 60_000;

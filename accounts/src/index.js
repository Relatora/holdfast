/**
 * Holdfast's sign-in service: which device belongs to which account.
 *
 * Signing in goes through the normal browser, and never inside the app:
 *
 *   app      GET  /ready                                         first, to say so if this is down
 *   app      GET  /signin?with=google&challenge=…&state=…&to=…   in the browser
 *   Google   GET  /back/google?code=…&state=…                    sends it back here
 *   here     302  <to>?code=…&state=…                            and here to the app
 *   app      POST /session {code, verifier, key, proof, name}    → a pass
 *
 * `challenge` is a fingerprint of the app's secret `verifier`, so whoever
 * catches the code on its way has no use for it.
 *
 * From then on the device is known by its own key. It signs what it asks, so
 * there is no renewal code that could be copied, or lost together with an
 * answer that never arrived:
 *
 *   POST   /pass            the same pass, good for another year
 *   GET    /devices         where this account is signed in
 *   DELETE /devices/<key>   sign one out
 *   DELETE /account         {code, verifier} of having signed in once more
 *
 * A pass says "this key belongs to this account". Phones and the map server
 * check it by themselves (lib/trust, server/trust.go): neither ever asks here,
 * so reports, maps and warnings go on when this service doesn't.
 */

import { askContext, fromText, isSignedBy, keyContext, mark, passContext, randomText, seal, sha256, sign, unseal } from './keys.js';
import { providers } from './providers.js';

const minute = 60_000;
const year = 365 * 24 * 60 * minute;

/** To pick an account at Google, find the phone for its code, and come back. */
const signInTime = 15 * minute;
/** From the browser to the app. It is useless without the app's secret. */
const codeTime = 5 * minute;
/** How far a device's clock may be off before it is told the right time. */
const clockSlack = 5 * minute;
/** More than anybody has. The one not used for longest makes room. */
const mostDevices = 10;
const mostBytes = 4096;

/** Something the app can act on. `why` is for the program, not for people. */
class Refusal extends Error {
  constructor(status, why, more = {}) {
    super(why);
    Object.assign(this, { status, more });
  }
}

const json = (value, status = 200) =>
  Response.json(value, { status, headers: { 'cache-control': 'no-store', 'x-content-type-options': 'nosniff' } });

/** Codes are in the address: nobody may be told where the browser came from. */
const go = (to) =>
  new Response(null, { status: 302, headers: { location: to, 'cache-control': 'no-store', 'referrer-policy': 'no-referrer' } });

const page = (body, status = 200) =>
  new Response(
    `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">` +
      `<title>Holdfast</title><style>body{font:18px/1.5 system-ui;max-width:32rem;margin:20vh auto;padding:0 1.5rem;` +
      `background:#0f1417;color:#f4efe6}a{color:#ffb020}</style>${body}</html>`,
    {
      status,
      headers: {
        'content-type': 'text/html; charset=utf-8',
        'cache-control': 'no-store',
        'referrer-policy': 'no-referrer',
        'content-security-policy': "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'",
      },
    },
  );

/** Where the browser may be sent with a code: a door the app opened on this PC, or the Android app. */
function returnAddress(to, origin) {
  if (to === `${origin}/app`) return to;
  const door = /^http:\/\/127\.0\.0\.1:(\d{4,5})\/$/.exec(to ?? '');
  return door && Number(door[1]) <= 65535 ? to : null;
}

const withParams = (to, params) => `${to}?${new URLSearchParams(params)}`;

async function bodyOf(request) {
  const text = await request.text();
  if (text.length > mostBytes) throw new Refusal(413, 'too long');
  try {
    const body = JSON.parse(text);
    if (body && typeof body === 'object') return { body, text };
  } catch {
    // Said below.
  }
  throw new Refusal(400, 'unreadable');
}

/** `now` and `fetch` can be put in by a test. */
export function service({ now = Date.now, fetch = (...args) => globalThis.fetch(...args) } = {}) {
  const iso = (time = now()) => new Date(time).toISOString();

  // ---- Through the browser -------------------------------------------------

  async function signIn(url, env) {
    const ask = Object.fromEntries(url.searchParams);
    const to = returnAddress(ask.to, url.origin);
    const provider = Object.hasOwn(providers, ask.with ?? '') ? providers[ask.with] : null;
    if (!to || !provider?.id(env) || !/^[\w-]{43}$/.test(ask.challenge ?? '') || !/^[\w-]{16,64}$/.test(ask.state ?? '')) {
      return page('<h1>That didn’t work</h1><p>Go back to Holdfast and try to sign in again.</p>', 400);
    }
    const nonce = randomText();
    const state = await seal(
      env.SECRET, 'state', { with: ask.with, challenge: ask.challenge, app: ask.state, to, nonce }, now() + signInTime,
    );
    return go(
      provider.page({
        id: provider.id(env),
        back: `${url.origin}/back/${ask.with}`,
        state,
        nonce,
        challenge: await sha256(await mark(env.SECRET, 'verifier', nonce)),
      }),
    );
  }

  async function back(url, env, name) {
    const started = await unseal(env.SECRET, 'state', url.searchParams.get('state') ?? '', now());
    if (started?.with !== name) {
      return page('<h1>That took too long</h1><p>Go back to Holdfast and try to sign in again.</p>', 400);
    }
    const answer = (params) => go(withParams(started.to, { ...params, state: started.app }));
    const code = url.searchParams.get('code');
    if (!code) return answer({ error: 'cancelled' });

    let who;
    try {
      who = await providers[name].who({
        env,
        fetch,
        code,
        back: `${url.origin}/back/${name}`,
        verifier: await mark(env.SECRET, 'verifier', started.nonce),
        nonce: started.nonce,
        now: now(),
      });
    } catch (e) {
      console.error(`${name}: ${e.message}`);
      return answer({ error: 'failed' });
    }
    const account = await accountOf(env, name, who);
    if (!account) return answer({ error: 'blocked' });
    const { challenge } = started;
    return answer({ code: await seal(env.SECRET, 'code', { account, challenge }, now() + codeTime) });
  }

  /** The account of whoever this is, opened if there is none. Null when they are blocked. */
  async function accountOf(env, provider, { subject, email }) {
    const barred = await env.DB.prepare('SELECT 1 FROM barred WHERE mark = ?')
      .bind(await mark(env.SECRET, 'barred', `${provider} ${subject}`)).first();
    if (barred) return null;
    // Two at the same moment: the first way in stays, and both end up in its account.
    const results = await env.DB.batch([
      env.DB.prepare(
        `INSERT INTO ways (provider, subject, account, email) VALUES (?1, ?2, ?3, ?4)
         ON CONFLICT DO UPDATE SET email = coalesce(excluded.email, email)`,
      ).bind(provider, subject, `acct:${randomText()}`, email),
      env.DB.prepare(
        `INSERT INTO accounts (id, since) SELECT account, ?3 FROM ways WHERE provider = ?1 AND subject = ?2
         ON CONFLICT DO NOTHING`,
      ).bind(provider, subject, iso()),
      env.DB.prepare(
        `SELECT a.id, a.blocked FROM ways w JOIN accounts a ON a.id = w.account
         WHERE w.provider = ?1 AND w.subject = ?2`,
      ).bind(provider, subject),
    ]);
    const [account] = results[2].results;
    return account.blocked ? null : account.id;
  }

  /** The account that signed in to get this code, for the app that has the secret to it. */
  async function redeem(env, { code, verifier }) {
    const note = await unseal(env.SECRET, 'code', String(code), now());
    if (!note || typeof verifier !== 'string' || (await sha256(verifier)) !== note.challenge) {
      throw new Refusal(400, 'code');
    }
    return note.account;
  }

  // ---- From the app --------------------------------------------------------

  async function passFor(env, account, key) {
    const open = await env.DB.prepare('SELECT since FROM accounts WHERE id = ? AND blocked = 0').bind(account).first();
    if (!open) throw new Refusal(403, 'blocked');
    const pass = JSON.stringify({ key, account, since: open.since, until: iso(now() + year) });
    return { account, pass, sig: await sign(env.ENROLMENT_SEED, passContext, pass) };
  }

  async function newDevice(request, env) {
    const { body } = await bodyOf(request);
    const account = await redeem(env, body);
    const { key, proof } = body;
    // Without this, somebody could claim another's key for an account of their
    // own, and phones would stop believing what that other one signs.
    if (!(await isSignedBy(key, keyContext, body.code, proof))) throw new Refusal(400, 'key');
    const name = String(body.name ?? '').replace(/\p{C}/gu, '').trim().slice(0, 40) || 'A device';
    const pass = await passFor(env, account, key);

    const [, , [device]] = (
      await env.DB.batch([
        // Asking twice, because the answer to the first got lost, changes nothing.
        env.DB.prepare(
          `INSERT INTO devices (key, account, name, since, seen) VALUES (?1, ?2, ?3, ?4, ?4) ON CONFLICT DO NOTHING`,
        ).bind(key, account, name, iso()),
        env.DB.prepare(
          `UPDATE devices SET out = 1 WHERE key IN (
             SELECT key FROM devices WHERE account = ?1 AND out = 0 AND key <> ?2 ORDER BY seen DESC LIMIT -1 OFFSET ?3)`,
        ).bind(account, key, mostDevices - 1),
        env.DB.prepare('SELECT account, out FROM devices WHERE key = ?').bind(key),
      ])
    ).map((r) => r.results);
    // A key is good for one account and one time. The app makes a new one.
    if (device.account !== account || device.out) throw new Refusal(409, 'used key');
    return json(pass);
  }

  /**
   * The device that signed this request, which is over everything in it.
   * Whoever repeats one within the few minutes it holds gets nothing by it:
   * each of them can be done twice with the same result, and the answer is of
   * use only to whoever has the key.
   */
  async function deviceOf(request, url, env, text) {
    const header = (name) => request.headers.get(`holdfast-${name}`) ?? '';
    const key = header('key'), time = header('time');
    if (Math.abs(Date.parse(time) - now()) > clockSlack || Number.isNaN(Date.parse(time))) {
      // A phone's clock can be anything, above all after a long time off.
      throw new Refusal(401, 'clock', { time: iso() });
    }
    const asked = `${request.method} ${url.origin}${url.pathname}\n${time}\n${text}`;
    if (!(await isSignedBy(key, askContext, asked, header('sig')))) throw new Refusal(401, 'signature');
    const device = await env.DB.prepare('SELECT key, account, out FROM devices WHERE key = ?').bind(key).first();
    if (!device || device.out) throw new Refusal(401, 'signed out');
    return device;
  }

  async function renew(env, device) {
    const pass = await passFor(env, device.account, device.key);
    await env.DB.prepare('UPDATE devices SET seen = ? WHERE key = ?').bind(iso(), device.key).run();
    return json(pass);
  }

  async function devices(env, device) {
    const { results } = await env.DB.prepare(
      'SELECT key, name, since, seen FROM devices WHERE account = ? AND out = 0 ORDER BY seen DESC',
    ).bind(device.account).all();
    return json({ devices: results.map((d) => ({ ...d, this: d.key === device.key })) });
  }

  async function signOut(env, device, key) {
    await env.DB.prepare('UPDATE devices SET out = 1 WHERE key = ? AND account = ?').bind(key, device.account).run();
    return json({});
  }

  /**
   * Everything goes that says who this was. Its reports are on the map server,
   * under a number that then leads to nobody. The keys stay, without the
   * account's name for them: see the table.
   */
  async function deleteAccount(env, device, body) {
    // A phone left on a table must not be enough.
    if ((await redeem(env, body)) !== device.account) throw new Refusal(403, 'another account');
    const { results: ways } = await env.DB.prepare(
      `SELECT w.provider, w.subject FROM ways w JOIN accounts a ON a.id = w.account WHERE a.id = ? AND a.blocked = 1`,
    ).bind(device.account).all();
    const marks = await Promise.all(ways.map((w) => mark(env.SECRET, 'barred', `${w.provider} ${w.subject}`)));
    await env.DB.batch([
      ...marks.map((m) => env.DB.prepare('INSERT INTO barred (mark) VALUES (?) ON CONFLICT DO NOTHING').bind(m)),
      env.DB.prepare('DELETE FROM ways WHERE account = ?').bind(device.account),
      env.DB.prepare(`UPDATE devices SET out = 1, name = '' WHERE account = ?`).bind(device.account),
      env.DB.prepare('DELETE FROM accounts WHERE id = ?').bind(device.account),
    ]);
    return json({});
  }

  // ---- Which is which ------------------------------------------------------

  async function answer(request, env) {
    const url = new URL(request.url);
    const [, first, second, ...more] = url.pathname.split('/');
    const route = `${request.method} /${first}${second === undefined ? '' : '/…'}`;
    if (more.length) throw new Refusal(404, 'nothing here');
    switch (route) {
      case 'GET /ready':
        // With the database, because without it nobody gets in either.
        await env.DB.prepare('SELECT 1').first();
        return json({ ready: true });
      case 'GET /signin':
        return signIn(url, env);
      case 'GET /back/…':
        if (Object.hasOwn(providers, second)) return back(url, env, second);
        break;
      case 'GET /app':
        // Android opens the app instead. This is for when it didn't.
        return page('<h1>Almost there</h1><p>Open Holdfast on this phone, and sign in from there.</p>');
      case 'GET /.well-known/…':
        if (second === 'assetlinks.json') return androidApp(env);
        break;
      case 'POST /session':
        return newDevice(request, env);
      case 'POST /pass':
      case 'GET /devices':
      case 'DELETE /devices/…':
      case 'DELETE /account': {
        const text = await request.text();
        if (text.length > mostBytes) throw new Refusal(413, 'too long');
        const device = await deviceOf(request, url, env, text);
        if (route === 'POST /pass') return renew(env, device);
        if (route === 'GET /devices') return devices(env, device);
        if (route === 'DELETE /account') return deleteAccount(env, device, (await bodyOf(new Response(text))).body);
        return signOut(env, device, second);
      }
    }
    throw new Refusal(404, 'nothing here');
  }

  return {
    async fetch(request, env) {
      try {
        return await answer(request, env);
      } catch (e) {
        if (e instanceof Refusal) return json({ error: e.message, ...e.more }, e.status);
        console.error(e);
        return json({ error: 'try later' }, 503);
      }
    },
  };
}

/** Tells Android which app may open this site's /app links: only one signed by us. */
const androidApp = (env) =>
  json(
    (env.ANDROID_CERTS ?? '').split(',').filter(Boolean).length === 0
      ? []
      : [
          {
            relation: ['delegate_permission/common.handle_all_urls'],
            target: {
              namespace: 'android_app',
              package_name: 'dev.holdfast.holdfast',
              sha256_cert_fingerprints: env.ANDROID_CERTS.split(',').map((c) => c.trim()),
            },
          },
        ],
  );

export default service();

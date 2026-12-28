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
 *
 * Deleting an account happens in the browser alone, for whoever has no app or
 * no phone any more. The app only opens the page:
 *
 *   GET  /delete            what goes, what stays, and the ways to sign in
 *   GET  /delete/google     to Google and back, which shows whose account it is
 *   POST /delete {note}     deletes it. Nothing before this does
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
/** To read what goes and what stays, and decide. */
const decisionTime = 15 * minute;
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
      `<title>Holdfast</title><style>body{font:18px/1.5 system-ui;max-width:32rem;margin:12vh auto;padding:0 1.5rem;` +
      `background:#0f1417;color:#f4efe6;overflow-wrap:anywhere}h1{line-height:1.2}a{color:#ffb020}` +
      `.go{display:block;box-sizing:border-box;width:100%;margin:.8rem 0;padding:.9rem;border-radius:12px;` +
      `border:2px solid #ffb020;background:none;font:600 1em system-ui;text-align:center;text-decoration:none;cursor:pointer}` +
      `.go:focus-visible{outline:3px solid #f4efe6;outline-offset:3px}` +
      `button.go{background:#b3301a;border-color:#b3301a;color:#fff}</style>${body}</html>`,
    {
      status,
      headers: {
        'content-type': 'text/html; charset=utf-8',
        'cache-control': 'no-store',
        'referrer-policy': 'no-referrer',
        'content-security-policy':
          "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'",
      },
    },
  );

const escaped = (value) => String(value).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

/** The same on both pages: nobody should have to go back to read it again. */
const whatGoes =
  `<h2>What is deleted</h2><ul><li>Your email address, and that you signed in with it.</li>` +
  `<li>The names of your devices. None of them can renew its access.</li></ul>` +
  `<h2>What stays</h2><ul><li>What you reported, confirmed and measured, and problems you told us about, with place and ` +
  `time. It goes by a number that then leads to nobody. Reports leave the map when they run out, but the record of them ` +
  `stays on the map server. To take a report off the map before that, open it in the app first.</li>` +
  `<li>The keys of your devices, without a name, so that nobody can use them again.</li>` +
  `<li>If the account is blocked, a fingerprint of it, so that deleting isn’t a way round that.</li>` +
  `<li>Copies made in case the database breaks, for up to 7 days.</li></ul>`;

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
    return toProvider(url, env, ask.with, { challenge: ask.challenge, app: ask.state, to });
  }

  /** Off to Google or Facebook. `note` comes back with the person, unchanged. */
  async function toProvider(url, env, name, note) {
    const nonce = randomText();
    const state = await seal(env.SECRET, 'state', { ...note, with: name, nonce }, now() + signInTime);
    return go(
      providers[name].page({
        id: providers[name].id(env),
        back: `${url.origin}/back/${name}`,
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
    const answer = started.deleting
      ? ({ error }) => page(`<h1>${error === 'cancelled' ? 'Nothing was deleted' : 'That didn’t work'}</h1><p><a href="/delete">Try again</a></p>`)
      : (params) => go(withParams(started.to, { ...params, state: started.app }));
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
    if (started.deleting) return askBeforeDeleting(env, name, who);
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

  // ---- Deleting an account -------------------------------------------------

  function deletePage(env) {
    const ways = Object.entries(providers).filter(([, provider]) => provider.id(env));
    return page(
      `<h1>Delete your Holdfast account</h1>` +
        `<p>For the account of the Holdfast app, made by Amr Abdallah. You don’t need the app for this. ` +
        `Sign in the way you did there, and you see the account before anything is deleted.</p>` +
        ways.map(([name, { label }]) => `<a class="go" href="/delete/${name}">Continue with ${label}</a>`).join('') +
        (ways.length ? '' : '<p><b>There are no accounts yet.</b></p>') +
        (ways.length > 1 ? '<p>If you used more than one of these, each is an account of its own.</p>' : '') +
        whatGoes,
    );
  }

  /** Only looks. Somebody without an account doesn't get one by asking to delete it. */
  async function askBeforeDeleting(env, name, { subject, email }) {
    const account = await env.DB.prepare(
      'SELECT a.id, a.since FROM ways w JOIN accounts a ON a.id = w.account WHERE w.provider = ? AND w.subject = ?',
    ).bind(name, subject).first();
    const { label } = providers[name];
    const whose = email ? `<b>${escaped(email)}</b> at ${label}` : `this ${label} account`;
    if (!account) {
      return page(`<h1>No account</h1><p>Holdfast has no account for ${whose}. <a href="/delete">Try another</a></p>`);
    }
    const note = await seal(env.SECRET, 'delete', { account: account.id }, now() + decisionTime);
    return page(
      `<h1>Delete this account?</h1><p>The Holdfast account of ${whose}, opened on ${account.since.slice(0, 10)}. ` +
        `This can’t be undone. If you sign in again later, you start over.</p>` +
        `<form method="post" action="/delete"><input type="hidden" name="note" value="${note}">` +
        `<button class="go">Delete my account</button></form><p><a href="/delete">Keep it</a></p>${whatGoes}`,
    );
  }

  /** The button on that page. Pressing it twice is no error. */
  async function deleteFromPage(request, env) {
    const text = await request.text();
    if (text.length > mostBytes) throw new Refusal(413, 'too long');
    const note = await unseal(env.SECRET, 'delete', new URLSearchParams(text).get('note') ?? '', now());
    if (!note) {
      return page('<h1>Nothing was deleted</h1><p>That took too long. <a href="/delete">Try again</a></p>', 400);
    }
    await deleteAccount(env, note.account);
    return page(
      '<h1>Your account is deleted</h1><p>You can close this page. Maps, directions and warnings in the app go on working.</p>',
    );
  }

  /**
   * Everything goes that says who this was. Its reports are on the map server,
   * under a number that then leads to nobody. The keys stay, without the
   * account's name for them: see the table.
   */
  async function deleteAccount(env, account) {
    const { results: ways } = await env.DB.prepare(
      `SELECT w.provider, w.subject FROM ways w JOIN accounts a ON a.id = w.account WHERE a.id = ? AND a.blocked = 1`,
    ).bind(account).all();
    const marks = await Promise.all(ways.map((w) => mark(env.SECRET, 'barred', `${w.provider} ${w.subject}`)));
    await env.DB.batch([
      ...marks.map((m) => env.DB.prepare('INSERT INTO barred (mark) VALUES (?) ON CONFLICT DO NOTHING').bind(m)),
      env.DB.prepare('DELETE FROM ways WHERE account = ?').bind(account),
      env.DB.prepare(`UPDATE devices SET out = 1, name = '' WHERE account = ?`).bind(account),
      env.DB.prepare('DELETE FROM accounts WHERE id = ?').bind(account),
    ]);
  }

  // ---- From the app --------------------------------------------------------

  /** The account that signed in to get this code, for the app that has the secret to it. */
  async function redeem(env, { code, verifier }) {
    const note = await unseal(env.SECRET, 'code', String(code), now());
    if (!note || typeof verifier !== 'string' || (await sha256(verifier)) !== note.challenge) {
      throw new Refusal(400, 'code');
    }
    return note.account;
  }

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
      case 'GET /delete':
        return deletePage(env);
      case 'GET /delete/…':
        if (Object.hasOwn(providers, second) && providers[second].id(env)) {
          return toProvider(url, env, second, { deleting: true });
        }
        break;
      case 'POST /delete':
        return deleteFromPage(request, env);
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
      case 'DELETE /devices/…': {
        const text = await request.text();
        if (text.length > mostBytes) throw new Refusal(413, 'too long');
        const device = await deviceOf(request, url, env, text);
        if (route === 'POST /pass') return renew(env, device);
        if (route === 'GET /devices') return devices(env, device);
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
        // A person is looking at these, and not an app.
        if (/^\/(signin|back|delete)\b/.test(new URL(request.url).pathname)) {
          return page('<h1>That doesn’t work right now</h1><p>Nothing was changed. Please try again later today.</p>', 503);
        }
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

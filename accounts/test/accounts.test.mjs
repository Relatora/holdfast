import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

import { isSignedBy, passContext, seal, sign, toText, unseal } from '../src/keys.js';
import { days, minutes, world } from './harness.mjs';

const ann = { sub: '1001', email: 'ann@example.org', email_verified: true };
const bob = { sub: '1002', email: 'bob@example.org', email_verified: true };

const publicHalf = async (seed) => {
  const envelope = Buffer.concat([Buffer.from('302e020100300506032b657004220420', 'hex'), Buffer.from(seed, 'base64url')]);
  const key = await crypto.subtle.importKey('pkcs8', envelope, 'Ed25519', true, ['sign']);
  return (await crypto.subtle.exportKey('jwk', key)).x;
};

test('signing in gives a pass for this device, for a year, that checks out', async () => {
  for (const how of ['google', 'facebook']) {
    const w = world(), pc = await w.device();
    const got = await pc.signIn({ how });
    assert.equal(got.status, 200);
    assert.ok(await isSignedBy(await publicHalf(w.env.ENROLMENT_SEED), passContext, got.pass, got.sig));
    const pass = JSON.parse(got.pass);
    assert.equal(pass.key, pc.key);
    assert.equal(pass.account, got.account);
    assert.match(pass.account, /^acct:[A-Za-z0-9_-]{22}$/);
    assert.equal(Date.parse(pass.until) - w.time, days(365));
  }
});

test('the browser goes to Google and back to the app, and no further', async () => {
  const w = world(), pc = await w.device();
  const { page, to, state, code } = await pc.code();
  assert.equal(page.origin, 'https://accounts.google.com');
  assert.equal(page.searchParams.get('scope'), 'openid email', 'no more than that is asked for');
  assert.equal(to, 'http://127.0.0.1:50123/');
  assert.equal(state, 'app-state-0123456789');
  assert.ok(code);
  assert.equal((await pc.code({ to: 'https://accounts.example/app' })).to, 'https://accounts.example/app');
  for (const elsewhere of [
    'https://evil.example/', 'http://127.0.0.1:50123.evil.example/', 'http://127.0.0.1:50123@evil.example/',
    'http://localhost:50123/', 'https://accounts.example/app/', 'http://127.0.0.1:99999/', 'javascript:alert(1)', '',
  ]) {
    assert.equal((await pc.code({ to: elsewhere })).status, 400, elsewhere);
  }
});

test('one person is one account, on every device and every time', async () => {
  const w = world();
  const [pc, phone] = [await w.device(), await w.device('Phone')];
  const first = await pc.signIn(), second = await phone.signIn();
  assert.equal(first.account, second.account);
  w.person = bob;
  assert.notEqual((await (await w.device()).signIn()).account, first.account);
  assert.equal(w.rows('SELECT * FROM accounts').length, 2);
});

test('the same address at Facebook is another account: it may not be theirs', async () => {
  const w = world();
  const google = await (await w.device()).signIn();
  assert.notEqual((await (await w.device()).signIn({ how: 'facebook' })).account, google.account);
});

test('an address that Google has not checked is not kept', async () => {
  const w = world();
  w.person = { ...ann, email_verified: false };
  await (await w.device()).signIn();
  assert.deepEqual(w.rows('SELECT email FROM ways').map((r) => r.email), [null]);
});

test('Facebook is asked the way it documents: its secret, and nothing that is only for another flow', async () => {
  const w = world(), pc = await w.device();
  const { page } = await pc.code({ how: 'facebook' });
  assert.equal(page.searchParams.has('code_challenge'), false);
  assert.ok(w.asked[0].startsWith('https://graph.facebook.com/v'));
  assert.ok(w.asked[0].includes('client_secret=facebook-secret'));
});

test('changing one’s mind, or Google failing, goes back to the app and says so', async () => {
  const w = world(), pc = await w.device();
  assert.equal((await pc.code({ cancel: true })).error, 'cancelled');
  w.providerDown = true;
  assert.equal((await pc.code()).error, 'failed');
  assert.equal(w.rows('SELECT * FROM accounts').length, 0);
});

test('a token that is not for us, not for now or not for this sign-in opens nothing', async () => {
  const w = world(), pc = await w.device();
  for (const wrong of [{ aud: 'another-app' }, { iss: 'https://evil.example' }, { nonce: 'old' }, { exp: 1 }, { sub: '' }]) {
    w.google = wrong;
    assert.equal((await pc.code()).error, 'failed', JSON.stringify(wrong));
  }
});

test('a code is worth nothing without the app’s secret, after a few minutes, or changed', async () => {
  const w = world(), pc = await w.device(), thief = await w.device();
  const good = await pc.code();
  const refused = async (d, what) => assert.equal((await d.session(what)).status, 400);
  await refused(thief, { code: good.code, verifier: 'a guess that is long enough to be one' });
  await refused(thief, { code: good.code, verifier: undefined });
  const [body, mac] = good.code.split('.');
  const note = JSON.parse(Buffer.from(body, 'base64url'));
  const forged = Buffer.from(JSON.stringify({ ...note, account: 'acct:someoneelse' })).toString('base64url');
  await refused(pc, { ...good, code: `${forged}.${mac}` });
  await refused(pc, { ...good, code: `${good.code}.x` });
  w.time += minutes(6);
  await refused(pc, good);
});

test('what was sealed for one step does not open another', async () => {
  const sealed = await seal('secret', 'state', { a: 1 }, 10);
  assert.equal((await unseal('secret', 'state', sealed, 9)).a, 1);
  assert.equal(await unseal('secret', 'code', sealed, 9), null);
  assert.equal(await unseal('other', 'state', sealed, 9), null);
  assert.equal(await unseal('secret', 'state', sealed, 10), null);
});

test('taking a quarter of an hour at Google is too long, less is not', async () => {
  const w = world(), pc = await w.device();
  assert.ok((await pc.code({ wait: minutes(14) })).code);
  assert.equal((await pc.code({ wait: minutes(16) })).status, 400);
});

test('nobody can claim another’s key for their own account', async () => {
  const w = world(), anns = await w.device();
  await anns.signIn();
  w.person = bob;
  const bobs = await w.device();
  const good = await bobs.code();
  // Ann's key, which everybody can see, with a proof only Bob could make.
  assert.equal((await bobs.session(good, { key: anns.key })).status, 400);
  // And Ann's own device, with her key, can't be moved to Bob either.
  assert.equal((await anns.session(await anns.code())).status, 409);
});

test('an answer that got lost on the way costs nothing', async () => {
  const w = world(), pc = await w.device();
  const good = await pc.code();
  const [first, again] = [await pc.session(good), await pc.session(good)];
  assert.deepEqual([first.status, again.status], [200, 200]);
  assert.equal(w.rows('SELECT * FROM devices').length, 1);
  for (let i = 0; i < 5; i++) assert.equal((await pc.ask('POST', '/pass')).status, 200, 'nor on renewing');
});

test('years later, still signed in', async () => {
  const w = world(), pc = await w.device();
  const { account } = await pc.signIn();
  w.time += days(1000);
  const got = await pc.ask('POST', '/pass');
  assert.equal(got.account, account);
  const pass = JSON.parse(got.pass);
  assert.equal(Date.parse(pass.until) - w.time, days(365));
  assert.equal(pass.since, '2026-12-26T12:00:00.000Z', 'the account is as old as it is');
});

test('a device with a wrong clock is told the time, and gets in with it', async () => {
  const w = world(), pc = await w.device();
  await pc.signIn();
  pc.clock = -days(40);
  const told = await pc.ask('POST', '/pass');
  assert.deepEqual([told.status, told.error], [401, 'clock']);
  pc.clock += Date.parse(told.time) - (w.time + pc.clock);
  assert.equal((await pc.ask('POST', '/pass')).status, 200);
});

test('only what the device signed is done', async () => {
  const w = world(), pc = await w.device(), other = await w.device();
  await pc.signIn();
  assert.equal((await pc.ask('POST', '/pass', '', { by: other.seed })).error, 'signature');
  assert.equal((await pc.ask('GET', '/devices', '', { signedPath: '/pass' })).error, 'signature');
  assert.equal((await other.ask('POST', '/pass')).error, 'signed out', 'a key that never signed in');
  assert.equal((await w.send('/devices')).status, 401);
});

test('signing out one device leaves the rest, and nobody else’s can be', async () => {
  const w = world();
  const [pc, phone] = [await w.device(), await w.device('Phone')];
  await pc.signIn();
  w.time += minutes(1);
  await phone.signIn();
  const { devices } = await pc.ask('GET', '/devices');
  assert.deepEqual(devices.map((d) => [d.name, d.this]), [['Phone', false], ['Windows PC', true]]);

  w.person = bob;
  const bobs = await w.device();
  await bobs.signIn();
  await bobs.ask('DELETE', `/devices/${phone.key}`);
  assert.equal((await phone.ask('POST', '/pass')).status, 200);

  await pc.ask('DELETE', `/devices/${phone.key}`);
  assert.equal((await phone.ask('POST', '/pass')).error, 'signed out');
  assert.equal((await pc.ask('POST', '/pass')).status, 200);
  w.person = ann;
  assert.equal((await phone.signIn()).status, 409, 'it comes back with a new key');
});

test('the eleventh device takes the place of the one not used for longest', async () => {
  const w = world(), all = [];
  for (let i = 0; i < 11; i++) {
    all.push(await w.device(`Device ${i}`));
    assert.equal((await all[i].signIn()).status, 200);
    w.time += minutes(1);
    await all[0].ask('POST', '/pass'); // the first is in use every day
  }
  const { devices } = await all[0].ask('GET', '/devices');
  assert.equal(devices.length, 10);
  assert.equal(devices.some((d) => d.name === 'Device 1'), false);
  assert.equal(devices.some((d) => d.name === 'Device 0'), true);
});

test('blocked: no new pass, no way back in, and deleting is no way round it', async () => {
  const w = world(), pc = await w.device();
  const { account } = await pc.signIn();
  w.env.DB.db.prepare('UPDATE accounts SET blocked = 1 WHERE id = ?').run(account);
  assert.equal((await pc.ask('POST', '/pass')).status, 403);
  assert.equal((await pc.code()).error, 'blocked');
  assert.equal((await w.pressDelete((await w.wantsOut()).note)).status, 200);
  assert.equal(w.rows('SELECT * FROM ways').length, 0);
  assert.equal((await (await w.device()).code()).error, 'blocked');
  w.person = bob;
  assert.equal((await (await w.device()).signIn()).status, 200, 'and nobody else suffers');
});

test('deleting takes a browser and signing in, and leaves nothing about them', async () => {
  const w = world(), pc = await w.device();
  const { account } = await pc.signIn();
  w.person = bob;
  const other = await w.device('Phone of Bob');
  await other.signIn();
  w.person = ann;
  const first = await (await w.send('/delete')).text();
  for (const word of ['Holdfast', 'Amr Abdallah', '/delete/google', '/delete/facebook', 'What stays']) {
    assert.ok(first.includes(word), word);
  }
  const { html, note } = await w.wantsOut();
  assert.ok(html.includes('ann@example.org') && html.includes('2026-12-26'), 'they see whose it is');
  assert.equal((await pc.ask('POST', '/pass')).status, 200, 'and until they press it, nothing happened');
  assert.equal((await w.pressDelete(note)).status, 200);
  assert.equal((await w.pressDelete(note)).status, 200, 'pressed twice');
  assert.equal((await other.ask('POST', '/pass')).status, 200, 'nobody else is touched');
  assert.equal((await pc.ask('POST', '/pass')).error, 'signed out');
  const left = JSON.stringify(['ways', 'devices', 'barred'].map((t) => w.rows(`SELECT * FROM ${t}`)));
  for (const word of ['ann@', '1001', 'Windows']) assert.equal(left.includes(word), false, word);
  assert.equal(w.rows(`SELECT * FROM ways WHERE account = '${account}'`).length, 0);
  assert.notEqual((await (await w.device()).signIn()).account, account, 'coming back is starting over');
});

test('asking to delete an account that is not there does not make one', async () => {
  const w = world();
  const before = w.rows('SELECT total_changes() AS n')[0].n;
  const { status, html, note } = await w.wantsOut();
  assert.deepEqual([status, note], [200, undefined]);
  assert.ok(html.includes('No account'));
  assert.equal(w.rows('SELECT total_changes() AS n')[0].n, before);
});

test('only the button deletes, soon, and with a note that is for it', async () => {
  const w = world(), pc = await w.device();
  await pc.signIn();
  const still = async () => (await pc.ask('POST', '/pass')).status === 200;
  const { note } = await w.wantsOut();
  // Mail programs and virus scanners open every address they see.
  await w.send(`/delete?${new URLSearchParams({ note })}`);
  assert.ok(await still());
  assert.equal((await w.pressDelete((await pc.code()).code)).status, 400, 'a code for the app is no such note');
  assert.equal((await pc.session({ code: note, verifier: 'x'.repeat(43) })).status, 400, 'nor the other way round');
  assert.equal((await w.pressDelete(`${note}x`)).status, 400);
  assert.equal((await w.send('/delete', { method: 'POST' })).status, 400);
  w.time += minutes(16);
  assert.equal((await w.pressDelete(note)).status, 400, 'too old');
  assert.ok(await still());
});

test('changing your mind, or trouble at Google, ends on a page that says so', async () => {
  const w = world(), pc = await w.device();
  await pc.signIn();
  assert.ok((await w.wantsOut({ cancel: true })).html.includes('Nothing was deleted'));
  w.providerDown = true;
  assert.ok((await w.wantsOut()).html.includes('That didn’t work'));
  assert.equal((await pc.ask('POST', '/pass')).status, 200);
});

test('the account from Facebook is another one, and goes the same way', async () => {
  const w = world(), pc = await w.device(), phone = await w.device();
  await pc.signIn();
  await phone.signIn({ how: 'facebook' });
  assert.equal((await w.pressDelete((await w.wantsOut({ how: 'facebook' })).note)).status, 200);
  assert.equal((await phone.ask('POST', '/pass')).error, 'signed out');
  assert.equal((await pc.ask('POST', '/pass')).status, 200);
});

test('an address is shown as text, whatever is in it', async () => {
  const w = world(), pc = await w.device();
  w.person = { sub: '7', email: '"<script>x</script>"@example.org', email_verified: true };
  await pc.signIn();
  const { html } = await w.wantsOut();
  assert.equal(html.includes('<script'), false);
});

test('a way in that is not set up is switched off', async () => {
  const w = world(), pc = await w.device();
  w.env.FACEBOOK_ID = '';
  assert.equal((await pc.code({ how: 'facebook' })).status, 400);
  assert.equal((await pc.code({ how: 'constructor' })).status, 400);
  assert.equal((await w.wantsOut({ how: 'facebook' })).status, 404);
  assert.equal((await w.wantsOut({ how: 'constructor' })).status, 404);
  assert.equal((await (await w.send('/delete')).text()).includes('Facebook'), false);
});

test('starting to sign in writes nothing down, so nobody can fill the database with it', async () => {
  const w = world(), pc = await w.device();
  const before = w.rows('SELECT total_changes() AS n')[0].n;
  for (let i = 0; i < 20; i++) await pc.code({ cancel: true });
  assert.equal(w.rows('SELECT total_changes() AS n')[0].n, before);
});

test('nonsense is refused politely, and a broken database is not a sign-out', async () => {
  const w = world(), pc = await w.device();
  await pc.signIn();
  const post = async (body) => (await w.send('/session', { method: 'POST', body })).status;
  assert.deepEqual([await post('{'), await post('null'), await post('{}'), await post('x'.repeat(5000))], [400, 400, 400, 413]);
  for (const path of ['/', '/nothing', '/back/constructor', '/devices/a/b', '/.well-known/other']) {
    assert.equal((await w.send(path)).status, 404, path);
  }
  assert.equal((await w.send('/ready')).status, 200);
  const { DB } = w.env;
  w.env.DB = { prepare() { throw new Error('D1 is over its limit'); } };
  assert.deepEqual(await pc.ask('POST', '/pass'), { status: 503, error: 'try later' });
  assert.equal((await w.send('/ready')).status, 503);
  const lost = await w.wantsOut();
  assert.ok(lost.status === 503 && lost.html.includes('Nothing was changed'), 'a person gets a page');
  w.env.DB = DB;
  assert.equal((await pc.ask('POST', '/pass')).status, 200);
});

test('Android is told which app is ours', async () => {
  const w = world();
  assert.deepEqual(await (await w.send('/.well-known/assetlinks.json')).json(), []);
  w.env.ANDROID_CERTS = 'AA:BB, CC:DD';
  const [link] = await (await w.send('/.well-known/assetlinks.json')).json();
  assert.deepEqual(link.target.sha256_cert_fingerprints, ['AA:BB', 'CC:DD']);
});

// The app and the map server read the same file, in test/trust/trust_test.dart
// and server/trust_test.go. A signature by this kind of key is always the same,
// so it only changes when what is signed does.
test('the example the app and the map server are held to is what this makes', async () => {
  const example = JSON.parse(readFileSync(new URL('../../test/fixtures/issued_pass.json', import.meta.url)));
  const seed = toText(new Uint8Array(32).fill(7));
  assert.equal(example.enrolment, await publicHalf(seed));
  const { pass, sig } = example.event.payload;
  assert.equal(await sign(seed, passContext, pass), sig);
  const w = world({ enrolment: seed }), got = await (await w.device()).signIn();
  assert.deepEqual(Object.keys(JSON.parse(got.pass)), Object.keys(JSON.parse(pass)));
});

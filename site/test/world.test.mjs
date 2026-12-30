import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { coasts, dense, readOutline } from '../src/lib/outline.ts';
import { ago, busiest, detail, goingOn, groupFires, readWorld, title, when } from '../src/lib/world.ts';

const now = '2026-12-26T12:00:00Z';
const at = (kind, more = {}) =>
  ({ id: kind, kind, name: 'Peru', lat: -10, lon: -75, level: 1, from: '2026-12-25T12:00:00Z', at: now, ...more });
const read = (...events) => readWorld({
  now, events,
  sources: [{ id: 'usgs', name: 'U.S. Geological Survey', kinds: ['quake'], ok: '2026-12-26T11:50:00Z' }],
});
const said = (event) => {
  const [e] = read(event).events;
  return [title(e), detail(e), when(e, new Date(now))].join(' | ');
};

test('says what the app says', () => {
  assert.equal(said(at('quake', { facts: { magnitude: 6, depthKm: 12.4 } })), 'Magnitude 6.0 | Peru, 12 km deep | 24 hours ago');
  assert.equal(said(at('eruption', { name: 'Fuego', facts: { ashTopM: 4572, ashMoves: 'W' }, from: '2026-12-19T12:00:00Z' })),
    'Fuego | Ash up to 4.6 km, drifting west | For a week or longer');
  assert.equal(said(at('eruption', { name: 'Erebus', facts: { sinceYear: 1972 }, at: '2026-11-15T00:00:00Z' })),
    'Erebus | Erupting on and off since 1972 | Last confirmed 15 Nov');
  assert.equal(said(at('iceberg', { name: 'D15A', facts: { longKm: 93.5, wideKm: 40.7, areaKm2: 3037 }, at: '2026-12-24T00:00:00Z' })),
    'Iceberg D15A | 94 by 41 km, 3,037 km² of ice | Last seen 24 Dec');
  assert.equal(said(at('storm', { name: 'Zita', facts: { windKmh: 120.4, near: 'French Polynesia' } })),
    'Cyclone Zita | Winds up to 120 km/h, near French Polynesia | Since 25 Dec');
  assert.equal(said(at('drought', { name: 'Chile, Peru, Bolivia', facts: { areaKm2: 90055 } })),
    'Drought across 3 countries | 90,055 km² affected, including Chile, Peru, Bolivia | Since 25 Dec');
  assert.equal(said(at('weather', { name: 'California, Nevada, Oregon', facts: { alerts: 7, what: 'Winter storm warning', until: '2026-12-27T06:00:00Z' } })),
    'Winter storm warnings, California and 2 more | 7 official alerts, the last until 27 Dec 06:00 UTC, for California, Nevada and Oregon | Since 25 Dec');
  assert.equal(said(at('solar', { name: '', facts: { g: 4 } })).split(' | ')[0], 'Severe solar storm (G4)');
  assert.equal(said(at('outage', { facts: { left: 26 } })), 'Internet outage in Peru | Only 26% of its usual networks can be reached | Began 24 hours ago');
  assert.match(said(at('tsunami', { facts: { state: 'warning', magnitude: 8.1, ended: 'passed' } })), /^Tsunami warning, Peru \| After a magnitude 8.1 .*Local officials say when/);
});

test('leaves out what it can’t read, and links that are no web page', () => {
  const world = read(at('quake', { url: 'javascript:alert(1)' }), at('comet'), at('toString'), at('flood', { lat: 91 }), at('fire', { from: 'x' }), { id: 1 });
  assert.equal(world.events.length, 1);
  assert.equal(world.events[0].url, undefined);
  assert.equal(world.events[0].source, 'U.S. Geological Survey');
  assert.throws(() => readWorld({ error: 'no' }));
});

test('shows what goes on, and the earthquakes of the week', () => {
  const world = read(
    at('quake', { facts: { magnitude: 4.5 } }),
    at('flood', { till: '2026-12-26T11:00:00Z' }),
    at('storm', { from: '2026-12-27T00:00:00Z' }),
    at('eruption', { level: 3 }),
  );
  assert.deepEqual(goingOn(world).map((e) => e.kind), ['eruption', 'quake']);
  assert.deepEqual(world.silent, []);
});

test('fires close together are one mark, over the date line too', () => {
  const fires = read(
    at('fire', { id: 'a', lon: 179, facts: { hectares: 10 } }), at('fire', { id: 'b', lon: -179, name: 'Fiji', facts: { hectares: 5 } }),
    at('fire', { id: 'c', lon: 20 }),
  ).events;
  const [both, one] = groupFires(fires);
  assert.equal(both.count, 2);
  assert.equal(Math.abs(both.lon), 180);
  assert.equal(detail(both), 'Peru, Fiji, 15 hectares burnt');
  assert.equal(one.id, 'c');
});

test('counts hours to a day and a half', () => {
  const hour = 3_600_000;
  assert.deepEqual([0, 0.5, 1, 35, 37, 60].map((h) => ago(h * hour)),
    ['Just now', '30 minutes ago', '1 hour ago', '35 hours ago', '2 days ago', '3 days ago']);
});

test('reads the outline that comes with the app', () => {
  const file = readFileSync(new URL('../../assets/world/outline.bin', import.meta.url));
  const { land, lakes, borders } = readOutline(new Uint8Array(file).buffer);
  assert.ok(land.length > 50 && lakes.length > 1 && borders.length > 100);
  assert.ok([...land, ...lakes, ...borders].flat().every(([lon, lat]) => Math.abs(lon) <= 180 && Math.abs(lat) <= 90));
  assert.ok(land.flatMap(coasts).every((line) => line.every(([, lat]) => lat > -90)));
  assert.equal(dense([[0, 0], [10, 0]]).length, 6);
});

test('faces where most goes on', () => {
  const on = [[10, 50], [12, 52], [8, 48], [-170, -40]].map(([lon, lat], i) => at('flood', { id: `${i}`, lon, lat }));
  const [lon, lat] = busiest(read(...on).events);
  assert.ok(lon >= 8 && lon <= 12 && lat > 30);
  assert.equal(busiest([]).length, 2);
});

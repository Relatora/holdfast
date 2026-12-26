import assert from 'node:assert/strict';
import test from 'node:test';
import { horizon } from '../src/lib/outline.ts';

const area = (shape) => shape.reduce((sum, [x, y], i) => {
  const [x2, y2] = shape[(i + 1) % shape.length];
  return sum + (x * y2 - x2 * y) / 2;
}, 0);
const all = (ring) => horizon(ring).reduce((sum, s) => sum + area(s), 0);
/** Around a point [tilt] degrees from the middle of the disc, [wide] degrees across to its rim. */
const cap = (tilt, wide) => Array.from({ length: 360 }, (_, i) => {
  const [a, t, w] = [i, tilt, wide].map((d) => (d * Math.PI) / 180);
  const [x, y, z] = [Math.sin(w) * Math.cos(a), Math.sin(w) * Math.sin(a), Math.cos(w)];
  return [x * Math.cos(t) + z * Math.sin(t), y, z * Math.cos(t) - x * Math.sin(t)];
});

test('what is in front stays, what is behind is gone', () => {
  assert.ok(Math.abs(all(cap(0, 30)) - Math.PI / 4) < 0.01);
  assert.deepEqual(horizon(cap(180, 30)), []);
});

test('land over the edge is closed along it, not across the disc', () => {
  // Half of a cap on the edge is seen, from the side.
  const half = all(cap(90, 30));
  assert.ok(half > 0.02 && half < 0.2, `${half}`);
  // Nearly half the ball, seen from its side, is nearly half the disc.
  assert.ok(Math.abs(all(cap(90, 89)) - Math.PI / 2) < 0.1);
  // And most of the ball leaves only the far side of the edge out.
  const most = all(cap(60, 100));
  assert.ok(most > 2 && most < Math.PI, `${most}`);
});

test('a ring that comes and goes twice is two pieces', () => {
  // A band around the back, with both its ends in front.
  const band = [];
  for (let a = 60; a <= 300; a += 5) band.push([a, 10]);
  for (let a = 300; a >= 60; a -= 5) band.push([a, -10]);
  const ring = band.reverse().map(([lon, lat]) => {
    const [a, b] = [lon, lat].map((d) => (d * Math.PI) / 180);
    return [Math.cos(b) * Math.sin(a), Math.sin(b), Math.cos(b) * Math.cos(a)];
  });
  const shapes = horizon(ring);
  assert.equal(shapes.length, 2);
  for (const shape of shapes) assert.ok(area(shape) > 0 && area(shape) < 0.1, `${area(shape)}`);
});

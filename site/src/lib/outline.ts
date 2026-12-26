/**
 * The shapes a globe is drawn from: land, lakes and borders, out of the
 * app's own file (tool/world_outline.py makes it). 30 KB for the world, so no
 * map tiles have to be hosted, or fetched from anybody.
 */

export interface Outline {
  land: number[][][];
  lakes: number[][][];
  borders: number[][][];
}

/** Lines of [longitude, latitude], from hundredths of a degree. */
export function readOutline(file: ArrayBuffer): Outline {
  const view = new DataView(file);
  if (view.getUint32(0) !== 0x48465731 /* HFW1 */) throw new Error('Not an outline of the world');
  let at = 4;
  const next = () => { at += 2; return at - 2; };
  const lines = () => {
    const sizes = Array.from({ length: view.getUint16(next(), true) }, () => view.getUint16(next(), true));
    return sizes.map((size) => Array.from({ length: size }, () => [
      view.getInt16(next(), true) / 100, view.getInt16(next(), true) / 100,
    ]));
  };
  return { land: lines(), lakes: lines(), borders: lines() };
}

/** Points in between, where the world was cut straight across: a globe would cut the corner. */
export function dense(line: number[][], degrees = 2): number[][] {
  const out: number[][] = [];
  line.forEach(([lon, lat], i) => {
    if (i > 0) {
      const [fromLon, fromLat] = line[i - 1];
      const steps = Math.ceil(Math.max(Math.abs(lon - fromLon), Math.abs(lat - fromLat)) / degrees);
      for (let s = 1; s < steps; s++) {
        out.push([fromLon + ((lon - fromLon) * s) / steps, fromLat + ((lat - fromLat) * s) / steps]);
      }
    }
    out.push([lon, lat]);
  });
  return out;
}

/** The world was cut open at 180 degrees and along the bottom. Those stretches are no coast. */
export function coasts(ring: number[][]): number[][][] {
  const parts: number[][][] = [];
  let part: number[][] = [];
  const closed = [...ring, ring[0]];
  for (let i = 1; i < closed.length; i++) {
    const [a, b] = [closed[i - 1], closed[i]];
    const cut = (Math.abs(a[0]) > 179.9 && Math.abs(b[0]) > 179.9) || (a[1] < -89 && b[1] < -89);
    if (cut) {
      if (part.length > 1) parts.push(part);
      part = [];
    } else {
      if (!part.length) part.push(a);
      part.push(b);
    }
  }
  if (part.length > 1) parts.push(part);
  return parts;
}

/** Counter-clockwise, as [horizon] needs them. */
export function turned(ring: number[][]): number[][] {
  let area = 0;
  ring.forEach(([x, y], i) => {
    const [x2, y2] = ring[(i + 1) % ring.length];
    area += x * y2 - x2 * y;
  });
  return area < 0 ? [...ring].reverse() : ring;
}

type Point = [number, number];

/**
 * What can be seen of a ring on the ball: shapes that are closed along the
 * edge of the disc where the ring goes on behind it. [ring] has right, up and
 * towards the reader of each point, and runs counter-clockwise.
 */
export function horizon(ring: [number, number, number][]): Point[][] {
  const first = ring.findIndex(([, , near], i) => near < 0 && ring[(i + 1) % ring.length][2] >= 0);
  if (first < 0) return ring.length && ring[0][2] >= 0 ? [ring.map(([x, y]) => [x, y])] : [];

  /** Where the line between two points goes over the edge. */
  const edge = (a: number[], b: number[]): Point => {
    const t = a[2] / (a[2] - b[2]);
    const x = a[0] + (b[0] - a[0]) * t, y = a[1] + (b[1] - a[1]) * t, far = Math.hypot(x, y) || 1;
    return [x / far, y / far];
  };
  // The stretches in front, each from edge to edge.
  const runs: Point[][] = [];
  for (let i = 0; i < ring.length; i++) {
    const a = ring[(first + i) % ring.length], b = ring[(first + i + 1) % ring.length];
    if (a[2] < 0 && b[2] >= 0) runs.push([edge(a, b)]);
    if (b[2] >= 0) runs.at(-1)!.push([b[0], b[1]]);
    if (a[2] >= 0 && b[2] < 0) runs.at(-1)!.push(edge(a, b));
  }
  // Land is on the left. So from where it leaves, the edge is followed to the
  // left as well, up to where the next stretch comes in.
  const angle = ([x, y]: Point) => Math.atan2(y, x);
  const ahead = (from: number, to: number) => (((to - from) % (2 * Math.PI)) + 2 * Math.PI) % (2 * Math.PI);
  const shapes: Point[][] = [];
  const left = new Set(runs);
  for (const begin of runs) {
    if (!left.has(begin)) continue;
    const shape: Point[] = [];
    for (let run = begin; left.delete(run);) {
      shape.push(...run);
      const out = angle(run.at(-1)!);
      const next = [...left, begin].reduce((a, b) => (ahead(out, angle(b[0])) < ahead(out, angle(a[0])) ? b : a));
      const way = ahead(out, angle(next[0]));
      for (let a = 0.05; a < way; a += 0.05) shape.push([Math.cos(out + a), Math.sin(out + a)]);
      run = next;
    }
    shapes.push(shape);
  }
  return shapes;
}

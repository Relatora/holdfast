/**
 * A small globe on a canvas, for a page that only has to show where
 * something is: a few kilobytes, where a map library is a quarter of a
 * megabyte. The World page has the real one.
 */
import { coasts, dense, horizon, turned, type Outline } from './outline';

export interface Mark {
  lon: number;
  lat: number;
  color: string;
  size: number;
}

type Ball = Float64Array; // x, y, z of each point, on a ball of radius one

const rad = Math.PI / 180;

function ball(line: number[][]): Ball {
  const out = new Float64Array(line.length * 3);
  line.forEach(([lon, lat], i) => {
    const flat = Math.cos(lat * rad);
    out.set([flat * Math.cos(lon * rad), flat * Math.sin(lon * rad), Math.sin(lat * rad)], i * 3);
  });
  return out;
}

export class Globe {
  marks: Mark[] = [];
  /** The one that is looked at. */
  chosen: Mark | undefined;
  private readonly land: Ball[];
  private readonly lakes: Ball[];
  private readonly coast: Ball[];
  private lon = -40;
  private lat = 18;
  private frame = 0;

  constructor(private readonly canvas: HTMLCanvasElement, outline: Outline) {
    this.land = outline.land.map((ring) => ball(dense(turned([...ring, ring[0]]))));
    this.lakes = outline.lakes.map((ring) => ball(dense(turned([...ring, ring[0]]))));
    this.coast = outline.land.flatMap(coasts).map((line) => ball(dense(line)));
    new ResizeObserver(() => this.draw()).observe(canvas);
  }

  /** Turns until [mark] faces the reader, or is there at once. */
  turnTo(mark: Mark, still: boolean) {
    this.chosen = mark;
    cancelAnimationFrame(this.frame);
    const lat = Math.max(-50, Math.min(50, mark.lat * 0.75));
    const [fromLon, fromLat] = [this.lon, this.lat];
    const byLon = ((mark.lon - fromLon + 540) % 360 + 360) % 360 - 180;
    const lasts = still ? 0 : 500 + Math.abs(byLon) * 6;
    const began = performance.now();
    const step = (now: number) => {
      const t = lasts ? Math.min(1, (now - began) / lasts) : 1;
      const eased = t < 0.5 ? 4 * t ** 3 : 1 - (-2 * t + 2) ** 3 / 2;
      this.lon = fromLon + byLon * eased;
      this.lat = fromLat + (lat - fromLat) * eased;
      this.draw();
      if (t < 1) this.frame = requestAnimationFrame(step);
    };
    this.frame = requestAnimationFrame(step);
  }

  draw() {
    const { canvas } = this;
    const width = canvas.clientWidth, sharp = Math.min(2, devicePixelRatio || 1);
    if (!width) return;
    if (canvas.width !== Math.round(width * sharp)) canvas.width = canvas.height = Math.round(width * sharp);
    const paint = canvas.getContext('2d')!;
    const middle = canvas.width / 2, radius = middle * 0.94;
    const [cosA, sinA] = [Math.cos(this.lon * rad), Math.sin(this.lon * rad)];
    const [cosB, sinB] = [Math.cos(this.lat * rad), Math.sin(this.lat * rad)];
    /** Right, up, and towards the reader. */
    const seen = (x: number, y: number, z: number): [number, number, number] => {
      const out = x * cosA + y * sinA;
      return [y * cosA - x * sinA, z * cosB - out * sinB, z * sinB + out * cosB];
    };
    const points = (line: Ball) =>
      Array.from({ length: line.length / 3 }, (_, i) => seen(line[i * 3], line[i * 3 + 1], line[i * 3 + 2]));
    const to = (x: number, y: number, pen: boolean) => {
      if (pen) paint.lineTo(middle + x * radius, middle - y * radius);
      else paint.moveTo(middle + x * radius, middle - y * radius);
    };

    paint.clearRect(0, 0, canvas.width, canvas.height);
    paint.beginPath();
    paint.arc(middle, middle, radius, 0, 7);
    paint.fillStyle = '#17414b';
    paint.fill();
    paint.save();
    paint.clip();
    for (const [rings, color] of [[this.land, '#3f7d69'], [this.lakes, '#17414b']] as const) {
      paint.fillStyle = color;
      for (const ring of rings) {
        paint.beginPath();
        for (const shape of horizon(points(ring))) shape.forEach(([x, y], i) => to(x, y, i > 0));
        paint.fill();
      }
    }
    paint.beginPath();
    for (const line of this.coast) {
      let pen = false;
      for (const [x, y, near] of points(line)) {
        if (near >= 0) to(x, y, pen);
        pen = near >= 0;
      }
    }
    paint.strokeStyle = '#9ad0b9';
    paint.lineWidth = sharp;
    paint.stroke();
    paint.restore();

    for (const mark of [...this.marks.filter((m) => m !== this.chosen), ...(this.chosen ? [this.chosen] : [])]) {
      const flat = Math.cos(mark.lat * rad);
      const [x, y, near] = seen(flat * Math.cos(mark.lon * rad), flat * Math.sin(mark.lon * rad), Math.sin(mark.lat * rad));
      if (near < 0.02) continue;
      const px = middle + x * radius, py = middle - y * radius, size = mark.size * sharp;
      paint.beginPath();
      paint.arc(px, py, size, 0, 7);
      paint.fillStyle = mark.color;
      paint.fill();
      paint.lineWidth = 1.5 * sharp;
      paint.strokeStyle = '#0f2227';
      paint.stroke();
      if (mark !== this.chosen) continue;
      paint.beginPath();
      paint.arc(px, py, size + 7 * sharp, 0, 7);
      paint.lineWidth = 3 * sharp;
      paint.strokeStyle = '#fff';
      paint.stroke();
    }
  }
}

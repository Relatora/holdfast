/**
 * The world's large hazards, as the Holdfast server gathers them (/v1/world),
 * and the words for them. The wording is the app's own
 * (lib/centre/world_event.dart), so that both say the same of one event.
 */

export type Kind =
  | 'quake' | 'eruption' | 'tsunami' | 'storm' | 'flood' | 'fire' | 'drought' | 'outage' | 'weather' | 'iceberg' | 'solar';

export interface WorldEvent {
  id: string;
  kind: Kind;
  name: string;
  lat: number;
  lon: number;
  /** 1 to 3, how much it matters. */
  level: number;
  from: Date;
  /** The last word on it. */
  at: Date;
  /** When it was over; without it, it goes on. */
  till?: Date;
  facts: Record<string, unknown>;
  /** To read more. Only ever https. */
  url?: string;
  source: string;
  /** How many fires this mark stands for. */
  count: number;
}

export interface World {
  now: Date;
  /** The oldest of the times at which its sources were last heard from. */
  checked?: Date;
  /** Sources that haven't answered for a while. */
  silent: string[];
  events: WorldEvent[];
}

/** In the order of the app. The colours are those of its dark globe, the advice its own. */
export const kinds: Record<Kind, { plural: string; color: string; advice: string }> = {
  quake: { plural: 'Earthquakes', color: '#ffb627',
    advice: 'Expect aftershocks. Stay out of damaged buildings.' },
  eruption: { plural: 'Eruptions', color: '#ff6f52',
    advice: 'Stay out of the closed zone. Ash can ground flights far downwind.' },
  tsunami: { plural: 'Tsunamis', color: '#35d9e0',
    advice: 'On that coast, do what local officials say. Waves can keep coming for hours, and the first is often not the largest.' },
  storm: { plural: 'Storms', color: '#9fdcff',
    advice: 'Finish getting ready before the wind rises, and stay away from the coast.' },
  flood: { plural: 'Floods', color: '#5ab4ff',
    advice: 'Don’t walk or drive through moving water.' },
  fire: { plural: 'Wildfires', color: '#ff9548',
    advice: 'Smoke travels much further than the flames.' },
  drought: { plural: 'Droughts', color: '#e2c98f',
    advice: 'Slow, but serious for water and crops.' },
  outage: { plural: 'Internet outages', color: '#c3b5ff',
    advice: 'Card payments may be down too. Calls and texts may still work.' },
  weather: { plural: 'Severe weather', color: '#e9eef6',
    advice: 'Alerts differ from one county to the next. If you are there, look at the ones for your own place.' },
  iceberg: { plural: 'Icebergs', color: '#b4f1ff',
    advice: 'For planning, not for navigation. Only the largest around Antarctica are here, and smaller pieces drift around them unseen.' },
  solar: { plural: 'Solar storms', color: '#d4f55b',
    advice: 'It can’t hurt you. Power lines, GPS and long-range radio feel it.' },
};

const isObject = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);
const text = (v: unknown) => (typeof v === 'string' ? v : '');
const number = (v: unknown) => (typeof v === 'number' && Number.isFinite(v) ? v : undefined);
const date = (v: unknown) => {
  const at = new Date(text(v));
  return Number.isNaN(at.getTime()) ? undefined : at;
};

/** What the server said, without anything that this page can't read. */
export function readWorld(json: unknown): World {
  if (!isObject(json) || !Array.isArray(json.events)) throw new Error('Not a picture of the world');
  const now = date(json.now) ?? new Date();
  const sources = (Array.isArray(json.sources) ? json.sources : []).filter(isObject);
  const nameOf = new Map<string, string>();
  for (const source of sources) {
    for (const kind of Array.isArray(source.kinds) ? source.kinds : []) nameOf.set(text(kind), text(source.name));
  }
  const heard = sources.map((s) => date(s.ok)).filter((d) => d !== undefined);
  const events: WorldEvent[] = [];
  for (const e of json.events) {
    if (!isObject(e)) continue;
    const kind = text(e.kind) as Kind;
    const lat = number(e.lat), lon = number(e.lon), from = date(e.from);
    if (!Object.hasOwn(kinds, kind) || lat === undefined || lon === undefined || !from) continue;
    if (Math.abs(lat) > 90 || Math.abs(lon) > 180) continue;
    const url = text(e.url);
    events.push({
      id: text(e.id), kind, name: text(e.name), lat, lon, from, at: date(e.at) ?? from,
      level: Math.min(3, Math.max(1, Math.trunc(number(e.level) ?? 1))),
      till: date(e.till),
      facts: isObject(e.facts) ? e.facts : {},
      url: url.startsWith('https://') ? url : undefined,
      source: text(e.source) || (nameOf.get(kind) ?? ''),
      count: 1,
    });
  }
  return {
    now,
    checked: heard.length ? new Date(Math.min(...heard.map(Number))) : undefined,
    silent: sources
      .filter((s) => { const ok = date(s.ok); return !ok || now.getTime() - ok.getTime() > 2 * hour; })
      .map((s) => text(s.name)),
    events,
  };
}

const minute = 60_000, hour = 60 * minute, dayLong = 24 * hour;

/** What goes on now, and the earthquakes of the week: what one did isn't over in a minute. */
export function goingOn(world: World): WorldEvent[] {
  const now = world.now.getTime();
  const on = world.events.filter((e) => e.from.getTime() <= now && (!e.till || e.till.getTime() > now));
  return [...on.filter((e) => e.kind !== 'fire'), ...groupFires(on.filter((e) => e.kind === 'fire'))]
    .sort((a, b) => rank(b, world.now) - rank(a, world.now));
}

const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const dayAndMonth = (at: Date) => `${at.getUTCDate()} ${months[at.getUTCMonth()]}`;
const two = (n: number) => String(n).padStart(2, '0');
export const utcClock = (at: Date) => `${two(at.getUTCHours())}:${two(at.getUTCMinutes())}`;
const commas = (n: number) => Math.round(n).toString().replace(/\B(?=(\d{3})+$)/g, ',');

export function ago(ms: number): string {
  const of = (n: number, what: string) => `${n} ${what}${n === 1 ? '' : 's'} ago`;
  if (ms < minute) return 'Just now';
  if (ms < hour) return of(Math.floor(ms / minute), 'minute');
  if (ms < 36 * hour) return of(Math.floor(ms / hour), 'hour');
  return of(Math.round(Math.floor(ms / hour) / 24), 'day');
}

const places = (e: WorldEvent) => e.name.split(', ').filter(Boolean);
const alerts = (e: WorldEvent) => Math.trunc(number(e.facts.alerts) ?? 0);

function inPlaces(what: string, e: WorldEvent): string {
  const all = places(e);
  if (!all.length) return what;
  return all.length > 2 ? `${what} across ${all.length} countries` : `${what} in ${all.join(' and ')}`;
}

function alertsTitle(e: WorldEvent): string {
  const [first, second, ...more] = places(e);
  const where = !first ? '' : !second ? `, ${first}` : more.length ? `, ${first} and ${more.length + 1} more` : `, ${first} and ${second}`;
  const what = text(e.facts.what) || 'Weather alert';
  return `${what}${alerts(e) < 2 ? '' : what.endsWith('ch') ? 'es' : 's'}${where}`; // watches, warnings
}

function alertsDetail(e: WorldEvent): string {
  const n = alerts(e), until = date(e.facts.until), all = places(e);
  return [
    n < 2 ? 'One official alert' : `${n} official alerts`,
    until && `${n < 2 ? '' : 'the last '}until ${dayAndMonth(until)} ${utcClock(until)} UTC`,
    all.length > 2 && `for ${all.slice(0, -1).join(', ')} and ${all.at(-1)}`,
  ].filter(Boolean).join(', ');
}

const solarWords = ['', 'Minor', 'Moderate', 'Strong', 'Severe', 'Extreme'];
const g = (e: WorldEvent) => Math.min(5, Math.max(0, Math.trunc(number(e.facts.g) ?? 0)));

export function title(e: WorldEvent): string {
  switch (e.kind) {
    case 'quake': return `Magnitude ${number(e.facts.magnitude)?.toFixed(1) ?? 'unknown'}`;
    case 'eruption': return e.name || 'A volcano';
    case 'iceberg': return `Iceberg ${e.name}`.trim();
    case 'tsunami': {
      const state = text(e.facts.state);
      return ['warning', 'threat', 'advisory', 'watch'].includes(state)
        ? `Tsunami ${state}, ${e.name}` : `Possible tsunami, ${e.name}`;
    }
    case 'storm': return `Cyclone ${e.name}`.trim();
    case 'flood': return alerts(e) > 0 ? alertsTitle(e) : inPlaces('Flood', e);
    case 'weather': return alertsTitle(e);
    case 'drought': return inPlaces('Drought', e);
    case 'outage': return inPlaces('Internet outage', e);
    case 'solar': return g(e) ? `${solarWords[g(e)]} solar storm (G${g(e)})` : 'Solar storm';
    case 'fire': return e.count > 1 ? `${e.count} large fires` : inPlaces('Large fire', e);
  }
}

const compass: Record<string, string> = {
  N: 'north', NNE: 'north-east', NE: 'north-east', ENE: 'north-east',
  E: 'east', ESE: 'south-east', SE: 'south-east', SSE: 'south-east',
  S: 'south', SSW: 'south-west', SW: 'south-west', WSW: 'south-west',
  W: 'west', WNW: 'north-west', NW: 'north-west', NNW: 'north-west',
};

/** What is known about it, in a line. */
export function detail(e: WorldEvent): string {
  const f = e.facts;
  switch (e.kind) {
    case 'quake': {
      const depth = number(f.depthKm);
      return [e.name, depth !== undefined && `${Math.round(depth)} km deep`].filter(Boolean).join(', ');
    }
    case 'eruption': {
      const year = number(f.sinceYear);
      if (year !== undefined) {
        const since = year < 1800 ? 'for centuries' : `since ${year}`;
        return `Erupting on and off ${since}`;
      }
      const top = number(f.ashTopM), moves = compass[text(f.ashMoves)];
      return [
        top !== undefined && `Ash up to ${(top / 1000).toFixed(1)} km${moves ? `, drifting ${moves}` : ''}`,
        text(f.alert) && `USGS alert level ${text(f.alert)}`,
      ].filter(Boolean).join('. ') || 'Erupting';
    }
    case 'iceberg': {
      const long = number(f.longKm), wide = number(f.wideKm), area = number(f.areaKm2);
      return [
        long !== undefined && wide !== undefined && `${Math.round(long)} by ${Math.round(wide)} km`,
        area !== undefined && `${commas(area)} km² of ice`,
      ].filter(Boolean).join(', ') || 'Large enough to have a name';
    }
    case 'storm': {
      const wind = number(f.windKmh), near = text(f.near);
      return [wind ? `Winds up to ${Math.round(wind)} km/h` : 'Tropical cyclone', near && `near ${near}`]
        .filter(Boolean).join(', ');
    }
    case 'flood': return alerts(e) > 0 ? alertsDetail(e) : 'Flooding reported';
    case 'weather': return alertsDetail(e);
    case 'drought': {
      const area = number(f.areaKm2), all = places(e);
      return [area && `${commas(area)} km² affected`, all.length > 2 && `including ${all.slice(0, 3).join(', ')}`]
        .filter(Boolean).join(', ') || 'Crops and water affected';
    }
    case 'fire': {
      const burnt = number(f.hectares);
      const size = burnt ? `${commas(burnt)} hectares burnt` : '';
      return e.count > 1 ? [e.name, size].filter(Boolean).join(', ') : size || 'Burning';
    }
    case 'outage': {
      const left = number(f.left);
      return left === undefined
        ? 'Much of it can’t be reached' : `Only ${Math.round(left)}% of its usual networks can be reached`;
    }
    case 'tsunami': {
      const m = number(f.magnitude), says = text(f.says).replace(/\.$/, '');
      const ended: Record<string, string> = {
        cancelled: 'Cancelled by the warning centre. Local officials say when it is safe to go back',
        passed: 'The warning centre says the threat has passed. Local officials say when it is safe to go back',
        silent: 'No newer word from the warning centre. Local officials know more',
      };
      const state: Record<string, string> = {
        open: 'The warning centre is still working out whether there is one',
        watch: 'The warning centre says one may come',
      };
      return [
        m !== undefined && `After a magnitude ${m.toFixed(1)} earthquake`,
        ended[text(f.ended)] ?? (says || state[text(f.state)] || 'Dangerous waves are possible on coasts nearby'),
      ].filter(Boolean).join('. ');
    }
    case 'solar':
      if (g(e) >= 4) return 'Power cuts are possible, and GPS and radio can fail';
      if (g(e) === 3) return 'Lights may flicker, and GPS and radio may be less reliable';
      return 'Northern and southern lights, further from the poles than usual';
  }
}

/** How long ago, or since when. */
export function when(e: WorldEvent, now: Date): string {
  const since = now.getTime() - e.from.getTime();
  if (e.kind === 'quake') return ago(since);
  if (e.kind === 'tsunami' || e.kind === 'outage') return `Began ${ago(since).toLowerCase()}`;
  if (e.kind === 'iceberg') return `Last seen ${dayAndMonth(e.at)}`;
  if (e.kind === 'eruption' && e.facts.sinceYear !== undefined) return `Last confirmed ${dayAndMonth(e.at)}`;
  if (e.kind === 'eruption' && since >= 6 * dayLong) return 'For a week or longer';
  return `Since ${dayAndMonth(e.from)}`;
}

/** The strong and the recent first. */
export function rank(e: WorldEvent, now: Date): number {
  const { level } = e;
  switch (e.kind) {
    case 'quake':
      return (number(e.facts.magnitude) ?? 0) * 13 + (level - 1) * 4
        - Math.max(0, now.getTime() - e.from.getTime()) / dayLong * 8;
    case 'tsunami': return 85 + level * 12;
    case 'storm': return 70 + level * 8;
    case 'eruption': return e.facts.sinceYear !== undefined ? 36 : 50 + level * 10;
    case 'drought': return 40 + level * 5;
    case 'flood': return (alerts(e) > 0 ? 26 : 35) + level * 12;
    case 'outage': return 44 + level * 12;
    case 'fire': return 38 + (e.count > 1 ? Math.min(28, e.count) : level * 6);
    case 'weather': return 30 + level * 9 + Math.min(6, alerts(e) / 8);
    case 'solar': return 34 + level * 12;
    case 'iceberg': return 8 + level * 4;
  }
}

/** The way from one longitude to another, the short way round. */
const lonFrom = (a: number, b: number) => ((a - b + 540) % 360 + 360) % 360 - 180;

/** Fires close enough together to be one mark on a globe, the thickest groups first. */
export function groupFires(fires: WorldEvent[]): WorldEvent[] {
  const near = 6;
  const left = new Set(fires);
  const beside = new Map(fires.map((a) => [a, fires.filter(
    (b) => Math.abs(a.lat - b.lat) < near && Math.abs(lonFrom(a.lon, b.lon)) < near)]));
  const groups: WorldEvent[] = [];
  while (left.size) {
    let best: WorldEvent[] = [];
    for (const fire of left) {
      if (beside.get(fire)!.length <= best.length) continue;
      const here = beside.get(fire)!.filter((f) => left.has(f));
      beside.set(fire, here);
      if (here.length > best.length) best = here;
    }
    for (const fire of best) left.delete(fire);
    groups.push(best.length === 1 ? best[0] : together(best));
  }
  return groups;
}

function together(fires: WorldEvent[]): WorldEvent {
  const countries = new Map<string, number>();
  for (const { name } of fires) {
    const country = name.split(', ')[0];
    countries.set(country, (countries.get(country) ?? 0) + 1);
  }
  const mean = (of: (f: WorldEvent) => number) => fires.reduce((sum, f) => sum + of(f), 0) / fires.length;
  const [first] = fires;
  return {
    ...first,
    id: `fires:${fires.map((f) => f.id).sort()[0]}`,
    count: fires.length,
    name: [...countries].sort((a, b) => b[1] - a[1]).slice(0, 3).map(([name]) => name).join(', '),
    lat: mean((f) => f.lat),
    lon: lonFrom(first.lon + mean((f) => lonFrom(f.lon, first.lon)), 0),
    level: fires.length > 9 ? 2 : Math.max(...fires.map((f) => f.level)),
    from: new Date(Math.min(...fires.map((f) => f.from.getTime()))),
    facts: { hectares: fires.reduce((sum, f) => sum + (number(f.facts.hectares) ?? 0), 0) },
    // The page of one fire says little about ninety.
    url: 'https://www.gdacs.org/',
  };
}

/** The spot over which most of it can be seen at once, the grave counting more. */
export function busiest(events: WorldEvent[]): [number, number] {
  const rad = Math.PI / 180;
  const balls = events.map(({ lat, lon, kind, level }) => {
    const flat = Math.cos(lat * rad);
    const weight = kind === 'quake' ? level - 0.8 : level;
    return { at: [flat * Math.cos(lon * rad), flat * Math.sin(lon * rad), Math.sin(lat * rad)], weight };
  });
  let best: [number, number] = [-40, 18], most = 0;
  events.forEach(({ lon, lat }, i) => {
    const [x, y, z] = balls[i].at;
    const seen = balls.reduce((sum, b) => sum + b.weight * Math.max(0, x * b.at[0] + y * b.at[1] + z * b.at[2]), 0);
    if (seen > most) [most, best] = [seen, [lon, lat * 0.7]];
  });
  return best;
}

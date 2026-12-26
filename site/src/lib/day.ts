/**
 * The practice afternoon at the top of the home page: a fire in the hills,
 * the wind, and what Holdfast would say at each minute.
 *
 * The three answers and their wording are the app's own
 * (lib/outlook/outlook_text.dart), so the page can't promise a sentence that
 * the app wouldn't say.
 */

/** Minutes after 1 PM. */
export const day = { reported: 40, arrives: 240, end: 360, opening: 105 } as const;

export type State = 'clear' | 'soon' | 'now';

export interface Answer {
  state: State;
  headline: string;
  advice: string;
}

export function clock(minutes: number): string {
  const all = 13 * 60 + Math.round(minutes);
  const hour = Math.floor(all / 60);
  return `${((hour + 11) % 12) + 1}:${String(all % 60).padStart(2, '0')} ${hour < 12 ? 'AM' : 'PM'}`;
}

export function lasting(minutes: number): string {
  const all = Math.max(1, Math.round(minutes));
  if (all < 60) return `${all} min`;
  const rest = all % 60;
  return `${Math.floor(all / 60)} h${rest === 0 ? '' : ` ${String(rest).padStart(2, '0')} min`}`;
}

export function answer(minutes: number): Answer {
  if (minutes < day.reported) {
    return {
      state: 'clear',
      headline: 'Nothing near you',
      advice: 'No hazard on the map reaches you in the next six hours.',
    };
  }
  if (minutes < day.arrives) {
    return {
      state: 'soon',
      headline: `Smoke reaches you in ${lasting(day.arrives - minutes)}`,
      advice: `About ${clock(day.arrives)}, at the wind reported. Leave before then, or get indoors and shut the windows.`,
    };
  }
  return {
    state: 'now',
    headline: 'You are in the smoke',
    advice: 'Go indoors and shut the windows. If the fire is coming your way, leave now.',
  };
}

/** The picture is 1440 by 760. Where things stand in it. */
export const fire = { x: 892, y: 470 };
export const home = { x: 1206, y: 566 };

/** The sun goes down to the right, as it does when you look south. */
export function sun(minutes: number): { x: number; y: number } {
  const t = minutes / day.end;
  return { x: 800 + 560 * t, y: 96 + 330 * t * t };
}

export interface Puff {
  x: number;
  y: number;
  r: number;
}

const puffs = 36;

/** The cloud: every puff leaves the fire in its turn, drifts and grows. */
export function smoke(minutes: number): Puff[] {
  const speed = (home.x - 60 - fire.x) / (day.arrives - day.reported);
  const all: Puff[] = [];
  for (let i = 0; i < puffs; i++) {
    const age = minutes - day.reported - i * 9.5;
    if (age <= 0) break;
    // The same wobble every time, so that going back shows the same cloud.
    const wobble = Math.sin(i * 12.9898) * 43758.5453;
    const chance = wobble - Math.floor(wobble);
    const x = fire.x + age * speed;
    const rise = 78 * (1 - Math.exp(-age / 34));
    all.push({
      x: Math.round(x),
      y: Math.round(fire.y - 18 - rise + (chance - 0.5) * 34 + Math.max(0, age - 80) * 0.95),
      r: Math.round(9 + Math.min(age, 210) * 0.27 + chance * 11),
    });
  }
  return all;
}

export function smokePath(minutes: number): string {
  return smoke(minutes)
    .map(({ x, y, r }) => `M${x - r} ${y}a${r} ${r} 0 1 0 ${2 * r} 0a${r} ${r} 0 1 0 ${-2 * r} 0`)
    .join('');
}

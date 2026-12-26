/**
 * The Holdfast server the live parts of the site ask. Set when the site is
 * built (PUBLIC_MAP_SERVER=https://...); without one, they say that they have
 * no live picture instead of asking somebody else.
 */
import { readWorld, type World } from './world';
import { readOutline, type Outline } from './outline';
import outlineFile from '../../../assets/world/outline.bin?url';

const server: string = import.meta.env.PUBLIC_MAP_SERVER ?? '';

export async function fetchWorld(): Promise<World> {
  if (!server) throw new Error('This copy of the site has no server');
  const answer = await fetch(`${server}/v1/world`, { signal: AbortSignal.timeout(12_000), credentials: 'omit' });
  if (!answer.ok) throw new Error(`The server said ${answer.status}`);
  return readWorld(await answer.json());
}

let outline: Promise<Outline> | undefined;
export const fetchOutline = () =>
  (outline ??= fetch(outlineFile).then((r) => r.arrayBuffer()).then(readOutline));

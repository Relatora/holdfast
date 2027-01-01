/** After a build: every link and file on the site's own pages exists, and nothing is loaded from elsewhere. */
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const dist = new URL('../dist/', import.meta.url).pathname.replace(/^\/(\w:)/, '$1');
const pages = readdirSync(dist, { recursive: true }).map(String).filter((f) => f.endsWith('.html'));
const wrong = [];
for (const page of pages) {
  const html = readFileSync(join(dist, page), 'utf8');
  const ids = new Set([...html.matchAll(/\sid="([^"]+)"/g)].map((m) => m[1]));
  // The app in the browser counts from its own folder.
  const base = html.match(/<base href="([^"]+)"/)?.[1] ?? '/';
  const said = [...html.matchAll(/<(\w+)([^>]*)>/g)].flatMap(([, tag, rest]) =>
    [...rest.matchAll(/\s(href|src|srcset)="([^"]*)"/g)].map(([, name, value]) => [tag, name, value]));
  for (const [tag, name, value] of said) {
    for (const link of name === 'srcset' ? value.split(',').map((s) => s.trim().split(' ')[0]) : [value]) {
      if (/^https:/.test(link)) {
        if (tag !== 'a') wrong.push(`${page}: loads ${link}`);
      } else if (link.startsWith('#')) {
        if (!ids.has(link.slice(1))) wrong.push(`${page}: no ${link}`);
      } else {
        const file = join(dist, link.startsWith('/') ? '' : base, link.split('#')[0]);
        if (!existsSync(link.endsWith('/') ? join(file, 'index.html') : file)) wrong.push(`${page}: no ${link}`);
      }
    }
  }
}
console.log(wrong.join('\n') || `${pages.length} pages, every link leads somewhere`);
process.exitCode = wrong.length ? 1 : 0;

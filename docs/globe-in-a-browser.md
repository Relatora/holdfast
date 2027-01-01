# The globe in a browser

Measured with `tool/centre_speed.dart`: the command centre with the 245 events
of 31 December 2026, in Edge without a window, WebAssembly, on a gaming laptop
with an RTX 3070 and a 60 Hz screen. Pictures a second, and the longest gap
between two of them. The slower processor is the browser's own simulation.

| | Before | Now | Before, processor 4× slower | Now, 4× slower | Now, phone size, 4× slower |
|---|---|---|---|---|---|
| Size of the view | 1366 × 768 | 1366 × 768 | 1366 × 768 | 1366 × 768 | 390 × 800 |
| At rest | 29, 41 ms | 28, 41 ms | 22, 80 ms | 29, 71 ms | 18, 74 ms |
| Turned by hand | 57, 55 ms | 56, 63 ms | **21**, 73 ms | **34**, 62 ms | 50, 31 ms |
| Patrol | 34, 63 ms | 34, 68 ms | 22, 225 ms | 29, 153 ms | 20, 599 ms |
| Replaying the week | 55, 44 ms | 55, 38 ms | **12**, 112 ms | **38**, 117 ms | 49, 108 ms |
| Unrolling | 38, 40 ms | 38, 41 ms | 20, 72 ms | 32, 80 ms | 32, 73 ms |

At rest it draws thirty pictures a second on purpose, to spare the battery, and
on patrol it rests at every stop.

What made the difference, for every platform:

- **The night, the ice and the unrolling sheet** lie on a net of 7,381 places.
  Each was worked out with its own sines, twice a picture. The net now lies
  straight under the view, so that a whole column or row shares them, and both
  use the same one. See [`globe_net.dart`](../lib/centre/globe/globe_net.dart).
  A picture of the turning globe takes the processor 4.5 ms, from 9.4.
- **The replay** built the lists and panels again for each picture. They now
  follow four times a second, and only the globe goes on in between: 2.1 ms,
  from 12.2.

What is left is the outlines, which are still projected again while the globe
turns, and the long gap when the lists follow on a slow processor.

Not measured: Firefox, Safari, a real phone, and a real slow computer.

## Serving it

- `tool/build_web.sh` builds the website with the app in it. The map server
  serves the result.
- Two threads need the headers `Cross-Origin-Opener-Policy` and
  `Cross-Origin-Embedder-Policy`, and an address that starts with https (or
  localhost). Without them it draws on one, and is slower.
- Opening it loads about 13 MB without compression, so public pages should not be
  part of it, and whatever serves it in public should compress.

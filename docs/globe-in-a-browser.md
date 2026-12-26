# The globe in a browser

Measured on 26 December 2026 with `tool/centre_speed.dart`: the command centre
with that morning's 150 events, on a gaming laptop with a 60 Hz screen. Pictures a
second, and the longest gap between two of them.

| | Windows app | Browser (WebAssembly) | Browser (JavaScript) | Browser, processor 4× slower |
|---|---|---|---|---|
| Size of the view | 1265 × 683 | 1890 × 985 | 1890 × 985 | 1366 × 768 |
| At rest | 61, 22 ms | 57, 21 ms | 57, 24 ms | 57, 30 ms |
| Turned by hand | 61, 22 ms | 56, 48 ms | 57, 25 ms | **30**, 62 ms |
| Patrol | 60, 30 ms | 56, 48 ms | 56, 56 ms | 49, 154 ms |
| Replaying the week | 59, 22 ms | 56, 34 ms | 47, 78 ms | **14**, 103 ms |
| Unrolling | 61, 22 ms | 56, 37 ms | 58, 37 ms | 46, 54 ms |

The browser was Edge without a window, WebAssembly on the built-in AMD graphics did
as well as on the NVIDIA card, and the slower processor is Edge's own simulation.

What it says:

- It is the same drawing code, so it looks the same. A good computer shows no
  difference worth the name.
- The work is in the processor, not the graphics: every outline is projected
  again for each picture. A slow computer gets a choppy replay. Before the web
  version is public, that needs fewer points while the globe moves, or the
  projection done on the graphics chip.
- WebAssembly is the one to publish. Its threads need the headers
  `Cross-Origin-Opener-Policy` and `Cross-Origin-Embedder-Policy`.
- The whole app opens in a browser too. A first visit loads about 3.8 MB
  compressed, so public pages should not be part of it.

Not measured: a phone's browser, Safari, Firefox, and a real slow computer.

# Offline maps for any area on Earth

Status: approved, 24 December 2026. Steps 1 to 3 are done: the server
prepares any area, and passed the stress test (see "Results so far").

## Why

Online, the map covers the world. Offline, it covers 80 named regions:

| Region | Map | Places | Directions |
|---|---|---|---|
| 5 cities in Canada | yes | yes | yes |
| Canadian provinces and territories, US states | yes | yes | no |
| Mexico, Oceania | yes, as one large map | no | no |
| Everywhere else | no, too large to prepare | no | no |

Directions need a prepared city even with a connection. Holdfast should work
the same for everybody, so people should be able to pick any place on Earth
and get the map, the places and the directions.

The public Overpass servers, where streets and places come from now, also
[ask apps not to use them as a backend](https://dev.overpass-api.de/overpass-doc/en/preface/commons.html).

## What people see

- **Save this area** on the map, and in Get a map. A circle shows what it
  covers: 25, 50 or 100 km around a point. The size in MB is shown first.
- An area nobody has asked for has to be prepared. The app says so, shows its
  place in the queue, and goes on when it is closed and opened again.
- Online, asking for directions where nothing is saved offers the streets for
  that area, with their size.
- The 80 named regions stay, and so do maps people already have.

## How it works

### One grid of squares, shared by everybody

The world is divided into the squares of web map zoom 9: 78 km across at the
equator, 64 km at Tokyo, 49 km at London. An area is the squares its circle
touches. A square is prepared once and is then the same file for everybody,
so cost follows the places asked for and not the number of people.

Measured on the 24 December 2026 planet build, map only, zoom 9 to 14:

| Area | Squares | Rectangle around them | Cut exactly, zoom 0 to 14 |
|---|---|---|---|
| Tokyo, 100 km | 14 | 189 MB | 182 MB |
| Tokyo, 50 km | 7 | 184 MB | 110 MB |
| Tokyo, 25 km | 3 | 110 MB | |
| London, 100 km | 22 | 346 MB | 291 MB |
| Sarnia, 50 km | 8 | 62 MB | |
| Dhaka, 100 km | | | 39 MB |
| Mongolia, 100 km | | | 2 MB |

The rectangle is an upper bound: the corners the circle doesn't touch aren't
downloaded. The world at zoom 0 to 6 is 45 MB, downloaded once. Zoom 7 and 8
come with each square.

A square has four files: map, places, streets, population. Each has its own
date, so one can be renewed without the others.

### Streets and places from country files

[Geofabrik](https://download.geofabrik.de/) publishes OpenStreetMap by
country and province: free, for any use with credit, renewed daily. Their
index says which files touch a square. The server downloads those, keeps them
while there is room, and reads streets and places from them.

- A square on a border needs the files of both countries. They are read
  together, so a road that crosses stays one road.
- Reading them moves from Python to Go, because files are up to about 1 GB.
  The rules (who may use a road, one-way, passenger track, categories) must
  give the same result: the Go version is compared with the Python one on
  Sarnia and Toronto before it replaces it.
- When several squares wait for the same file, one reading serves them all.

Not chosen:

- **Overture Maps** can be read by area, but it is monthly, and has its own
  road model, so every rule would have to be written again.
- **The whole planet file** (90 GB a week) would have to be read for a
  single village.
- **Our own Overpass server** needs far more than the small server planned.

### Directions across squares

Each edge belongs to the square its middle lies in. Junctions on a boundary
are marked and exist in both squares, with their OpenStreetMap number, which is
how the app joins them, also when the squares were made weeks apart.

A city's streets never have to be in memory at once. Each trip gets a street
map of its own, joined from the squares in the background: every street around
both ends (4 to 40 km, the denser the less), and in between only the roads that
lead somewhere, from motorways down to tertiary roads, and all rails. Squares
that are out of the way aren't read. The result looks like a city's streets to
the rest of the app, so the search for a route is the same for both. (The first
idea was to load squares during the search. That needs a second kind of search,
and a route across Tokyo looks at most squares anyway.)

- No way, or none around a hazard: it looks again with side roads too, and with
  more streets around the ends.
- By train, the streets around stations that are close together are kept as
  well: that is where people change lines on foot.
- While driving, the streets around the car are read before they are needed, so
  that leaving the route gives a new one at once.
- Streets are found by name by reading the names first, and then only the
  streets that match.

### Limits

- One preparation at a time, with a queue. One address can have two areas
  waiting; once there are accounts, one account.
- A square is ready without its population count when that can't be had. Only
  that is tried again a day later.
- Squares are renewed when somebody asks for one older than 30 days, not by
  themselves.
- Country files on the server take at most 10 GB; the oldest goes first. Up to
  three are downloaded side by side, and the next batch's while one is prepared.

## Assumptions to look for outside North America

- Names: search has to find `name`, `name:en` and `int_name`.
- Letters the app's own fonts don't have, also in the browser.
- Voice directions with street names in another language.
- Driving on the left: roundabouts, turning round, the car's side of the road.
- Usual speeds by kind of road, where none is posted.
- Shop chains: the big-box list is North American.
- The date line. Around Fiji a plain rectangle goes the wrong way round the
  Earth: 498 MB instead of a few.

## Stress test: Greater Tokyo

100 km around 35.68, 139.76: very dense streets and rail, another script,
driving on the left, and a real earthquake and tsunami risk. It needs the
country files of Kantō (532 MB) and Chūbu (526 MB), and for the northernmost
square also Tōhoku (315 MB).

The server part runs with 2 processor cores and 4 GB of memory, like the
smallest server we would rent.

| Measured | Passes when |
|---|---|
| Preparing all 14 squares, from nothing | under 30 minutes |
| Memory on the server | under 3 GB |
| Disk while preparing | under 10 GB |
| What a phone downloads | under 500 MB |
| Search on the phone, first result | under 1 second |
| Driving directions across the whole area | under 3 seconds |
| Extra memory on the phone | under 300 MB |
| 20 routes, squares against one whole network | same length |

If the server misses, the next size up costs $5.44 Canadian a month more. If
the phone misses, squares get smaller (zoom 10) before anything else changes.

Four more places, each for one thing Tokyo doesn't show:

- **London**: the largest map of those measured.
- **Sarnia and Port Huron**: two countries, and results to compare with today.
- **Mongolia**: almost nothing there; empty squares have to be fine.
- **Taveuni, Fiji**: on the date line.

## Results so far

Greater Tokyo on a running server, 24 December 2026, with 2 processor cores
for the streets:

| | Limit | Measured |
|---|---|---|
| Preparing all 14 squares | 30 minutes, from nothing | 14 minutes, with two of the three country files already there |
| Memory, all processes together | 3 GB | 2.2 GB |
| Disk while preparing | 10 GB | 1.7 GB |
| What a phone downloads | 500 MB | 350 MB: map 190, streets 100, world 45, places 15 |
| Routes, squares against one whole network | same length | the same in all 18 that connect; 2 more connect in neither |

- The work itself takes 2 minutes. The rest is waiting: Geofabrik sent the
  third country file at 0.45 MB a second, 315 MB in 11.5 minutes. The server
  fetched one file after another then, which from nothing would have taken
  about 45 minutes. It now fetches them side by side; two at once came at 0.65
  MB a second each. From nothing that should be 15 to 20 minutes, which hasn't
  been measured.
- That third file, Tōhoku, changed nothing: the square that asked for it has
  only sea on that side. The outlines can't tell before the download.
- Once the country files are there, a second area nearby takes a minute or two.
- The population counts are missing: their server was away. Squares go without.
- Files go out uncompressed. Compressing streets and places would save a phone
  about 50 of the 350 MB.
- Given the same data as the Python tool, the streets of Sarnia are identical
  to the byte. In Ottawa 6 of 395,152 edges and in Toronto 13 of 1,252,085 keep
  another, equally good bend.
- In central Tokyo (Shinjuku and Shibuya) the country file gives the same as the
  live Overpass server: 36,161 stretches of street, 1,159 km, and 1,706 places,
  a few of them 10 cm away.
- The streets of the square with the middle of Tokyo are 40 MB, more than all of
  Toronto's (23 MB). Whether a phone copes is the main question left.

Directions in the app, on a PC, for trips of up to 206 km:

| | Limit | Measured |
|---|---|---|
| Driving, from asking to the route | 3 seconds | up to 1.5 seconds |
| By train | | up to 2.4 seconds |
| From one way of travelling to another, except to the train | | under 0.6 seconds |
| Extra memory | 300 MB | 85 to 150 MB; all of Tokyo at once takes 470 |
| 80 random trips, squares against one whole network | same length | the same in all |

What leaving out side streets costs, against the whole network, on the trips
that have a way: driving, 18 of 19 the same and one 0.4% longer; walking, 21 of
22 the same and one 0.3% longer; by train, all 14 the same; by bike, up to 1.8%
longer.

### On a phone

Measured on 2026-12-24 with 0.23.0 on a Galaxy S25 Ultra, with 50 km around
Tokyo saved, from recordings of its screen. "First" is with no streets read yet.

| | Limit | Measured |
|---|---|---|
| Download over Wi-Fi | 500 MB | 304 MB, on the phone within 32 s |
| By car, 66 km, first | 3 s | 1.4 s |
| By train, 160 km, first | 3 s | 2.2 s |
| By train, 44 km, after the same trip by car | 3 s | 1.6 s |
| Memory for a trip's streets, everything but graphics | 300 MB | 130 MB |
| Search for a place, first result | 1 s | 0.1 s |
| Preview of a drive | | 60 frames a second, none late in the last 126 |

The whole app is larger: 550 MB with the map open, up to 850 MB in the
preview, and 1.0 to 1.1 GB for a moment as the menu closes and the route comes
up. Most of that is graphics memory, not streets (#245).

It also showed that the map around a saved area stayed blank after the
connection came back (#244), and that streets can only be found by the letters
on their signs (step 7).

Still to measure: a search for a street, the memory while driving when the
streets ahead are read before the last ones are let go, and the first new
route after that, which holds up the screen. They need a real or pretend drive
through a saved area.

### Other places

On the running server and a PC, 24 December 2026. London was left out: what it
would add is mostly its size. Its map alone is 354 MB for 100 km, so a phone
would download about 500 MB, right at the limit.

| | Ready, downloads included | Files for the phone, without the world | Directions |
|---|---|---|---|
| Sarnia and Port Huron, 50 km | 8.5 minutes, from three files of 1.7 GB together | 52 MB | over the bridge and on to Mount Clemens: right |
| Gobi, Mongolia, 100 km | under 10 minutes, behind Sarnia in the queue | 3 MB | right; the nearly empty squares are fine |
| Taveuni, Fiji, 50 km | about 1 minute | 3 MB | right on each side of the date line, **none across it** (#248) |

The server took 2.1 GB of memory at most, for Sarnia. Population counts are
still missing where they weren't here already: their server is still away.

All of Ontario, to see how far one map can go: its 517 squares hold 69 MB of
streets, made in 19 seconds. The trips below were planned from nothing on a PC,
reading included, and took the app no more memory than one across Tokyo.

| By car | Length | Time to plan |
|---|---|---|
| Windsor to Toronto | 372 km | 1.1 s |
| Windsor to Ottawa | 805 km | 1.5 s |
| Toronto to Thunder Bay | 1,279 km | 1.5 s |
| Windsor to Kenora | 2,084 km | 1.3 s |

So directions for a whole province are possible. What is missing is a way to
save one: the app offers circles of up to 100 km.

To repeat it, see `TestArea` and `TestAreaRoutes` in `server/osm/area_test.go`.

## Cost

Storage at $0.0265 Canadian per GB each month. If every place on Earth were
asked for, about 210 GB (an estimate from Toronto's files), under $6.

## Order

1. The reader in Go, compared with today's on Sarnia and Toronto.
2. Squares on the server: preparing, queue, limits.
3. The stress test on the server side. **Stop here if it misses.**
4. Saving an area in the app, and the map and places from squares. *Done.*
   Places of all its squares are read as one list, so that a search
   covers the whole area: 80,000 places around Tokyo take 0.6 s on a PC.
5. Directions across squares. *Done.* Areas saved before this get their streets
   as an update.
6. The stress test on a phone, and the other four places.
7. Names, letters, voice and driving on the left.

It doesn't depend on sign-in. Files are served from the map server until
there is storage at Cloudflare.

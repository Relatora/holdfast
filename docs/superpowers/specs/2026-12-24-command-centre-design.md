# The command centre

A desktop window for watching the whole world: a turning globe with every
large hazard on it, and Holdfast's own map one step below it. Approved from an
interactive sample on 24 December 2026.

## Who sees it

A desktop (Windows, or a desktop browser) with a window at least 1100 by 640.
A phone, a tablet and a small window keep the app they have. A switch in
Settings opens the app on the map instead of the globe.

## Two views, one app

| View | What it is |
|---|---|
| The world | The globe, with the panels around it |
| My area | `HomeScreen`, as it is, under the centre's bar |

`HomeScreen` is built once and kept, by a global key, whichever view is on
and however the window is resized: a half-made report, a route or a drive is
never lost. While the globe covers it, it has no keyboard focus and no
tickers. A warning about where you are is not spent behind the globe: the
centre switches to My area, and the warning plays there.

The bar's Report, Nearest, Way out and Directions go to My area and start
there. A report has to say which street, and a click on a globe is out by
fifty kilometres, so reports are placed on the map and not on the globe.
Zooming in on the globe far enough lands on the map at that spot.

## Where the world comes from

The server reads the feeds and serves one picture, `GET /v1/world`: what is
going on, and the past week for the replay. It is separate from the hazard
log on purpose. The log goes to every phone, and is what warnings and
directions are worked out from; a drought across thirteen countries, drawn as
one point, must not turn a route or fill a screen.

| Kind | Source | Terms |
|---|---|---|
| Earthquakes, 4.5 and up | USGS | Public domain |
| Eruptions | Volcanic ash warnings of the world's air traffic authorities, from the US Aviation Weather Center; volcano alert levels from USGS | Public domain |
| Storms, floods, droughts, large fires | GDACS, of the UN and the European Commission | Open access; no licence stated. Get it in writing before charging for the app |
| Fires in Canada and the US | Already in the hazard log | |
| People's reports | Already in the hazard log | |

- GDACS gives at most a hundred events a request and shuffles its pages, so
  each day of the week is asked for by itself, page after page until one comes
  back empty, and events are told apart by id. A sweep with any failure in it
  changes nothing: the last whole one stands.
- GDACS repeats the earthquakes; those are left out.
- Each source has its own time of last success, and the panel says when one
  is out of date.
- The app keeps the last picture, and shows it with its age when offline.

## On the globe

- A `CustomPainter`: globe that unrolls into a flat map. Land is drawn as
  polygons, from outlines made by `tool/world_outline.py`.
- One moving picture for each kind. Fires close together are one marker with
  a count, and fires the agencies already list are not counted twice.
- Day and night, borders, names and small earthquakes can be switched off.
- No animation with reduced motion or battery saver, or while out of sight.
- Red only in night vision.

## Around it

- **Left:** the thing to watch, in the colour of how serious it is, and the
  kinds you watch: drag to arrange, an eye to hide.
- **Right:** details, happening now, near you, and sources. Drag to arrange.
- **Bottom:** the past week. Drag or play it.
- **Patrol:** a tour of the largest events, hands off.
- **Ctrl K:** finds events, places and every action.

Orders are kept in `AppSettings`, so other platforms can use them later.
Every arrangement can be made with the arrow keys as well.

## Not in this

Operator mode, accounts, internet outages, and worldwide eruptions on phones.
Each is its own piece of work. The sample's made-up events don't ship.

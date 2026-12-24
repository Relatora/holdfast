# Internet outages, eruptions on phones, and your own order

Approved 2026-12-24. Three pieces towards 0.21.0, each with its own issue and
pull request.

## Your own order

Two orders can be set, each on a screen of its own with a way back to the
usual one: the report buttons, and the kinds of hazard under "Hazards".

- Arranging is never done on the live tiles. Reporting stays two taps, and a
  finger that slips while reporting must not move anything.
- The report buttons have two orders, everyday and driving. What is put in the
  first eight is on the first screen; the rest follow under "More". Whatever
  the order, every kind is there once.
- Drills always use the usual order: they point at the buttons.
- The order is for finding things. It never changes what is warned of first,
  nor what the car says.
- Orders are kept as names, so a kind added in a later version goes to the end
  instead of getting lost.

## Eruptions

The server already knows of them, for the command centre. Now they also go
into the hazard log, which reaches every phone and offline copy, as the
earthquakes and wildfires do.

- One hazard for each volcano, under an id that doesn't change, by the
  reserved device `volcano`.
- It is placed at the vent. An eruption whose vent isn't known is left to the
  command centre.
- Beyond 300 km from the vent it is distant: on the map, and out of the
  panel's sentence, the counts and the warnings.
- The ash drifts the way the advisory says it does. An advisory that names no
  direction gives no wind, and says so.

## Internet outages

### What tells us

The RIPE NCC's Routing Information Service: collectors that note which
networks the large networks around them have a route to. Its data may be used
commercially, with credit (its logo, a link and its own description). The
grant can be withdrawn, so the feed can be switched off (`OUTAGES=off`) and
everything else works without it.

Four small collectors, sixteen neighbours with a full table. The server loads
each table once, then applies the changes published every five minutes, and
counts how many blocks of 256 addresses at least half of the neighbours can
reach, by the country they were given out in.

- **Begins** when a country has under 75% of its usual blocks for ten minutes.
- **Ends** at 90% for ten minutes.
- **Usual** is the median of the last week, kept on disk. It stands still
  during an outage.
- **Says nothing** about countries with fewer than eight blocks, when fewer
  than five neighbours answer, or when a quarter of all countries drop at
  once: that is our own line, not the world's.

Tried on 25 June 2023, from the archive: Syria from 02:00 to 05:30 UTC, as
recorded elsewhere at the time, Iraq's partial shutdown from 01:00 to 05:05,
and nothing else.

Cost: about 120 MB of memory; 220 MB of downloads to start, about 315 MB a day.

### What it can't see

A shutdown that leaves the routes in place, one that is only mobile, a slow
connection, or a single town. That is what people's reports are for.

### Where it goes

Into the worldwide picture, not the hazard log. An outage is a whole country
and not a spot, it must not warn anybody to take shelter or change a route,
and the phones inside it can't hear of it anyway. The command centre shows it
on the globe, and phones in a row of the Hazards list.

### "No internet" as a report

- It has no danger zone, never changes a route, and never colours the panel.
- Made without a connection it waits on the phone, like every report, and goes
  out by itself. The app says so, and how many are waiting.
- One that waited says when it got through: "Offline from 10:05 to 13:40".

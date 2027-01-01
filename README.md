# Holdfast

**An offline survival map for emergencies.** Holdfast shows where to find food, water, tools, medicine, fuel and shelter, lets people flag hazards that the community verifies, and keeps working when the network doesn't.

Built with **Flutter** (one codebase for Android, iOS, Windows, macOS, Linux and web), a small **Go** sync server, and **PostGIS**. Map data comes from **OpenStreetMap**, packaged as **PMTiles** regions.

<p align="center">
  <img src="docs/screenshots/home.jpg" width="200" alt="Home: the panel says in one sentence whether you are safe, under a dial of the next six hours">
  <img src="docs/screenshots/driving.jpg" width="200" alt="Driving: the map tilts towards the horizon, with the next turn above">
  <img src="docs/screenshots/placing.jpg" width="200" alt="Placing an incident: the pin, its cloud and the wind ring">
  <img src="docs/screenshots/night-vision.jpg" width="200" alt="Night vision: the same screen in pure red">
</p>

## What it does

| | |
|---|---|
| **One answer first** | A panel at the bottom says in one sentence whether you are safe where you are. Its colour is the answer: mint when nothing reaches you, amber when something will, red when it has. Drag the sun along the dial above it to see the next six hours, and the clouds on the map move with it. **Way out** plans a drive to a place that stays clear. |
| **More map when you want it** | Tap the arrow under the dial, or pull the panel down, and it gathers itself into a round button in the corner. The button keeps the colour of the answer, and the panel comes back by itself when things get worse or it has something to ask. |
| **Offline maps, any size** | Download a city (Ottawa is 21 MB), any of 65 provinces and states, a country, a continent or the entire planet. Search the list; sizes are measured, not guessed. A region the server doesn't host yet is built on request. Downloads resume after interruption, and an update replaces the old map only once it is safely on the disk. Newer maps come by themselves while the app is open on Wi-Fi: never on mobile data or a hotspot, and not during a trip (Settings can turn it off). |
| **A whole country to drive in** | Egypt comes with its streets, places, house numbers and businesses: Cairo to Aswan, 858 km, is planned without a signal. Its streets are one file divided in squares, and only those of the trip are read, so a phone doesn't have to hold a country in memory. |
| **Supplies by category** | Big-box stores, groceries, hardware, outdoor, medical, drinking water, fuel, shelters, hotels and airports: more than 3,500 places for Ottawa alone, all searchable offline. One tap under the search bar leaves only water, medical help or any other kind on the map, and says where the nearest is when none is in sight. Star places and save searches. |
| **Offline directions** | Walk, bike, drive or take the train, computed on the device from the downloaded road and rail network, in cities and in any area you save, with step-by-step street names. Routes keep clear of reported hazards. |
| **Trips with stops** | Up to nine places on one trip. Drag the whole of it into any order, where it starts and ends included, or have the quickest order worked out on the device. On the road, add or skip a stop, or drag what is still ahead into another order; guidance takes the new way at once. |
| **Any business, offline** | Type a name or what you want: “coffee”, “mechanic”, “starbucks queen street”. Shops, restaurants, hotels, banks, offices and stations come from a small file with each map (all of Ontario is 4 MB; a map from before there was one gets it by itself), so it needs no signal, and what is found there never leaves the device. In every search box and in the car |
| **Home, work and friends** | Search addresses, streets, crossings, businesses and places in one box, also pasted ones with a town and postcode. The closest to you come first, or to home when your location is off. Near a border, places in your own country come before closer ones across it, unless you choose otherwise in Settings. Save home, work and any place under a name of your own, such as “Sam's house”. Saved places stay on the device and work with no signal; so do house numbers, as far as OpenStreetMap has them: one between two known houses is shown about where it must be. With a connection the rest of the world is searched too, by itself when your maps have nothing by that name. That sends the words and where you are, or home if your location is off, rounded to about a kilometre; offline mode sends nothing. |
| **Either name** | Where the map writes another alphabet, places and streets are also found by their English name, without a signal, and both are shown: “tahrir” and “التحرير” find شارع التحرير (Al Tahrir Street). Arabic may be typed without the hamza, the vowels or “ال”. It works wherever somebody has written both names on OpenStreetMap, on areas saved or updated since 0.68. |
| **Open when you get there?** | Search results and place pages say whether a place is open now, and until when. Before a trip to one that will be closed by the time you arrive, Holdfast says so and asks: Cancel, or Continue, which is pressed by itself after ten seconds. On the road it asks once if a delay makes you too late. The same in the car. For every kind of place with hours, from shops to schools and libraries, but never for a hospital or a shelter. The hours are OpenStreetMap's and come with the map; many places have none there, and public holidays aren't known, so no warning doesn't mean open. |
| **Go there again** | The places you navigated to lately are at the top of the search, the last one first, and come first among what matches as you type. The ✕ beside one takes it off the list after asking, and *Clear all* empties it. Only trips that set off are kept, at most twenty, on this device alone; never those of a drill. In the car too. |
| **There and back** | One button swaps the start and the destination of a trip, with its stops in the other order. The way back is worked out anew, for one-way streets and banned turns. Steps and Preview work from anywhere, and **Go** once you are there |
| **Drive mode** | **Go** starts turn-by-turn guidance on a map that tilts towards the horizon and turns to face your way, with street names you can read whichever way that is. The speed limit stands beside your speed, and stop signs, traffic lights and railway crossings on the road ahead, as far as the map can see and wherever OpenStreetMap has them. A stop sign or a crossing comes up large and is announced before you reach it, and your speed turns red once you have been over the limit for a few seconds. The way keeps to the turns that are allowed, including those that depend on the hour. The panel says whether you are ahead of the smoke or driving into it. Other ways there are on the map in a fainter colour, each with the time it adds; press one, or just turn into it, and it is your way. When something confirmed blocks the road ahead, the app says what it is and what going around costs, and goes around by itself in a few seconds unless you choose *Stay on*. If you leave the route, it plans again; near a hazard, it asks *Still there?*. Guidance goes on with the phone locked. **Preview** plays the trip first, on a phone or a PC. |
| **Missing signs** | A traffic light or a stop sign that the map lacks is one tap away on a trip: **Report**, then the sign, and it lands on the junction you just passed. In the car it works off a trip too, and asks which junction when that isn't clear. Pressing the map adds one as well. You have it at once, others once a second person adds the same one, and two people can take it off again. |
| **Spoken directions** | Each turn, said ahead of time by the voice the phone or PC already has, so it needs no signal. Music dips while it talks. One button goes from the voice to short sounds without words (down for left, up for right, two knocks for a stop sign, a bell for a railway) to silence. Traffic lights get a nudge a few seconds ahead, a small sign and one soft note, which Settings can turn off. |
| **Your own vehicle** | You on the road as a car, SUV, pickup, van, camper or motorbike in nine colours. On foot you are a person, on a bike a bike, and on the train leg a train. Tap yourself to change it. |
| **In the car** | The same trip on Android Auto: next turn, speed limit, hazard clouds, a search for addresses and places, home and work, stops, reports, nearest places and the way out. Beside the media player, or on a small screen, the map shrinks its signs to fit. CarPlay is written but not yet compiled. See [In the car](#in-the-car). |
| **Where smoke goes** | Fires, gas leaks, chemical spills and radiation drift on the map: a cloud by the hour and the smoke moving across it. Official wildfires come with no wind, so Holdfast looks it up for the places near where you look, rounded to about 11 km, and keeps a day of it for when the signal goes. Such a wind is an estimate and is worded as one: it warns you, but never hides a hospital, moves a route or calls a trip too late. Nothing is added to anybody's report, a wind given by hand always wins, and fires being held are left alone. Volcanic ash is left out: it rides the wind kilometres up. |
| **Air quality** | The air where you are, now and for the hours ahead, from Open-Meteo. It needs a connection to fetch; a day's forecast stays on the phone. Only a position rounded to about 11 km is sent. |
| **Weather alerts** | Official alerts for Canada (Environment Canada) and the United States (National Weather Service), checked every five minutes while the app is open. In the United States the gravest of all come through the same feed and outrank every storm: a chemical cloud, an order to get inside or get out (`graveAlerts`), and what is further down under nuclear power stations. A dangerous warning turns the panel amber, one that says to take shelter turns it red, and the rest get a line underneath. During guidance with the screen off, a dangerous one comes as a notification. The full text is a tap away, and the last ones stay on the phone when the network goes. The app asks the services itself, with a position rounded to about 1 km. |
| **Emergency alerts in Canada** | What the provinces and other authorities send through Alert Ready (the NAAD System of Pelmorex): a chemical cloud, a dam giving way, a dangerous person, an AMBER alert, an order to get inside. Senders grade nearly everything "extreme", so Holdfast grades by what it is about: an order to shelter or leave turns the panel red, a missing person is a line. The phone reads the public list of the whole country every five minutes while the app is open, so nobody learns where you are, and keeps each alert until it expires or a later message ends it. Tests are left out. The phone's own Alert Ready messages come sooner, and the app says so. |
| **Solar storms** | Coronal mass ejections (CMEs), from NOAA's Space Weather Prediction Center, free and with a three-day forecast. Holdfast works out from your distance to the magnetic pole whether a storm reaches you. A severe one (G4 or G5) turns the panel amber and says how to get ready for a power cut; weaker ones are a line underneath. In March 1989 one of these blacked out Quebec for nine hours. |
| **Warnings you can't miss** | When a weather alert or a hazard first concerns the place where you are, it fills most of the map: what it is, and what to do. Then it turns into a pin, points at the line of the panel that has it, and pours into it. Once for each, and again only if it gets worse. A touch sends it on early, and nothing behind it stops working. |
| **Nearest supplies** | The closest place of each kind that you can still reach before a hazard does, with how long it stays clear. It looks in every map around you, not only the one you opened last. |
| **Your side of the border** | A clinic across the river is no help if you can't cross. Nearest and Way out keep to your country, mention what is closer on the other side, and ask whether you can go. Settings can answer for good, and the card can always go against it. The borders come from the map on the device, so it works with no signal. |
| **Layers and hazards at hand** | Two buttons on the map: one for what it shows, one with how many hazards are around you. |
| **Hills and height lines** | Shaded slopes and contour lines anywhere on Earth, drawn on the device from open elevation data. The heights under your downloaded maps are saved with them. A long-press gives the height of a spot, and a walking or cycling route says how much it climbs. |
| **Community hazards** | Long-press to report a fire, flood, blocked road or gas leak. A report is shown to everyone once people nearby confirm it, and expires when nobody does. Made a mistake? You can take your report back until someone else has seen it too. When several people report the same crash or flood, it is one mark, and each of them counts as confirming it. Its page says who sent it, how reliable they have been, and roughly how far away they were. |
| **Bad reports** | On somebody else's report you can say what is wrong with it: untrue, abusive, private, spam. That goes to whoever runs the server and to nobody else, and takes nothing off the map by itself, so that a true warning can't be complained away. Or block the person: their reports leave your map, warnings and directions, also offline, until you undo it in Settings. |
| **Report in two taps** | Press Report, then what you see: a blocked road, a fire, downed lines. It goes on the map where you are after five seconds, in which you can cancel it or adjust it. The same tiles come up for a spot you press on the map and while driving, where they remember the place you were when you pressed Report. Grave and distant kinds are always checked on the map first. |
| **Place an incident anywhere** | Put a detonation, chemical or radioactive leak, eruption, tsunami or any other hazard under a pin, by moving the map or typing a street, crossing or address. The panel says who the cloud reaches by the hour you drag to, and a ring round the pin turns the wind to match what you see. Airports a hazard would likely close are flagged. |
| **When to leave** | On Android, and off until it is switched on in Settings: appointments in the phone's calendar that have an address are found on the downloaded maps, and a reminder comes 15 minutes before it is time to go. The next ones are also in the search, a tap away from directions. An address counts only when number, street and town all agree, as a wrong guess would send somebody to the wrong place. The calendar is read on the phone only; looking up addresses that no map has is a switch of its own. |
| **How you travel** | Trips start by car, with speed limits, traffic lights and parking, and on foot when there is no internet. **Settings › How you travel** makes it always the car, walking, the bike or the train; any trip can still be switched. **Pick the closest parking first** has a drive set up to the parking with the shortest walk instead of to the door; nothing sets off until you press Go. |
| **Parking near the door** | Setting up a drive shows the parking around the place, in the panel, on the map and in the car, with the walk from each measured along the streets, whether it is free and how many spaces it has, where the map knows. Pick one and the drive goes there; on arrival, **Walk on** leads you to the door. All the parking of a city is a map layer, off at first; Nearest and search know it too. Whether a space is free right now is something no open service knows. Where the open map has the price, it is on the card and on the sign. |
| **Where the car is** | Saved by itself when a drive ends at the parking you picked, or when the phone is unplugged in a parked car; otherwise with one tap: **Save spot** on arrival, **Save where I parked** in the search, or a long press on the map. Add a note (“Level 3”) and walk back to it later. It stays on the device |
| **Reports from the road** | While you drive or cycle, Report first asks what drivers run into: traffic, police, a crash, an object, a stopped car, roadworks, bad weather, a closed road. Disasters are one tap further. Drivers on that road are told as they come up to it; nobody else is warned and no route is changed, except by a closed road. In the car, a mistake can be taken back at once, or later: press your mark on the map, or Report and then Take one back. The car's map shows every hazard as the phone's little scene of it, dim and with a broken edge until somebody confirms it. The scenes move only while the car stands with no trip under way, and hold still while you drive. |
| **Slow roads** | The road of a trip is coloured where a jam was reported or where drivers were slow in the last minutes, in the panel, on the map and in the car; the time it costs is in the arrival time and in the comparison with other ways. Slow and standing traffic differ by the cars drawn on them, not only by colour. Phones share how fast a stretch went only after a yes, without a name, a trip or a time, and it takes at least two people to colour a road. |
| **Which lane** | Before a turn or an exit the lanes of the road are shown as they are painted, with the ones to be in lit up, on the phone, on Windows and in the car; the voice says it too: “Use the two left lanes.” Only where the open map knows the arrows, which is mostly larger roads; elsewhere nothing is shown rather than guessed. |
| **Tolls, highways and ferries** | A trip says when it takes a toll road or a ferry, and a tap goes without it, for that trip. Settings keeps off any of the three for good. Where there is no good way around one, the trip takes it and says so. Ferries count with their crossing time, not with when they sail, so check that they run. |
| **Roadworks and closed roads** | What road agencies publish, on the road of your trip, with who says so: British Columbia, Indiana, Kansas, Minnesota, Missouri, South Dakota and Wisconsin. Only what applies now, in your direction, and where lanes are really closed. Ontario and Alberta ask for a key, and are not in it yet. |
| **Earthquakes** | Magnitude 4.5 and up, worldwide, from the U.S. Geological Survey within minutes. If one was felt where you are, the panel says how far away it struck and to expect aftershocks; the map shows roughly how far it shook. You can report one you felt, too. Phones get them from the Holdfast server, so the USGS never hears from your phone. |
| **Wildfires** | Fires still burning in Canada and the United States, from Natural Resources Canada and the National Interagency Fire Center, looked up every half hour. Each has its name, size and how far it is contained, with a circle as large as the ground it has burned; directions stay out of it. Planned burns, fires under control and entries nobody has updated for a week are left out, and a fire leaves the map when its agency has it under control. The circle is an estimate around where the fire began, not its real edge. Zoomed out, crowded fires become small flames, larger for larger fires. |
| **Eruptions** | Volcanoes erupting anywhere in the world, from the ash warnings sent to aircraft and the USGS alert levels. Each has its name, how high the ash goes and which way it drifts. Within 10 km you are told to leave; downwind, that ash could come down on you. The warnings are about ash in the sky, so the app never promises when. |
| **Internet outages** | Countries that drop off the internet, worked out from the public routing data of the RIPE NCC and shown on the globe and in the Hazards list. One town, a slow connection or mobile internet switched off on its own can't be seen that way: report **No internet** for those. The report waits on your phone and sends itself when you are connected again, with how long you were offline. |
| **Nuclear power stations** | A category of its own, apart from the weather: a warning about a plant in trouble, or radiation, where you are leads the panel and has its own part on the alerts page, its own line in the Hazards list and its own switch. Elsewhere it is a kind to watch on The World, with cooling towers and a pulsing sign. Where you are, the United States and Canada are covered: Canada's come through Alert Ready, as radiation or as an emergency whose text speaks of a nuclear plant. The World only has the American ones so far. For everybody else the app says that it doesn't know, instead of "none". The IAEA’s public list of all countries is, in its own words, not for warnings: entries come weeks later. |
| **The rest of the world** | Three more lines in the Hazards list, each with a page for the week: official tsunami warnings for the Pacific, the Caribbean and North America, with how long ago they were checked; severe weather elsewhere in the world, from the official warnings of the national weather services that share them; and solar storms. They are for looking at while the app is open. Sirens and your phone’s own alerts come first. |
| **Your own order** | Drag the report buttons into the order you want, with what you run into most on the first screen, and the kinds of hazard in the list as well. The order never changes what you are warned of first. |
| **Hazards that move** | Wind streaks, drifting chemical puffs, radioactive sparks, lead dust, ash and smoke, tsunami fronts, earthquake ripples and an erupting vent animate over the plumes. |
| **Readings and real events** | Soil and radiation readings graded against EPA and Chernobyl-zone levels, with an estimated contamination zone. Real events, like the 2026 Iowa lead azide detonation, carry a link to their official source. |
| **Command centre** | A PC with a window at least 1100 by 640 opens on the whole world: a turning globe, lit where it is day, with the week's earthquakes, eruptions, storms, floods, droughts, large fires, internet outages, solar storms, tsunami warnings, nuclear power stations in trouble, and severe weather, as the world’s weather services warn of it, moving on it. Unroll it into a flat map, play back the past seven days, or let **Patrol** tour the largest events hands-off. **Ctrl K** finds any event, place or action. Hide the kinds you don't watch, or all but one with two clicks, and drag the lists and panels into your own order. Your own map is one click behind it, and comes forward by itself when there is a warning about where you are. |
| **The world on a phone** | The globe button at the top of the map's tools opens the same globe on a phone. Each event is a small moving scene: a volcano that erupts, a wave that breaks, a city that shakes. Tap one, turn it, pinch to come closer, switch kinds on and off, take the tour of the largest, or replay the week. **My map**, the button on the same spot, and the phone's Back lead back to the map as you left it. |
| **The poles** | The globe has the ice on the sea at both ends of the world, redrawn from satellite measurements every day, the large icebergs around Antarctica with their size and the day they were last seen, and volcanoes that have been erupting for years, such as Mount Erebus. It is a picture to look at and plan with, not one to steer a ship by: smaller icebergs, and all those of the Arctic, are not on it. The ice can be switched off with the other layers. |
| **Ocean currents** | How the sea flows, as moving lines on the globe and the flat map, for sailors and anyone else at sea: longer and brighter where it is fast. Tap the sea for the current there, in knots, and which way it goes. NOAA works it out every day from satellites, so the great currents are there; tides and what the wind adds are not, and nothing is known close to a coast. It says which day it is of, and goes away when that is more than a week ago. For planning, not for navigation. The first time, Holdfast asks whether to keep them; a switch in Settings decides for good, and the one under Layers until you close the app |
| **World watch** | A widget for the Android home screen: a globe that turns to the biggest events in the world, one after another, with a list of them at its larger size. A tap opens the event. It checks about every half hour, so it can't replace a warning, and it says when it last did. |
| **Quick report and Nearest help** | Two more widgets for the Android home screen, all buttons. Quick report has what people report most, in their own order: a tap opens the report with the pin where they are, and it goes when they press Report. Nearest help opens the nearest medical help, water, shelter and more, with no signal. |
| **Settings you can search** | Type what you want at the top of Settings, in your own words: “mute”, “dark”, “parking”. What is found can be changed right there, and says which part of the page it is from. The field stays in the bar at the top, so it covers nothing. |
| **Phone and PC alike** | The Windows app has everything the phone app has: Windows location, right-click for long-press, and keyboard shortcuts (Ctrl+F, Ctrl+K, +/−, L, R). |
| **Electromagnetic pulses** | Report an EMP, and if its height is known the map shows how far it could reach: as far as the burst can be seen from, up to 2,200 km. No service in the world reports these live, so it comes from people nearby and from official emergency alerts. Until people nearby confirm a report, it only warns those within 50 km. |
| **Training** | Twelve drills, from an ice storm to an electromagnetic pulse, played on your own map with the real controls. A demo first plays each new kind of task for you on the real screens, and **Show me** points at the next button whenever you are stuck. Each drill is scored out of three stars, and can be reset. |
| **Would you survive?** | Pick a nuclear bomb, from 10 tons to 100 megatons, in the air or on the ground. Put it and yourself anywhere on the map and see your chances outside, in a house and in a basement. It goes off wherever you put it: the shock wave runs out to the real distances, and a mushroom cloud marks the place. Swipe the card down for the whole map. **Play the fallout** shows where the wind takes it over six hours, when it reaches you and how long to stay inside: in the wind that blows there now, or one you turn on the map, so it works with no signal too. A calculator only: nothing is reported, and all that is ever sent is the bomb's place, rounded to about 11 km, to ask for the wind. |
| **Three looks + system** | Day for sunlight, dusk for the evening, and **night vision**: pure red on black, which preserves dark-adapted eyes. |
| **Touch you can feel** | A tick for a choice, a firm press for something started, a jolt for a warning, and each turn on the way. One switch turns it off. |
| **Battery saver** | One switch turns off every decorative animation. The OS "reduce motion" setting is honoured too. |

<p align="center">
  <img src="docs/screenshots/report.jpg" width="200" alt="A report's page: details, who sent it, how far away they were, and votes">
  <img src="docs/screenshots/nearest.jpg" width="200" alt="The nearest places you can still reach, and until when">
  <img src="docs/screenshots/route.jpg" width="200" alt="A planned way out, with Preview and Go">
  <img src="docs/screenshots/weather.jpg" width="200" alt="A flash flood warning in Florida turns the panel red and says what to do">
  <img src="docs/screenshots/training.jpg" width="200" alt="A wildfire drill under way">
</p>

<p align="center">
  <img src="docs/screenshots/command-centre.jpg" width="820" alt="The command centre on a PC: a globe with the world's hazards, what to look at first on the left, and everything going on on the right">
</p>

## Download

[**Latest release**](https://github.com/Relatora/holdfast/releases/latest), with checksums and notes:

- **Windows:** unzip and run `holdfast.exe`.
- **Android emulator:** an APK that looks for the server on the computer running the emulator. For a real phone, build it with your server's address: `flutter build apk --dart-define=HOLDFAST_SERVER=http://<address>:8787`.
- **Server:** Windows and Linux binaries. Run one from a checkout of this repository; the app downloads its maps from it.

There is no iPhone, macOS or Linux download yet.

## Architecture

```
┌─────────────── Flutter app ───────────────┐        ┌──────── Go server ────────┐
│ flutter_map + vector_map_tiles (PMTiles)  │  HTTP  │ POST/GET /v1/events       │
│ PoiIndex: offline search & nearest        │◄──────►│   append-only event log   │
│ HazardRepository: local event log+outbox  │ Range  │ GET /regions/* (Range)    │
│ hazard_engine.dart: the shared rules      │        │ Memory store │ PostGIS    │
└───────────────────────────────────────────┘        └───────────────────────────┘
          ▲ future: the same events over Bluetooth mesh and LoRa radio (#9, #10)
```

Design decisions worth reading:

- **Hazards sync as facts, not state.** Every report and vote is an immutable event with a UUID. Folding the log is order-independent and idempotent, so events can arrive late, twice or out of order, over the internet today and over mesh radio later. See [`hazard_events.dart`](lib/hazards/hazard_events.dart).
- **Every hazard moves.** Flames lick, water rolls, a volcano throws up lava: all 27 kinds have their own scene, on the map, on the driving view, in the report tiles and in the big warning. They are drawn in code, a few paths each, so there are no picture files. One clock moves them all, and hundreds of fires are stamped from one small picture in a single call. Night vision redraws them in red by brightness, so they stay clear. Reduced motion and battery saver hold them still. See [`hazard_scene.dart`](lib/map/scenes/hazard_scene.dart) and [`crowd_layer.dart`](lib/map/scenes/crowd_layer.dart).
- **You can see how sure a report is.** Your own reports show on your map at once, and everyone's carry a mark: an hourglass and a broken ring until people nearby confirm them, a check mark and a whole ring after. Neither relies on colour or motion, so they read in night vision and with battery saver on. See [`hazard_marker.dart`](lib/map/hazard_marker.dart).
- **Reports of one event are one event.** How close and how recent two reports have to be depends on the hazard: 400 m for a crash, 2 km for a wildfire, and never across a divided highway. The reports themselves stay as sent; every device works out the same events from them, offline and in any order. When it can't tell, it keeps two marks, and directions keep clear of every place that was reported, not only of the mark. See [`same_event.dart`](lib/hazards/same_event.dart).

  <img src="docs/screenshots/markers.png" width="480" alt="Hazard markers by day, at dusk and in night vision: not confirmed yet, one confirmation of two, confirmed, and disputed">

- **Vehicles without a 3D engine.** Each one is a stack of flat slices, drawn one above the other and turned together, so it stands up on the tilted map and shows its side in a turn. See [`vehicle_model.dart`](lib/vehicle/vehicle_model.dart).

  <img src="docs/screenshots/vehicles.png" width="640" alt="You on the road: car, SUV, pickup, van, camper, motorbike, arrow, bicycle, person and train">

- **Hills from plain numbers.** The light, the shade and the height lines are worked out on the device from open elevation data, away from the app's own thread: some 40 ms a tile on a PC. See [`relief.dart`](lib/terrain/relief.dart).

  <img src="docs/screenshots/hills.jpg" width="640" alt="The same mountainside near Whistler by day, at dusk and in night vision">

- **The verification rules run on the client.** The server is a relay; it never decides what is "verified". Two phones with no server in reach still reach the same answer from the same facts. See [`hazard_engine.dart`](lib/hazards/hazard_engine.dart) and the discussion in #2. The one thing it guards is the word "official": only its own feeds can publish under it ([`quakes.go`](server/quakes.go)).
- **One rendering path for every platform.** `maplibre_gl` has no desktop support, so the map is pure Dart (`flutter_map`) reading PMTiles from a local file or over HTTP range requests (#5).
- **Directions run on the device.** The server (or, without its country files, `tool/build_routing.py`) compiles a city's roads, paths and rail lines into a varint-packed graph (Ottawa: 400,000 edges in 7.4 MB), with per-mode access, one-way rules, posted limits, stop signs, traffic lights and railway crossings. Forbidden turns come with it too, also those over several streets or for certain hours, so for a car the search goes from street to street instead of from junction to junction: see [`turn.go`](server/osm/turn.go) and [`turn_rules.dart`](lib/routing/turn_rules.dart). The app runs A* over it with hazard areas blocked, and again with the roads already found made dearer to come up with other ways worth showing; a train trip is walk → rail → walk, with estimated times because no timetables exist offline. See [`router.dart`](lib/routing/router.dart).
- **Traffic without following anybody.** Every phone cuts the road into the same stretches of some 500 metres by itself (`lib/traffic/road_cells.dart`), so nothing about a trip has to be sent to compare notes. The server (`server/speeds.go`) keeps them in memory for 15 minutes, counts people by a number that is different on every stretch, and answers for whole squares of a degree. Nothing is sent about the first and last 500 metres of a trip.
- **Night vision is generated, not hand-drawn.** The dark map style is walked recursively and every colour is mapped to a red of the same luminance. A test asserts that no blue light survives. See [`basemap_style.dart`](lib/map/basemap_style.dart).

## Run it locally

For the author, and for whoever has permission: the [licence](LICENSE) lets everybody else read the code, not run it.

Requirements: Flutter 3.50.3+, Go 1.26+, Python 3.10+.

```sh
# 1. Fetch a region: basemap (~21 MB), supply locations and routing network
#    (or skip this: the server builds any region on demand)
python tool/fetch_region.py ottawa
python tool/import_pois.py ottawa
python tool/build_routing.py ottawa

# 2. Start the server (in-memory store; serves regions/ with Range support)
go -C server run .

# 3. Run the app
flutter run -d chrome          # in a browser: streams the map from the server
flutter run -d windows         # desktop: downloads maps for offline use
flutter run -d emulator-5554 --dart-define=HOLDFAST_SERVER=http://10.0.2.2:8787
```

The server can also prepare the map, places and streets for **any area on Earth** (`POST /v1/areas?lat=35.68&lon=139.76&km=50`), from [Geofabrik](https://download.geofabrik.de)'s country files instead of the shared Overpass servers: see [`areas.go`](server/areas.go) and [the plan](docs/superpowers/specs/2026-12-24-any-area-offline-design.md). In the app: hold a spot on the map, or open Maps, and choose **Save this area** (25, 50 or 100 km around). An area has the map, the places and directions. A trip in it gets a street map of its own, joined from the area's squares: all of Greater Tokyo's 5.3 million stretches of street would be too much for a phone at once. See [`trip_streets.dart`](lib/routing/trip_streets.dart).

**In a browser.** `tool/build_web.sh` builds the website with the app in it, and the server then has them at http://localhost:8787 and http://localhost:8787/app/. No code, letters or trackers come from other companies, and the server passes on what a browser can't get by itself ([`relay.go`](server/relay.go)). Like the app, it asks the weather services and a few others directly ([which, and for what](assets/legal/privacy.md)). How smooth the globe is there: [measurements](docs/globe-in-a-browser.md).

For a production-like backend with PostgreSQL + PostGIS: `docker compose -f server/docker-compose.yml up`.

**Offline positioning by cell towers.** When GPS can't get a fix, Holdfast places the phone using the towers it hears and a per-region tower pack. The server builds these packs from [OpenCelliD](https://opencellid.org) once you set `OPENCELLID_TOKEN` (a free token from opencellid.org); without it, the step is skipped. To build one by hand: `OPENCELLID_TOKEN=... python tool/build_cells.py ottawa`, or `python tool/build_cells.py ottawa --csv 302.csv.gz` from a file you downloaded.

## Tests

```sh
flutter analyze && flutter test   # rules, sync fold, search, routing, styles, onboarding
go -C server vet ./... && go -C server test ./...
cd android && ./gradlew :app:testDebugUnitTest   # the car screens, without a car
```

## In the car

<p align="center">
  <img src="docs/screenshots/car.png" width="640" alt="Holdfast on Google's in-car emulator: the next turn, the way out of a practice chemical cloud, and the answer in one sentence">
</p>

The car shows the phone's own trip: the next turn, the sentence from the panel, the clouds and the way out. The map, with its streets, parks, rivers and lakes, is drawn from the maps on the phone, so it needs no signal. The car starts Holdfast by itself: the phone can stay locked in a pocket, and closing the app there doesn't end the trip.

- **Android Auto** is built in (`android/app/src/main/kotlin/.../car/`). Its screens and map are tested without a car: `cd android && ./gradlew :app:testDebugUnitTest` plays back messages recorded from a real route. The screens have also been checked by hand in the Android Auto app, on a phone connected to Google's Desktop Head Unit, and on the in-car emulator (see below), and an earlier version has been on a real drive. Google only promises to show apps like this one in a real car when they were installed through Google Play.
- **The road ahead**: on a trip the map leans away to a horizon, under a sky that follows the real sun, with the next turn standing on the road as a sign, a compass, and your own vehicle from the phone. It is drawn on the phone from the maps already there, so it needs no signal.
- **Search, places and stops**: the search takes the car's keyboard while parked and your voice while driving. Before you type, it lists your recent trips; *Edit recent* takes them off again, after asking. What you type is looked up on the phone only; a full address goes online once you press search. Home, work, saved places and favourites are one tap from the map, and a trip shows whole, with its stops, before you set off.
- **Nine themes for the car**, under *Settings, Colours in the car*, or in the car itself under *Places, Colours*, each by day and after dark, going with the car or kept light or dark: Sunny (the usual one: light yellow roads, orange motorways), Gold, Slate, Sand, Graphite, Forest, Sunset, Copper and Road. The colours are in `CarColors.kt`, and a test holds every word on them to a contrast of 4.5:1. Your road is one ribbon that widens towards you, rounded where it turns (`Ground.kt`).
- **"Hey Google"**: "navigate to…", "add a stop", "report a crash", "how long until I get there", "mute" and the rest of [what Google's assistant can ask of a navigation app](https://developer.android.com/develop/devices/assistant/intents-assistant-nav-app). A name that several places share opens the search instead of guessing, answers are shown and spoken, and what Holdfast can't do it says. Google decides which app the assistant asks; try one by hand with `adb shell am start -a androidx.car.app.action.NAVIGATE -d "geo:0,0?q=home"` on the emulator below.
- **When another app starts guiding** in the car, Holdfast stops talking and keeps the trip. A notice in the car, "Your trip is paused", goes on with it.
- **To see the car screens yourself**, start an Android Automotive emulator (API 35) and install a build made for it. The switch changes nothing in the normal app.

  ```sh
  flutter build apk --debug --target-platform android-x64 -P carEmulator=true \
    --dart-define=HOLDFAST_SERVER=http://10.0.2.2:8787
  adb install -r build/app/outputs/flutter-apk/app-debug.apk
  adb shell am start --user current -n dev.holdfast.holdfast/androidx.car.app.activity.CarAppActivity
  ```
- **Apple CarPlay** is written (`ios/Runner/CarPlay*.swift`) but has never been compiled, and is switched off. Compiling it needs macOS with Xcode, which can be a hosted Mac such as a CI runner. Running it on an iPhone also needs Apple's navigation entitlement. With both, copy `ios/Flutter/CarPlay.xcconfig.example` to `CarPlay.xcconfig`, and set `UIApplicationSupportsMultipleScenes` to true in `Info.plist`.

## Project status

| Platform | State |
|---|---|
| **Android** | Checked by hand on the emulator, release build. |
| **Windows** | Released. Location is checked by hand and the command centre's smoothness measured; the rest is covered by tests. |
| **Web** | The whole app, with the world on its globe. Maps stream from the server, so it needs the internet, and it has no Android Auto and no widgets. Checked in Edge and Chrome, at phone size too; not in Firefox, Safari or on a real phone. Not online yet. |
| **Android Auto** | An earlier version has been on a real drive. Since then checked on an in-car emulator and by replaying recorded routes. |
| **iPhone, CarPlay, macOS, Linux** | Code only. Never built (#18). |

Next up (see [issues](https://github.com/Relatora/holdfast/issues)): more official alert feeds (#16), signed events (#14), Meshtastic LoRa sync (#9) and phone-to-phone mesh (#10). Android comes first; iPhone, Mac and Linux builds (#18) are on hold. The product thinking behind all of it is in [`docs/PRODUCT.md`](docs/PRODUCT.md).

## The sign-in service

[`accounts/`](accounts) says which device belongs to which account, for reports and votes with somebody behind them. Everybody can look without an account. It is a Cloudflare Worker without a single package, isn't online yet, and is tested with `npm test` in its folder.

## The website

[`site/`](site) is the public website: what Holdfast is, the world right now on a globe, terms, privacy and credits. The terms and the privacy page are the app's own files ([`assets/legal/`](assets/legal)). It isn't online yet.

```sh
cd site && npm ci
PUBLIC_MAP_SERVER=http://localhost:8787 npm run dev   # http://localhost:4321
npm run check                                         # types and tests
npm run build && npm run links                        # and that every link leads somewhere
```

It is made with [Astro](https://astro.build): plain pages, with a script only where something moves. `PUBLIC_MAP_SERVER` is the server the live parts ask; without it, or when it can't be reached, the pages say so and link to the agencies. `SITE_URL` is the address it will have. Nothing is loaded from anybody else.

- **The globe on the home page is under 150 lines** ([`globe.ts`](site/src/lib/globe.ts)), so that a page to read doesn't bring a map library along. The hard part is land that goes on behind the edge: see `horizon` in [`outline.ts`](site/src/lib/outline.ts). The World page has [MapLibre](https://maplibre.org), drawing the same 30 KB outline that comes with the app.
- **The words are the app's.** Titles, details and ranking of what goes on in the world follow [`world_event.dart`](lib/centre/world_event.dart).

## Data and licences

Code: proprietary, all rights reserved. You may read it here and use the released apps for yourself; anything else needs permission ([`LICENSE`](LICENSE)). Versions up to 0.39.0 were published under the MIT License. Map data © [OpenStreetMap](https://www.openstreetmap.org/copyright) contributors, ODbL 1.0; elevation from [Terrain Tiles](https://registry.opendata.aws/terrain-tiles/), whose sources are credited in the app; the supply packs are derived databases under the same licence. Basemap tiles and styles by [Protomaps](https://protomaps.com). Cell-tower positions from [OpenCelliD](https://opencellid.org), CC BY-SA 4.0. Online address search by [Photon](https://photon.komoot.io) (Komoot), from OpenStreetMap data. Weather and air quality from [Open-Meteo](https://open-meteo.com), CC BY 4.0, the latter from Copernicus Atmosphere Monitoring Service data. Weather alerts from the [US National Weather Service](https://www.weather.gov) and Environment and Climate Change Canada ([MSC GeoMet](https://api.weather.gc.ca)). Earthquakes from the [U.S. Geological Survey](https://earthquake.usgs.gov), public domain. The world's storms, floods, droughts and large fires from [GDACS](https://www.gdacs.org), of the United Nations and the European Commission, and eruptions from volcanic ash advisories through the US [Aviation Weather Center](https://aviationweather.gov); those that have gone on for months or years from the [Global Volcanism Program](https://volcano.si.edu) of the Smithsonian Institution. Icebergs from the [U.S. National Ice Center](https://usicecenter.gov). Sea ice from Fetterer, F. et al. (2025), Sea Ice Index (G02135, Version 4), National Snow and Ice Data Center, https://doi.org/10.7265/a98x-0f50. Sea currents: data courtesy of NOAA; Sentinel data courtesy of Copernicus Program; generated using AVISO+ products. Internet outages are worked out from the [RIPE Routing Information Service](https://www.ripe.net/ris) (RIS) of the RIPE NCC, described below. Wildfires in the United States from the [National Interagency Fire Center](https://www.nifc.gov) (WFIGS), and in Canada from Natural Resources Canada: Canadian Forest Service, Canadian Wildland Fire Information System (CWFIS), Natural Resources Canada, Canadian Forest Service, Northern Forestry Centre, Edmonton, Alberta, https://cwfis.cfs.nrcan.gc.ca. Contains information licensed under the [Open Government Licence – Canada](https://open.canada.ca/en/open-government-licence-canada). How far an earthquake shook is estimated after Allen, Wald and Worden (2012). Hazard reports come from users and can be wrong: always follow local authorities.

<a href="https://www.ripe.net/ris"><img src="assets/credits/ripe-ncc.png" width="180" alt="RIPE NCC"></a>

The RIPE Routing Information Service (RIS) is a RIPE NCC service. With the help of network operators all over the world, RIS employs a globally distributed set of Remote Route Collectors (RRCs), typically located at Internet Exchange Points, to collect and store Internet routing data. Volunteers peer with the RRCs using the BGP protocol and RIS stores the update and withdraw messages. RIS data can be accessed via:
- RIPEstat, the “one-stop shop” for all available information about Internet number resources. RIPEstat uses individual widgets to display routing and other information;
- RIS Live, a real time BGP streaming API allowing server-side filtering of BGP messages by prefix or autonomous system;
- RIS Raw Data, available for each route collector, with state dumps and batches of updates made available periodically;
- RISwhois, that searches the latest RIS data for details of an IP address using a plaintext “whois”-style interface. It is useful when querying RIS data using scripts.

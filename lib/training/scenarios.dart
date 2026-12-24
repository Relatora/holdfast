/// The training scenarios. Each is set around the player, or around the
/// centre of their map when they aren't on it, so it works in any city.
library;

import 'package:material_ui/material_ui.dart';

import '../contamination/contaminants.dart';
import '../weather/solar_storm.dart';
import '../hazards/hazard.dart';
import '../hazards/hazard_details.dart';
import '../platform/pointer.dart';
import '../pois/poi.dart';
import 'scenario.dart';

Duration _s(int seconds) => Duration(seconds: seconds);

String get _pressWord => isDesktop ? 'Right-click' : 'Hold a finger on';

final scenarios = <Scenario>[
  Scenario(
    id: 'iceStorm',
    title: 'Ice storm',
    icon: Icons.ac_unit_rounded,
    briefing:
        'Freezing rain has coated the city in ice. Branches and power lines are coming down, '
        'and the power is out in your neighbourhood.',
    lesson:
        'Ice storms can cut power for days. Keep three days of water and food, a battery radio, '
        'and a safe way to stay warm. Never run a generator indoors.',
    par: _s(150),
    events: [
      ScriptedReport(
        at: _s(3),
        notice: 'New report nearby: downed power lines.',
        ref: 'lines',
        says: 'Power line down across the road, sparking. Stay well back.',
        type: HazardType.powerLines,
        bearing: 20,
        meters: 600,
      ),
      ScriptedVotes(
        at: _s(20),
        notice: 'A neighbour confirmed the downed lines.',
        ref: 'lines',
        kind: VoteKind.confirm,
        count: 1,
      ),
      ScriptedNotice(at: _s(35), notice: 'Official: warming centres are open in community centres and shelters.'),
    ],
    objectives: [
      confirmA(HazardType.powerLines, 'You can see the downed lines too. Open the report on the map and confirm it.'),
      findA(PoiCategory.shelter, 'Find a warming shelter with the Nearest button.'),
      reportA(HazardType.roadBlocked, 'A fallen tree blocks your street. Report a blocked road.'),
    ],
  ),
  Scenario(
    id: 'springFlood',
    title: 'Spring flood',
    icon: Icons.flood_rounded,
    briefing:
        'Snowmelt and heavy rain have pushed the river over its banks. Reports are coming in, '
        'and not all of them are right.',
    lesson:
        'Never walk or drive through floodwater: 15 cm of moving water can knock you over, '
        '30 cm can float a car. Know your route to higher ground before the water rises.',
    par: _s(150),
    events: [
      ScriptedReport(
        at: _s(3),
        notice: 'New report: flooding near the river.',
        ref: 'flood',
        says: 'The river is over the path and into the street, knee deep.',
        type: HazardType.flood,
        bearing: 200,
        meters: 900,
      ),
      ScriptedVotes(at: _s(12), notice: 'Two neighbours confirmed the flooding.', ref: 'flood', kind: VoteKind.confirm),
      ScriptedReport(
        at: _s(25),
        notice: 'New report: flooding on a hill street. That seems unlikely…',
        ref: 'falseFlood',
        says: 'Whole street under water!! Somebody told me.',
        type: HazardType.flood,
        bearing: 40,
        meters: 700,
        severity: HazardSeverity.moderate,
      ),
    ],
    objectives: [
      confirmA(HazardType.flood, 'You can see the river flooding. Open that report and confirm it.', ref: 'flood'),
      clearA(HazardType.flood, 'The hill street is dry. Open that report and mark it "It\'s gone".', ref: 'falseFlood'),
      routeAround('Plan a route that keeps out of the flooding.'),
    ],
  ),
  Scenario(
    id: 'wildfireSmoke',
    title: 'Wildfire smoke',
    icon: Icons.local_fire_department_rounded,
    briefing: 'A wildfire is burning outside town. The wind is picking up and smoke is drifting in.',
    lesson:
        'Keep a go-bag by the door in fire season, with N95 masks, medicines and copies of documents. '
        'Leave early: roads jam once an evacuation order comes.',
    par: _s(180),
    events: [
      ScriptedReport(
        at: _s(3),
        notice: 'New report: wildfire, wind from the west.',
        ref: 'fire',
        says: 'Flames along the ridge and thick smoke coming this way.',
        type: HazardType.fire,
        bearing: 270,
        meters: 2500,
        severity: HazardSeverity.extreme,
        details: {
          'wind': {'from': 270.0, 'kmh': 20.0, 'source': 'forecast'},
        },
      ),
      ScriptedVotes(at: _s(15), notice: 'Others confirmed the fire.', ref: 'fire', kind: VoteKind.confirm),
      ScriptedNotice(at: _s(30), notice: 'Official: be ready to leave. Keep water with you.'),
    ],
    objectives: [
      filterTo(HazardCategory.fire, 'Too much on the map? In the menu, open Hazards and show only Fire & explosion.'),
      findA(PoiCategory.water, 'Find drinking water to take with you, with the Nearest button.'),
      placeA(
        HazardType.fire,
        'Embers have started a second fire. Report a fire with the Report button, and press Adjust to see where its smoke goes.',
      ),
      routeAround('Plan a route out of the smoke.'),
    ],
  ),
  Scenario(
    id: 'chemicalSpill',
    title: 'Chemical spill',
    icon: Icons.science_rounded,
    briefing: 'A rail tanker has leaked near the station. A chemical smell is spreading downwind.',
    lesson:
        'To shelter in place: go inside, close windows and doors, turn off fans and air conditioning, '
        'and seal gaps with wet towels or tape. Keep a radio on for the all-clear.',
    par: _s(120),
    events: [
      ScriptedReport(
        at: _s(3),
        notice: 'New report: chemical spill, wind from the north.',
        ref: 'spill',
        says: 'Tanker leaking by the tracks. Strong smell, eyes stinging.',
        type: HazardType.chemicalSpill,
        bearing: 0,
        meters: 1200,
        details: {
          'wind': {'from': 0.0, 'kmh': 12.0, 'source': 'forecast'},
        },
      ),
      ScriptedVotes(at: _s(10), notice: 'Others confirmed the spill.', ref: 'spill', kind: VoteKind.confirm),
    ],
    objectives: [
      open(HazardType.chemicalSpill, '$tapWord the spill on the map and read how far it could drift.'),
      routeAround('Plan a route that avoids the spill, or gets you out of its plume.'),
      placeA(HazardType.gasLeak, 'You smell gas too. Report a gas leak with the Report button.'),
    ],
  ),
  Scenario(
    id: 'radiationAlert',
    title: 'Radiation alert',
    icon: Icons.warning_amber_rounded,
    briefing:
        'An accident at an industrial site has released radioactive material. '
        'A neighbour with a meter reports high readings.',
    lesson:
        'Get inside, stay inside, stay tuned. A basement or the middle of a large building cuts '
        'your dose the most. Keep potassium iodide only if officials tell you to take it.',
    par: _s(150),
    events: [
      ScriptedReport(
        at: _s(3),
        notice: 'New report: HIGH radiation nearby.',
        ref: 'rad',
        says: 'My meter reads 85 microsieverts an hour, far above normal.',
        type: HazardType.radiation,
        bearing: 120,
        meters: 1500,
        details: {
          'radiation': {'level': 'high', 'uSvH': 85.0},
          'wind': {'from': 300.0, 'kmh': 15.0, 'source': 'forecast'},
        },
      ),
      ScriptedVotes(at: _s(10), notice: 'Others confirmed the readings.', ref: 'rad', kind: VoteKind.confirm),
    ],
    objectives: [
      open(HazardType.radiation, '$tapWord the radiation on the map and read what to do.'),
      filterTo(HazardCategory.chemical, 'In the menu, open Hazards and show only Chemical & radiological.'),
      placeA(
        HazardType.radiation,
        'A second damaged source has been found. Place a radioactive leak and see where it drifts.',
      ),
      findA(PoiCategory.shelter, 'Find the nearest shelter with the Nearest button.'),
    ],
  ),
  Scenario(
    id: 'nuclearDrill',
    title: 'Nuclear detonation drill',
    icon: Icons.brightness_7_rounded,
    briefing:
        'A drill: a 15 kt ground burst has been reported 6 km away. Read what the rings mean '
        'and get yourself to safety.',
    lesson:
        'If you see a flash: get down and cover your head. Then get inside the most solid building '
        'nearby within minutes: fallout arrives in 10 to 30 minutes. Stay in for at least 24 hours.',
    par: _s(180),
    events: [
      ScriptedReport(
        at: _s(3),
        notice: 'ALERT: nuclear detonation reported.',
        ref: 'blast',
        says: 'Flash and a mushroom cloud to the north-west.',
        type: HazardType.nuclearDetonation,
        bearing: 315,
        meters: 6000,
        severity: HazardSeverity.extreme,
        details: {
          'nuclear': {'kt': 15.0, 'preset': 'hiroshima', 'burst': 'surface'},
          'wind': {'from': 315.0, 'kmh': 20.0, 'source': 'forecast'},
        },
      ),
      ScriptedVotes(
        at: _s(8),
        notice: 'Officials confirmed the detonation.',
        ref: 'blast',
        kind: VoteKind.confirm,
        count: 3,
      ),
    ],
    objectives: [
      readRings('$tapWord the detonation and read its rings. Switch between the views.'),
      findA(PoiCategory.medical, 'Find medical help for the injured, with the Nearest button.'),
      placeA(
        HazardType.nuclearDetonation,
        'What would another bomb reach? Report a nuclear detonation, with any bomb you like.',
      ),
      routeAround('Plan a route out of the rings and the fallout.'),
    ],
  ),
  Scenario(
    id: 'tsunamiWarning',
    title: 'Tsunami warning',
    icon: Icons.tsunami_rounded,
    briefing:
        'A strong earthquake has set off a landslide under the shallow water just offshore. '
        'The first wave could arrive in minutes.',
    lesson:
        'If the ground shakes hard near the coast, go to high ground or inland at once. Don\'t wait '
        'for a warning, and don\'t go to the shore to watch. Several waves come over hours.',
    par: _s(130),
    events: [
      // Where the wave starts: it has a depth, so its fronts race out from
      // here and its arrival rings are drawn. Shallow water, because deep
      // ocean waves cross a city-sized map too fast to see.
      ScriptedReport(
        at: _s(3),
        notice: 'ALERT: a tsunami has started offshore, to the south-west.',
        ref: 'origin',
        says: 'The sea bed has slipped here. A wave is on its way.',
        type: HazardType.tsunami,
        bearing: 225,
        meters: 15000,
        severity: HazardSeverity.extreme,
        details: {
          'tsunami': {'depth': 'shallow'},
        },
      ),
      // Where it comes ashore: the place to stay away from.
      ScriptedReport(
        at: _s(6),
        notice: 'New report: the sea is pulling back from the shore.',
        ref: 'wave',
        says: 'The water has gone right out. You can see the bottom.',
        type: HazardType.tsunami,
        bearing: 225,
        meters: 2000,
        severity: HazardSeverity.extreme,
      ),
      ScriptedVotes(
        at: _s(10),
        notice: 'Officials confirmed the warning.',
        ref: 'wave',
        kind: VoteKind.confirm,
        count: 3,
      ),
    ],
    objectives: [
      open(HazardType.tsunami, '$tapWord the tsunami on the map and read what to do.'),
      placeA(
        HazardType.tsunami,
        'An aftershock starts another wave. Place a tsunami out at sea and read when it arrives.',
      ),
      routeAround('Plan a walking route away from the danger zone.'),
    ],
  ),
  // Set so the danger zone (10 km) stops short of the middle of the map and
  // the ash passes beside it: there is a clear way to go, if you look first.
  Scenario(
    id: 'volcanicEruption',
    title: 'Volcanic eruption',
    icon: Icons.volcano_rounded,
    briefing:
        'A volcano west of you, quiet for centuries, has started to erupt. '
        'Ash is climbing into the wind and starting to fall downwind.',
    lesson:
        'Ash is ground rock, not soft like soot. Stay inside with windows shut, and outside wear an N95 mask '
        'and goggles, not contact lenses. Clear it off roofs before it gets wet and heavy, and keep away from '
        'river valleys below the volcano: mudflows follow them for years.',
    par: _s(150),
    events: [
      ScriptedReport(
        at: _s(3),
        notice: 'ALERT: volcanic eruption to the west, wind from the north.',
        ref: 'vent',
        says: 'Ash column rising fast, and the ground is shaking.',
        type: HazardType.volcanicEruption,
        bearing: 270,
        meters: 13000,
        severity: HazardSeverity.extreme,
        details: {
          'wind': {'from': 0.0, 'kmh': 18.0, 'source': 'forecast'},
        },
      ),
      ScriptedVotes(
        at: _s(8),
        notice: 'The volcano observatory confirmed the eruption.',
        ref: 'vent',
        kind: VoteKind.confirm,
        count: 3,
      ),
      ScriptedNotice(at: _s(30), notice: 'Official: ash can clog water plants. Fill bottles while the taps run clear.'),
    ],
    objectives: [
      open(
        HazardType.volcanicEruption,
        '$tapWord the eruption. How big is the danger zone, and where is the ash going?',
      ),
      placeA(
        HazardType.volcanicEruption,
        'A second vent has opened. Place a volcanic eruption and see what its ash would cover.',
      ),
      findA(PoiCategory.water, 'Find drinking water before ash gets into the supply, with the Nearest button.'),
      routeAround('Plan a route that keeps out of the danger zone and the ash.'),
    ],
  ),
  // Modelled on the U.S. Army's November 2026 detonation of degraded lead
  // azide at the Iowa Army Ammunition Plant: a planned release, a
  // downwind evacuation cone, shelter in place beyond it, and lead that
  // settles into soil for decades.
  Scenario(
    id: 'leadDustRelease',
    title: 'Lead dust release',
    icon: Icons.grain_rounded,
    briefing:
        'The army is about to detonate an old store of lead-based explosive 3 km north-east of you. '
        'The wind will carry lead dust your way for tens of kilometres.',
    lesson:
        'For lead dust: shelter in place with windows shut and ventilation on recirculate, and keep '
        'children under 6 and pregnant women inside. Afterwards wet-clean, never sweep, and test the soil '
        'before children play or you grow food. A blood lead test shows exposure from about the past month.',
    par: _s(180),
    events: [
      ScriptedReport(
        at: _s(3),
        notice: 'Planned: a controlled detonation of lead-based explosive, upwind of you.',
        ref: 'lead',
        says: 'Planned detonation of old lead-based explosive. Notice from the army.',
        type: HazardType.leadDust,
        bearing: 45,
        meters: 3000,
        details: {
          'wind': {'from': 45.0, 'kmh': 13.0, 'source': 'forecast'},
        },
      ),
      ScriptedVotes(
        at: _s(6),
        notice: 'Officials confirmed the release.',
        ref: 'lead',
        kind: VoteKind.confirm,
        count: 3,
      ),
      ScriptedNotice(at: _s(25), notice: 'The detonation has happened. Dust is drifting your way: shelter in place.'),
      // Neighbours' soil tests: high along the plume, low upwind and to the side.
      ScriptedSample(
        at: _s(40),
        notice: 'Neighbours have tested their soil. Readings are on the map.',
        contaminant: Contaminant.lead,
        value: 1400,
        bearing: 45,
        meters: 2200,
      ),
      ScriptedSample(
        at: _s(40),
        notice: 'Neighbours have tested their soil. Readings are on the map.',
        contaminant: Contaminant.lead,
        value: 850,
        bearing: 45,
        meters: 1400,
      ),
      ScriptedSample(
        at: _s(40),
        notice: 'Neighbours have tested their soil. Readings are on the map.',
        contaminant: Contaminant.lead,
        value: 310,
        bearing: 50,
        meters: 600,
      ),
      ScriptedSample(
        at: _s(40),
        notice: 'Neighbours have tested their soil. Readings are on the map.',
        contaminant: Contaminant.lead,
        value: 70,
        bearing: 135,
        meters: 1200,
      ),
      ScriptedSample(
        at: _s(40),
        notice: 'Neighbours have tested their soil. Readings are on the map.',
        contaminant: Contaminant.lead,
        value: 40,
        bearing: 225,
        meters: 900,
      ),
    ],
    objectives: [
      open(HazardType.leadDust, '$tapWord the release on the map and see where the dust will drift.'),
      findMe('Drag the map away, then come back with the location button.'),
      placeA(
        HazardType.leadDust,
        'A second detonation is announced. Press Report, More, Lead dust, and see where its dust would go.',
      ),
      openReading("$tapWord a neighbour's soil reading, a small square on the map, and read what it means."),
      addReading(Contaminant.lead, 'Test your own yard. $_pressWord the map where you are, and add a lead reading.'),
    ],
  ),
  Scenario(
    id: 'solarStorm',
    title: 'Solar storm',
    icon: Icons.flare_rounded,
    briefing:
        'The sun has thrown a cloud of charged gas at the Earth, a coronal mass ejection (CME). In March 1989 '
        'one of these blacked out Quebec for nine hours. A bigger one arrives tonight.',
    lesson:
        'A solar storm can\'t hurt you, but it can take the power with it, and then water, heat, cards and phones. '
        'Forecasters see one coming a day or two ahead: charge everything, fill containers with water, take out '
        'some cash, and download the maps you need while there is still a network.',
    par: _s(150),
    events: [
      ScriptedStorm(at: _s(3), notice: 'Official: extreme solar storm. Get ready for a power cut.', level: StormLevel.g5),
      ScriptedNotice(at: _s(30), notice: 'The power is out across the city. GPS jumps about.'),
      ScriptedReport(
        at: _s(40),
        notice: 'New report: a crash where the traffic lights are out.',
        ref: 'crash',
        says: 'Lights are out and two cars have hit each other. The crossing is blocked.',
        type: HazardType.roadBlocked,
        bearing: 60,
        meters: 500,
      ),
    ],
    objectives: [
      readAlert('An official alert has come in. Open it from the panel and read what to do.'),
      findA(PoiCategory.water, 'The pumps stop when the power does. Find drinking water with the Nearest button.'),
      confirmA(HazardType.roadBlocked, 'You can see the crash at the dark traffic lights. Open that report and confirm it.'),
    ],
  ),
  Scenario(
    id: 'emp',
    title: 'Electromagnetic pulse',
    icon: Icons.flash_off_rounded,
    briefing:
        'The lights went out, the car in front rolled to a stop and the phones are dead, all in the same second. '
        'High above the country something has gone off. This phone was in a metal box, so it still works.',
    lesson:
        'An electromagnetic pulse (EMP) doesn\'t hurt people, but it can leave a region without power for a long '
        'time. Keep a spare phone or radio in a sealed metal box (a Faraday cage), with water, food, cash and paper '
        'copies of what matters. No service can warn you of one: it is over before anyone could.',
    par: _s(180),
    events: [
      ScriptedReport(
        at: _s(3),
        notice: 'New report: an electromagnetic pulse.',
        ref: 'pulse',
        says: 'Flash high in the sky, then everything stopped: lights, cars, phones.',
        type: HazardType.emp,
        bearing: 320,
        meters: 1500,
        severity: HazardSeverity.extreme,
        details: {
          'emp': {'height': 'edgeOfSpace'},
        },
      ),
      ScriptedVotes(at: _s(15), notice: 'Others say it hit them too.', ref: 'pulse', kind: VoteKind.confirm),
      ScriptedNotice(at: _s(30), notice: 'Battery radio: fill containers with water, the pumps are stopping.'),
    ],
    objectives: [
      open(HazardType.emp, 'Open the report of the pulse. Read what it does, and what it doesn\'t.'),
      findA(PoiCategory.water, 'The pumps are stopping. Find drinking water with the Nearest button.'),
      findA(PoiCategory.medical, 'A neighbour\'s oxygen machine has stopped. Find the nearest medical help.'),
      reportA(HazardType.roadBlocked, 'Dead cars fill your street. Report a blocked road.'),
    ],
  ),
  Scenario(
    id: 'unrestInjuries',
    title: 'Unrest and injuries',
    icon: Icons.personal_injury_rounded,
    briefing: 'A protest has turned violent downtown. People are hurt, and police are closing streets.',
    lesson:
        'Learn basic first aid: firm pressure on bleeding saves lives. Keep a first aid kit at home '
        'and in the car, and know two ways out of your neighbourhood.',
    par: _s(120),
    events: [
      ScriptedReport(
        at: _s(3),
        notice: 'New report: unrest downtown.',
        ref: 'unrest',
        says: 'Windows broken, crowd running. Avoid the main street.',
        type: HazardType.unrest,
        bearing: 180,
        meters: 800,
      ),
      ScriptedVotes(at: _s(12), notice: 'Others confirmed the unrest.', ref: 'unrest', kind: VoteKind.confirm),
    ],
    objectives: [
      reportA(HazardType.police, 'Police are closing your street. Report police.'),
      reportA(HazardType.peopleHurt, 'Someone is hurt at the corner. Report people hurt.'),
      findA(PoiCategory.medical, 'Find the nearest medical help with the Nearest button.'),
    ],
  ),
];

/// Scenario details are stored as plain JSON; check they parse as the
/// typed details the map expects (a typo would silently draw no rings).
bool scenarioDetailsParse() {
  for (final s in scenarios) {
    for (final e in s.events) {
      if (e is! ScriptedReport) continue;
      final h = Hazard(
        id: 'x',
        type: e.type,
        severity: e.severity,
        latitude: 0,
        longitude: 0,
        reportedBy: 'x',
        reportedAt: DateTime.utc(2026),
        details: e.details,
      );
      if (e.details.containsKey('wind') && h.wind == null) return false;
      if (e.details.containsKey('nuclear') && h.nuclear == null) return false;
      if (e.details.containsKey('radiation') && h.radiation == null) return false;
      if (e.details.containsKey('tsunami') && h.tsunami == null) return false;
      if (e.details.containsKey('emp') && h.emp == null) return false;
    }
  }
  return true;
}

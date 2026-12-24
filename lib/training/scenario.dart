/// The pieces of a training scenario: what happens (scripted reports and
/// votes from pretend neighbours), what the player is asked to do, and how
/// it is scored. Plain Dart, so scenarios are unit-tested.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart' show IconData;

import '../coach/coach_step.dart';
import '../weather/solar_storm.dart';
import '../contamination/contaminants.dart';
import '../hazards/hazard.dart';
import '../hazards/hazard_details.dart';
import '../placement/place_flow.dart';
import '../platform/pointer.dart';
import '../pois/poi.dart';
import 'training_hooks.dart';

/// Something that happens at a set time after the scenario starts.
sealed class ScriptedEvent {
  const ScriptedEvent(this.at, this.notice);

  final Duration at;

  /// What the player is told, like a notification: "New report nearby:
  /// downed power lines, 600 m north".
  final String notice;
}

/// A pretend neighbour reports a hazard [meters] away at [bearing] from
/// the scenario's centre. [ref] names it for later votes.
class ScriptedReport extends ScriptedEvent {
  const ScriptedReport({
    required Duration at,
    required String notice,
    required this.ref,
    required this.type,
    required this.bearing,
    required this.meters,
    this.severity = HazardSeverity.high,
    this.details = const {},
    this.says = '',
  }) : super(at, notice);

  final String ref;
  final HazardType type;
  final double bearing, meters;
  final HazardSeverity severity;
  final Map<String, Object?> details;

  /// What the neighbour wrote. It is quoted on the report's page, and is how
  /// a true report is told from a doubtful one.
  final String says;
}

/// [count] pretend neighbours vote on the report named [ref].
class ScriptedVotes extends ScriptedEvent {
  const ScriptedVotes({
    required Duration at,
    required String notice,
    required this.ref,
    required this.kind,
    this.count = 2,
  }) : super(at, notice);

  final String ref;
  final VoteKind kind;
  final int count;
}

/// A pretend neighbour adds a soil or radiation reading [meters] away at
/// [bearing] from the scenario's centre.
class ScriptedSample extends ScriptedEvent {
  const ScriptedSample({
    required Duration at,
    required String notice,
    required this.contaminant,
    required this.value,
    required this.bearing,
    required this.meters,
  }) : super(at, notice);

  final Contaminant contaminant;
  final double value;
  final double bearing, meters;
}

/// A plain notice: a weather update, an official instruction.
class ScriptedNotice extends ScriptedEvent {
  const ScriptedNotice({required Duration at, required String notice}) : super(at, notice);
}

/// The authorities put out an alert about a solar storm: [level] on NOAA's
/// scale, for the coming [lasts].
class ScriptedStorm extends ScriptedEvent {
  const ScriptedStorm({
    required Duration at,
    required String notice,
    required this.level,
    this.lasts = const Duration(hours: 9),
  }) : super(at, notice);

  final StormLevel level;
  final Duration lasts;
}

/// The kinds of task there are. A demo teaches a kind once: whoever has
/// opened one report can open the next.
enum TaskKind {
  open('Read a report'),
  confirm('Confirm a report'),
  clear('Doubt a report'),
  report('Report something'),
  find('Find a place you need'),
  filter('Show only one kind'),
  route('Get to safety'),
  rings('Read the rings'),
  locate('Find yourself'),
  openReading('Read a soil test'),
  addReading('Add a soil test'),
  alert('Read an official alert');

  const TaskKind(this.label);

  /// What the demo calls it.
  final String label;
}

/// Something the player is asked to do, how to recognise it, and how it is
/// done.
class Objective {
  const Objective(this.text, this.done, {required this.kind, required this.steps, this.points = 100});

  final String text;
  final bool Function(TrainingAction action) done;
  final int points;
  final TaskKind kind;

  /// Every touch it takes, in order, on the real screen. The demo plays them
  /// and "Show me" points at the next one.
  final List<CoachStep> steps;
}

/// "Tap" with a finger, "Click" with a mouse.
String get tapWord => isDesktop ? 'Click' : 'Tap';

/// The report a step is about: any of [type], or the one the script calls
/// [ref].
String _marker(HazardType type, String? ref) => ref == null ? 'hazard.${type.name}' : 'hazard.@$ref';

String _lower(HazardType type) => type.label.toLowerCase();

// Common objectives, so scenarios read like a checklist.

/// Reports of [type], sent with the Report button.
Objective reportA(HazardType type, String text) =>
    Objective(text, (a) => a is ReportedHazard && a.type == type, kind: TaskKind.report, steps: _reporting(type));

/// The same with the pin or the countdown, which is what is practised where
/// a cloud or a wave is drawn from it.
Objective placeA(HazardType type, String text) =>
    Objective(text, (a) => a is PlacedIncident && a.type == type, kind: TaskKind.report, steps: _reporting(type));

List<CoachStep> _reporting(HazardType type) {
  final everyday = everydayKinds.where((k) => k.type == type).firstOrNull;
  final kind = everyday ?? reportPages(driving: false).last.firstWhere((k) => k.type == type);
  return [
    CoachStep('report', '$tapWord Report. It is always at the bottom of the map.'),
    if (everyday == null)
      CoachStep('tile.more', 'It isn\'t one of the everyday ones, so ${tapWord.toLowerCase()} More.'),
    CoachStep('tile.${type.name}', '$tapWord what you see: ${kind.short}.'),
    if (needsPin(type)) ...[
      if (type == HazardType.nuclearDetonation)
        const CoachStep(
          'place.details',
          'Bomb is where you pick the kind and its size. You can leave it as it is.',
          act: CoachAct.look,
        ),
      CoachStep(
        'map.middle',
        'Something this serious is checked first. Drag the map until the pin is on the right spot.',
        act: CoachAct.drag,
      ),
      CoachStep('place.report', 'When the pin is on the right spot, ${tapWord.toLowerCase()} Report it here.'),
    ] else ...[
      // Where you are is known: it sends itself.
      CoachStep(
        'place.now',
        'It goes by itself when the ring runs out, or ${tapWord.toLowerCase()} Report now. Cancel stops it.',
        unless: 'place.report',
      ),
      // It isn't: the pin says where.
      CoachStep(
        'place.report',
        'The pin shows where it goes. Drag the map to move it, then ${tapWord.toLowerCase()} Report it here.',
        optional: true,
      ),
    ],
  ];
}

Objective confirmA(HazardType type, String text, {String? ref}) => Objective(
  text,
  (a) => a is VotedOnHazard && a.type == type && a.kind == VoteKind.confirm && _isAbout(a, ref),
  kind: TaskKind.confirm,
  steps: [
    CoachStep(_marker(type, ref), 'This is the report. $tapWord it to open it.'),
    const CoachStep(
      'report.quote',
      'Read what they saw, and check it is what you see.',
      act: CoachAct.look,
      optional: true,
    ),
    CoachStep('report.still${ref == null ? '' : '.@$ref'}', 'You see it too, so ${tapWord.toLowerCase()} Still there.'),
  ],
);

Objective clearA(HazardType type, String text, {String? ref}) => Objective(
  text,
  (a) => a is VotedOnHazard && a.type == type && a.kind == VoteKind.clear && _isAbout(a, ref),
  kind: TaskKind.clear,
  steps: [
    CoachStep(_marker(type, ref), '$tapWord the report you doubt to open it.'),
    const CoachStep(
      'report.quote',
      'Read what they wrote. Does it match what you see?',
      act: CoachAct.look,
      optional: true,
    ),
    CoachStep(
      'report.gone${ref == null ? '' : '.@$ref'}',
      'It isn\'t there, so ${tapWord.toLowerCase()} It\'s gone. That warns others not to trust it.',
    ),
  ],
);

bool _isAbout(VotedOnHazard vote, String? ref) => ref == null || (vote.id?.endsWith('-$ref') ?? false);

Objective open(HazardType type, String text) => Objective(
  text,
  (a) => a is OpenedHazard && a.type == type,
  kind: TaskKind.open,
  steps: [
    CoachStep(
      _marker(type, null),
      'The moving picture on the map is the ${_lower(type)}. $tapWord it to read the report.',
    ),
    const CoachStep(
      'report.spread',
      'How far it could drift, which way, and how soon. Is that towards you?',
      act: CoachAct.look,
      optional: true,
    ),
    const CoachStep(
      'report.status',
      'Whether others have confirmed it, or it is only one person\'s word so far.',
      act: CoachAct.look,
      optional: true,
    ),
    const CoachStep(
      'report.still',
      'If you can see it yourself, say so here. It helps everybody nearby.',
      act: CoachAct.look,
      optional: true,
    ),
  ],
);

Objective findA(PoiCategory category, String text) => Objective(
  text,
  (a) => a is OpenedPlace && a.category == category,
  kind: TaskKind.find,
  steps: [
    CoachStep('nearest', '$tapWord Nearest to see what is close by.'),
    // Near a border there may be none on your side, and no way to finish.
    CoachStep(
      'border.cross',
      'There is none on this side of the border. This is only a drill, so ${tapWord.toLowerCase()} here to see the other side.',
      optional: true,
      unless: 'near.${category.name}',
    ),
    CoachStep(
      'near.${category.name}',
      'The closest of each kind. $tapWord the one you need: ${category.label.toLowerCase()}.',
    ),
  ],
);

Objective filterTo(HazardCategory category, String text) => Objective(
  text,
  (a) => a is FilteredHazards && a.shown.contains(category),
  kind: TaskKind.filter,
  steps: [
    CoachStep('menu', '$tapWord the menu.'),
    CoachStep('menu.hazards', '$tapWord Hazards for the list of every report.'),
    CoachStep('filter.${category.name}', '$tapWord ${category.label}. The map then shows only those.'),
  ],
);

/// A route that keeps clear of the hazards, or gets you out of one you are
/// already in. Most plumes blow over the middle of the map, where the
/// player starts, and no route from there avoids them entirely.
Objective routeAround(String text) => Objective(
  text,
  (a) => a is PlannedRoute && ((a.plan.avoided > 0 && !a.plan.throughHazard) || a.wayOut),
  kind: TaskKind.route,
  steps: [
    CoachStep('nearest', '$tapWord Nearest to choose somewhere to go.', unless: 'wayout'),
    CoachStep('near', '$tapWord a place. Those a hazard would reach before you are left out.', unless: 'wayout'),
    CoachStep('place.directions', '$tapWord Directions.', unless: 'wayout'),
    CoachStep(
      'wayout',
      'You are in its path, so there is a shortcut. $tapWord Way out for a route to the closest place that stays clear.',
      optional: true,
    ),
    const CoachStep('route', 'How long it takes, and whether it keeps clear of the danger.', act: CoachAct.look),
  ],
);

Objective readRings(String text) => Objective(
  text,
  (a) => a is ViewedNuclearRings,
  kind: TaskKind.rings,
  steps: [
    CoachStep(_marker(HazardType.nuclearDetonation, null), '$tapWord the detonation to open it.'),
    CoachStep(
      'rings.view',
      'What it does to people, or to buildings. $tapWord to switch. Each ring is explained below.',
    ),
  ],
);

Objective findMe(String text) => Objective(
  text,
  (a) => a is FoundMyLocation,
  kind: TaskKind.locate,
  steps: [
    const CoachStep(
      'map.middle',
      'Drag the map a little. Once it has moved off you, a button to come back shows up.',
      act: CoachAct.drag,
    ),
    // Only shown in a demo: the first press may ask to use your location, and
    // that question is yours to answer.
    CoachStep('locate', '$tapWord this round button to bring the map back to you.', act: CoachAct.look),
  ],
);

/// The official alert on the panel at the bottom of the map.
Objective readAlert(String text) => Objective(
  text,
  (a) => a is OpenedAlerts,
  kind: TaskKind.alert,
  steps: [
    CoachStep('alert', 'An official alert is written at the top of this panel. $tapWord it to read all of it.'),
    const CoachStep('alert.advice', 'What to do comes first, and why comes after it.', act: CoachAct.look),
  ],
);

Objective openReading(String text) => Objective(
  text,
  (a) => a is OpenedSample,
  kind: TaskKind.openReading,
  steps: [
    CoachStep('sample', 'The small squares are soil readings, coloured by how bad they are. $tapWord one.'),
    const CoachStep('sample.level', 'What the number means, and what to do about it.', act: CoachAct.look),
  ],
);

Objective addReading(Contaminant contaminant, String text) => Objective(
  text,
  (a) => a is AddedSample && a.contaminant == contaminant,
  kind: TaskKind.addReading,
  steps: [
    CoachStep(
      'map.middle',
      isDesktop ? 'Right-click the spot on the map.' : 'Hold your finger on the spot on the map.',
      act: CoachAct.press,
    ),
    CoachStep('spot.reading', '$tapWord Add a reading.'),
    const CoachStep('sample.value', 'Type the number from your test here, then add it below.', act: CoachAct.look),
  ],
);

class Scenario {
  const Scenario({
    required this.id,
    required this.title,
    required this.icon,
    required this.briefing,
    required this.lesson,
    required this.par,
    required this.events,
    required this.objectives,
  });

  /// Stable: stored with the player's stars.
  final String id;
  final String title;
  final IconData icon;

  /// The situation, read before starting.
  final String briefing;

  /// The "prepare before it happens" message on the finish card.
  final String lesson;

  /// Finishing every objective within this earns three stars.
  final Duration par;

  final List<ScriptedEvent> events;
  final List<Objective> objectives;

  /// The wind that blows in this scenario: that of its first scripted
  /// hazard that has one. Everything the player places drifts with it, so
  /// two plumes never blow opposite ways. Null when the script has no wind.
  Wind? get wind {
    for (final event in events) {
      if (event is! ScriptedReport) continue;
      if (Wind.fromJson(event.details['wind']) case final wind?) return wind;
    }
    return null;
  }

  /// The zoom a run opens at, so every scripted hazard is on the screen and
  /// not somewhere past its edge: an eruption 13 km away is no use unseen.
  /// Never closer than [closest], the map's usual opening zoom.
  /// [halfScreen] is half the screen's shorter side, in logical pixels.
  double openingZoom({required double latitude, required double halfScreen, required double closest}) {
    final farthest = events.whereType<ScriptedReport>().map((e) => e.meters).fold(0.0, math.max);
    if (farthest == 0) return closest;
    // Web Mercator: metres per pixel at zoom 0 at this latitude, halved by
    // each zoom level. A quarter more than the distance leaves a margin.
    final metersPerPixel = 156543.03 * math.cos(latitude * math.pi / 180);
    final fits = math.log(metersPerPixel * halfScreen / (farthest * 1.25)) / math.ln2;
    return math.min(fits, closest);
  }

  int get maxPoints => objectives.fold(0, (sum, o) => sum + o.points);
}

/// 0-3 stars: 3 for every objective within par, 2 for every objective, 1
/// for at least half, 0 otherwise.
int starsFor(Scenario scenario, Set<int> doneObjectives, Duration took) {
  final all = doneObjectives.length == scenario.objectives.length;
  if (all && took <= scenario.par) return 3;
  if (all) return 2;
  if (doneObjectives.length * 2 >= scenario.objectives.length) return 1;
  return 0;
}

/// Points: each objective's worth, plus up to 50% more for finishing fast.
int scoreFor(Scenario scenario, Set<int> doneObjectives, Duration took) {
  final base = [for (final i in doneObjectives) scenario.objectives[i].points].fold(0, (a, b) => a + b);
  if (doneObjectives.length < scenario.objectives.length) return base;
  final speed = (1 - took.inSeconds / (scenario.par.inSeconds * 2)).clamp(0.0, 1.0);
  return base + (base * 0.5 * speed).round();
}

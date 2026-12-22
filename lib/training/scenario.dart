/// The pieces of a training scenario: what happens (scripted reports and
/// votes from pretend neighbours), what the player is asked to do, and how
/// it is scored. Plain Dart, so scenarios are unit-tested.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart' show IconData;

import '../contamination/contaminants.dart';
import '../hazards/hazard.dart';
import '../hazards/hazard_details.dart';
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
  }) : super(at, notice);

  final String ref;
  final HazardType type;
  final double bearing, meters;
  final HazardSeverity severity;
  final Map<String, Object?> details;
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

/// Something the player is asked to do, and how to recognise it.
class Objective {
  const Objective(this.text, this.done, {this.points = 100});

  final String text;
  final bool Function(TrainingAction action) done;
  final int points;
}

// Common objectives, so scenarios read like a checklist.
Objective reportA(HazardType type, String text) => Objective(text, (a) => a is ReportedHazard && a.type == type);
Objective placeA(HazardType type, String text) => Objective(text, (a) => a is PlacedIncident && a.type == type);
Objective confirmA(HazardType type, String text) =>
    Objective(text, (a) => a is VotedOnHazard && a.type == type && a.kind == VoteKind.confirm);
Objective clearA(HazardType type, String text) =>
    Objective(text, (a) => a is VotedOnHazard && a.type == type && a.kind == VoteKind.clear);
Objective open(HazardType type, String text) => Objective(text, (a) => a is OpenedHazard && a.type == type);
Objective findA(PoiCategory category, String text) =>
    Objective(text, (a) => a is OpenedPlace && a.category == category);
Objective filterTo(HazardCategory category, String text) =>
    Objective(text, (a) => a is FilteredHazards && a.shown.contains(category));

/// A route that keeps clear of the hazards, or gets you out of one you are
/// already in. Most plumes blow over the middle of the map, where the
/// player starts, and no route from there avoids them entirely.
Objective routeAround(String text) => Objective(
  text,
  (a) => a is PlannedRoute && ((a.plan.avoided > 0 && !a.plan.throughHazard) || a.wayOut),
);
Objective readRings(String text) => Objective(text, (a) => a is ViewedNuclearRings);
Objective findMe(String text) => Objective(text, (a) => a is FoundMyLocation);
Objective openReading(String text) => Objective(text, (a) => a is OpenedSample);
Objective addReading(Contaminant contaminant, String text) =>
    Objective(text, (a) => a is AddedSample && a.contaminant == contaminant);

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

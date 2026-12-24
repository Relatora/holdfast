/// How the map tells a running training scenario what the player just did.
///
/// The map, the place sheet and the directions panel don't know training
/// exists; they report actions here, and nothing listens unless a scenario
/// is running. A static hook keeps those screens free of training code
/// paths; it costs one null check per action when no scenario runs.
library;

import 'dart:async';

import 'package:latlong2/latlong.dart';

import '../contamination/contaminants.dart';
import '../hazards/hazard.dart';
import '../pois/poi.dart';
import '../routing/router.dart';

sealed class TrainingAction {
  const TrainingAction();
}

class ReportedHazard extends TrainingAction {
  const ReportedHazard(this.type);
  final HazardType type;
}

/// The player put an incident on the map with the placing pin and reported
/// it. A report made any other way is only a [ReportedHazard]: placing is
/// the skill being practised, so the two count separately.
class PlacedIncident extends TrainingAction {
  const PlacedIncident(this.type, this.at);
  final HazardType type;
  final LatLng at;
}

class VotedOnHazard extends TrainingAction {
  const VotedOnHazard(this.type, this.kind, {this.id});
  final HazardType type;
  final VoteKind kind;

  /// Which report it was, where that matters.
  final String? id;
}

class OpenedHazard extends TrainingAction {
  const OpenedHazard(this.type);
  final HazardType type;
}

class ViewedNuclearRings extends TrainingAction {
  const ViewedNuclearRings();
}

class OpenedPlace extends TrainingAction {
  const OpenedPlace(this.category);
  final PoiCategory category;
}

class FilteredHazards extends TrainingAction {
  const FilteredHazards(this.shown);
  final Set<HazardCategory> shown;
}

/// The player added a contamination reading.
class AddedSample extends TrainingAction {
  const AddedSample(this.contaminant);
  final Contaminant contaminant;
}

/// The player opened a contamination reading.
class OpenedSample extends TrainingAction {
  const OpenedSample(this.contaminant);
  final Contaminant contaminant;
}

/// The player opened the official alerts.
class OpenedAlerts extends TrainingAction {
  const OpenedAlerts();
}

/// The player found their location (any method).
class FoundMyLocation extends TrainingAction {
  const FoundMyLocation();
}

class PlannedRoute extends TrainingAction {
  const PlannedRoute(this.plan, {this.wayOut = false});
  final RoutePlan plan;

  /// The route starts inside a hazard area and ends clear of them all. It
  /// has to cross the hazard to leave it, and is still the right answer.
  final bool wayOut;
}

abstract final class TrainingHooks {
  /// Set while a scenario runs.
  static void Function(TrainingAction action)? listener;

  /// Delivered in a microtask: some actions are reported from inside a
  /// `build` (a sheet showing nuclear rings), and the scenario updates its
  /// own UI in response, which must not happen mid-build.
  static void report(TrainingAction action) {
    final l = listener;
    if (l != null) scheduleMicrotask(() => l(action));
  }
}

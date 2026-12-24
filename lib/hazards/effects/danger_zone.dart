/// How far around a hazard its own ground reaches: what routes stay out of
/// and what counts as being in it, before any wind carries it further.
///
/// Plain Dart, and the one place these figures live, so directions never
/// lead through somewhere the outlook calls dangerous.
library;

import 'dart:math' as math;

import '../hazard.dart';
import '../hazard_details.dart';
import 'nuclear_effects.dart';

/// How far around a hazard a route should stay, by type. Floods, fires and
/// chemical spills cover an area; a downed line or a collapse blocks a
/// street. Contaminated water and an earthquake that is over don't affect
/// travel at all.
///
/// The nuclear and radiation figures are a floor: once effect rings and
/// wind plumes exist for a report, those shapes are avoided as well.
double avoidRadiusMeters(HazardType type) => switch (type) {
  // Falling rock and pyroclastic flows (fast avalanches of hot gas and ash)
  // are the deadly threat. Most deaths in eruptions happen this close, and
  // many observatories close as much ground first.
  HazardType.volcanicEruption => 10000,
  HazardType.nuclearDetonation => 5000,
  HazardType.volcanicAsh => 2000,
  // The Army's 2026 Iowa lead azide detonation evacuated a 5-mile
  // cone downwind; the plume covers that, this covers the site.
  HazardType.leadDust => 1500,
  HazardType.tsunami => 1500,
  HazardType.radiation => 1000,
  HazardType.fire || HazardType.chemicalSpill || HazardType.lava => 500,
  HazardType.flood || HazardType.gasLeak => 300,
  HazardType.unrest => 250,
  HazardType.police || HazardType.other => 100,
  HazardType.powerLines || HazardType.structuralCollapse => 60,
  HazardType.roadBlocked || HazardType.peopleHurt => 40,
  // The shaking is over, and it was everywhere: see shaking.dart.
  // So is a pulse: see pulse.dart.
  HazardType.contaminatedWater || HazardType.earthquake || HazardType.emp || HazardType.noInternet => 0,
  // Drivers are told of these and drive on: see HazardType.isTraffic.
  HazardType.trafficJam ||
  HazardType.crash ||
  HazardType.stoppedVehicle ||
  HazardType.roadObject ||
  HazardType.roadworks ||
  HazardType.roadWeather => 0,
};

/// How far to stay from a volcano that is on alert and not erupting: about
/// what is closed to people round one then. The full ten kilometres would
/// shut highways that are open.
const restlessVolcanoMeters = 3000.0;

/// A nuclear detonation with a known yield is avoided out to the furthest
/// of its 5 psi (collapsed buildings, blocked roads), burn and radiation
/// rings, rather than the type's fixed floor. A wildfire of a known size is
/// avoided over as much ground as it has burned.
double dangerZoneMeters(Hazard hazard) {
  if (hazard.wildfire case final fire? when hazard.type == HazardType.fire) {
    return math.max(fire.radiusMeters, avoidRadiusMeters(hazard.type));
  }
  if (hazard.eruption case final eruption? when hazard.type == HazardType.volcanicEruption && !eruption.erupting) {
    return restlessVolcanoMeters;
  }
  final nuclear = hazard.nuclear;
  if (nuclear == null) return avoidRadiusMeters(hazard.type);
  final reach = nuclearEffects(nuclear)
      .where((r) => r.kind != RingKind.lightBlast)
      .fold(0.0, (m, r) => math.max(m, r.radiusMeters));
  return math.max(reach, avoidRadiusMeters(hazard.type));
}

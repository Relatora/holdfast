/// Where a drifting hazard is likely to spread with the wind: a simple,
/// clearly-labelled estimate, not a dispersion model.
///
/// Plain Dart. A plume is drawn as a teardrop: a small circle around the
/// source, widening downwind at a fixed half-angle (about ±12°, roughly
/// twice the crosswind spread of a plume in neutral weather, Pasquill class
/// D), with a rounded far end. Its length is how far the wind carries
/// things in the given time, capped per hazard type. Real plumes depend on
/// terrain, stability and release height; the UI says "estimate".
library;

import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../hazard.dart';
import '../hazard_details.dart';
import 'nuclear_effects.dart';

/// The times shown as bands.
const plumeHours = [1, 3, 6];

/// Half-angle of the plume's widening, in degrees.
const _spreadDegrees = 12.0;

/// Below this the air is calm and things spread evenly in every direction.
const _calmKmh = 3.0;

/// How fast it creeps outward then.
const _calmMetersPerHour = 300.0;

class Plume {
  const Plume({required this.hours, required this.lengthMeters, required this.outline});

  final double hours;

  /// How far downwind the band reaches.
  final double lengthMeters;

  /// Closed polygon around the band.
  final List<LatLng> outline;
}

/// The source's own width and the furthest a type's plume is drawn.
({double sourceMeters, double maxMeters})? _plumeShape(Hazard hazard) {
  final nuclear = hazard.nuclear;
  return switch (hazard.type) {
    HazardType.gasLeak => (sourceMeters: 50.0, maxMeters: 5000.0),
    HazardType.chemicalSpill => (sourceMeters: 100.0, maxMeters: 10000.0),
    // Smoke rises from all of a large fire, and is drawn as far past it.
    HazardType.fire => (
        sourceMeters: math.max(300.0, hazard.wildfire?.radiusMeters ?? 0),
        maxMeters: 30000.0 + (hazard.wildfire?.radiusMeters ?? 0),
      ),
    HazardType.radiation => (sourceMeters: 200.0, maxMeters: 50000.0),
    // An eruption column throws ash hundreds of kilometres: the bands stop
    // at 200 km, as for ash reported on its own.
    HazardType.volcanicAsh || HazardType.volcanicEruption => (sourceMeters: 1000.0, maxMeters: 200000.0),
    // Lead dust settles out over tens of kilometres: for the 2026 Iowa
    // detonation the Army mapped meaningful deposits about 40 miles
    // (64 km) downwind. The bands show where it may have settled.
    HazardType.leadDust => (sourceMeters: 500.0, maxMeters: 60000.0),
    // Only a ground burst throws up local fallout; an air burst's fireball
    // never touches the ground.
    HazardType.nuclearDetonation when nuclear != null && nuclear.burst == BurstType.surface => (
        sourceMeters: nuclearEffects(nuclear).first.radiusMeters * 2,
        maxMeters: 300000.0,
      ),
    _ => null,
  };
}

/// Whether [hazard] is of a kind that spreads on the wind, with or without
/// the wind being known.
bool plumeDrifts(Hazard hazard) => _plumeShape(hazard) != null;

/// Plume bands for [hazard], smallest first; empty when the hazard doesn't
/// drift or no wind is known.
List<Plume> spreadPlumes(Hazard hazard) {
  final wind = hazard.wind;
  final shape = _plumeShape(hazard);
  if (wind == null || shape == null) return const [];
  final origin = LatLng(hazard.latitude, hazard.longitude);
  return [
    for (final hours in plumeHours)
      _plume(origin, wind, hours.toDouble(), shape.sourceMeters, shape.maxMeters),
  ];
}

/// The cloud as it is [hours] after it started (up to the last band: past
/// that the wind it was drawn with is out of date). Null when the hazard
/// doesn't drift, has no wind, or hasn't started.
Plume? plumeAfter(Hazard hazard, double hours) {
  final wind = hazard.wind;
  final shape = _plumeShape(hazard);
  if (wind == null || shape == null || hours < 0) return null;
  return _plume(
    LatLng(hazard.latitude, hazard.longitude),
    wind,
    math.min(hours, plumeHours.last.toDouble()),
    shape.sourceMeters,
    shape.maxMeters,
  );
}

/// How fast the front of [hazard]'s cloud moves, in metres an hour.
double? plumeFrontMetersPerHour(Hazard hazard) {
  final wind = hazard.wind;
  if (wind == null || _plumeShape(hazard) == null) return null;
  return wind.speedKmh < _calmKmh ? _calmMetersPerHour : wind.speedKmh * 1000;
}

/// Hours after it starts that [hazard]'s cloud first reaches [point], or
/// null if it never does within the last band. 0 at the source itself.
///
/// This is [plumeAfter] solved for time rather than an estimate of its own,
/// so "it reaches you at 3:10" and the cloud drawn at 3:10 always agree.
double? plumeReachesAfter(Hazard hazard, LatLng point) {
  final wind = hazard.wind;
  final shape = _plumeShape(hazard);
  if (wind == null || shape == null) return null;
  const distance = Distance();
  final origin = LatLng(hazard.latitude, hazard.longitude);
  final meters = distance.as(LengthUnit.Millimeter, origin, point) / 1000;
  final source = shape.sourceMeters;
  if (meters <= source) return 0;
  final lastHour = plumeHours.last.toDouble();
  if (wind.speedKmh < _calmKmh) {
    final hours = (meters - source) / _calmMetersPerHour;
    return hours <= lastHour ? hours : null;
  }

  // How far along the wind it is; the rest of the distance is across it.
  final angle = (distance.bearing(origin, point) - wind.towardDegrees) * math.pi / 180;
  final along = meters * math.cos(angle);
  if (along <= 0) return null; // upwind, outside the source

  // The front is a half circle of radius source + L·k round the tip of a
  // plume L long: (along − L)² + across² = (source + L·k)², smallest L.
  final k = math.tan(_spreadDegrees * math.pi / 180);
  final a = 1 - k * k, b = along + source * k, c = meters * meters - source * source;
  final discriminant = b * b - a * c;
  if (discriminant < 0) return null; // passes to one side
  final length = (b - math.sqrt(discriminant)) / a;
  // The other half of that circle is inside the plume, not its front.
  if (length > along || length > shape.maxMeters) return null;
  final hours = math.max(length, 0) / (wind.speedKmh * 1000);
  return hours <= lastHour ? hours : null;
}

Plume _plume(LatLng origin, Wind wind, double hours, double source, double max) {
  const distance = Distance();
  if (wind.speedKmh < _calmKmh) {
    // Calm: it creeps outward a little in every direction.
    final r = source + _calmMetersPerHour * hours;
    return Plume(
      hours: hours,
      lengthMeters: r,
      outline: [for (var a = 0; a < 360; a += 15) distance.offset(origin, r, a.toDouble())],
    );
  }

  final length = math.min(wind.speedKmh * 1000 * hours, max);
  final toward = wind.towardDegrees;
  final tan = math.tan(_spreadDegrees * math.pi / 180);
  final farHalfWidth = source + length * tan;
  final tip = distance.offset(origin, length, toward);

  final outline = <LatLng>[
    // Round the upwind side of the source...
    for (var a = 90; a <= 270; a += 15) distance.offset(origin, source, toward + a),
    // ...then out to the far end, round it, and back.
    for (var a = -90; a <= 90; a += 15) distance.offset(tip, farHalfWidth, toward + a),
  ];
  return Plume(hours: hours, lengthMeters: length, outline: outline);
}

/// Circles covering a plume band, for route avoidance (the router avoids
/// circles): spaced along the axis, each as wide as the plume there.
List<({LatLng center, double radius})> plumeCircles(Hazard hazard, {double hours = 3}) {
  final wind = hazard.wind;
  final shape = _plumeShape(hazard);
  if (wind == null || shape == null || wind.speedKmh < _calmKmh) return const [];
  const distance = Distance();
  final origin = LatLng(hazard.latitude, hazard.longitude);
  final length = math.min(wind.speedKmh * 1000 * math.min(hours, plumeHours.last), shape.maxMeters);
  final tan = math.tan(_spreadDegrees * math.pi / 180);
  final circles = <({LatLng center, double radius})>[];
  var along = 0.0;
  while (along <= length) {
    final radius = shape.sourceMeters + along * tan;
    circles.add((center: distance.offset(origin, along, wind.towardDegrees), radius: radius));
    along += math.max(radius, 100);
  }
  return circles;
}

/// The axis of a hazard's [hours] band, for animating along it: where it
/// starts, which way it runs, how wide it is at the source and how fast it
/// widens. Null when the hazard doesn't drift, has no wind, or the air is
/// calm (no direction to animate).
({LatLng origin, double towardDegrees, double sourceMeters, double lengthMeters, double widening})? plumeAxis(
  Hazard hazard, {
  int hours = 6,
}) {
  final wind = hazard.wind;
  final shape = _plumeShape(hazard);
  if (wind == null || shape == null || wind.speedKmh < _calmKmh) return null;
  return (
    origin: LatLng(hazard.latitude, hazard.longitude),
    towardDegrees: wind.towardDegrees,
    sourceMeters: shape.sourceMeters,
    lengthMeters: math.min(wind.speedKmh * 1000 * hours, shape.maxMeters),
    widening: math.tan(_spreadDegrees * math.pi / 180),
  );
}

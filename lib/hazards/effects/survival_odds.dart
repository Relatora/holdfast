/// The chance of living through a nuclear detonation, from how far away it
/// is and what is around you.
///
/// Plain Dart. The blast, the heat and the first burst of radiation are
/// worked out one by one and then combined, from the same published scaling
/// as the rings (see nuclear_effects.dart):
///
/// * Blast deaths follow the US Office of Technology Assessment, *The Effects
///   of Nuclear War* (1979): about 5% between 2 and 5 psi, 50% between 5 and
///   12 psi, 98% above 12 psi, for people in ordinary homes.
/// * The heat falls off a little faster than with the square of the distance,
///   and only reaches those it can see. Deep burns with no hospital left to
///   treat them kill about half.
/// * Radiation: without care about half die at 450 rem (Glasstone & Dolan,
///   1977). It falls by a factor e every 250 m or so near the ground.
///
/// What a shelter takes off is a round number, not a measurement: buildings
/// differ enormously. The page that shows this says it is a rough estimate,
/// and that it leaves out fires, and the fallout that comes later.
library;

import 'dart:math' as math;

import '../hazard_details.dart';
import 'nuclear_effects.dart';

/// Where you are when it goes off.
enum Shelter {
  outside('Outside', blast: 1, heat: 1, radiation: 1),
  house('In a house', blast: 1, heat: 0, radiation: 0.7),
  basement('Basement or concrete building', blast: 0.5, heat: 0, radiation: 0.1);

  const Shelter(this.label, {required this.blast, required this.heat, required this.radiation});

  final String label;

  /// How much of each still reaches you.
  final double blast, heat, radiation;
}

/// The share of people who live, 0 to 1, of those [meters] from [bomb] and
/// in [shelter].
double survivalOdds(NuclearDetails bomb, double meters, Shelter shelter) {
  final rings = {for (final r in nuclearEffects(bomb)) r.kind: r.radiusMeters};
  if (meters <= rings[RingKind.fireball]!) return 0;

  final psi = _overpressure(
    meters,
    psi20: rings[RingKind.heavyBlast]!,
    psi5: rings[RingKind.moderateBlast]!,
    psi1: rings[RingKind.lightBlast]!,
  );
  final byBlast = _curve(psi * shelter.blast, const [
    (1.5, 0),
    (3.5, 0.05),
    (5, 0.2),
    (8, 0.5),
    (12, 0.88),
    (20, 0.99),
  ]);

  final heat = math.pow(rings[RingKind.thermal]! / meters, 2.2) * shelter.heat;
  final byHeat = _curve(heat, const [(0.5, 0), (1, 0.5), (2, 0.95), (3, 1)]);

  final rem = 500 * math.exp((rings[RingKind.radiation]! - meters) / 250) * shelter.radiation;
  final byRadiation = _curve(rem, const [(150, 0), (300, 0.15), (450, 0.5), (650, 0.9), (1000, 1)]);

  return (1 - byBlast) * (1 - byHeat) * (1 - byRadiation);
}

/// Between the three distances that are known, pressure follows a straight
/// line when both are drawn on a log scale, and carries on past their ends.
double _overpressure(double meters, {required double psi20, required double psi5, required double psi1}) {
  double between(double rNear, double pNear, double rFar, double pFar) {
    final slope = math.log(pFar / pNear) / math.log(rFar / rNear);
    return pNear * math.pow(meters / rNear, slope);
  }

  return meters < psi5 ? between(psi20, 20, psi5, 5) : between(psi5, 5, psi1, 1);
}

double _curve(double x, List<(double, double)> points) {
  if (x <= points.first.$1) return points.first.$2;
  for (var i = 1; i < points.length; i++) {
    final (x0, y0) = points[i - 1];
    final (x1, y1) = points[i];
    if (x <= x1) return y0 + (y1 - y0) * (x - x0) / (x1 - x0);
  }
  return points.last.$2;
}

/// As people say it, and no finer than the estimate is: "55 in 100".
String oddsLabel(double odds) {
  final percent = odds * 100;
  if (percent < 1) return 'Under 1 in 100';
  if (percent < 5) return '${percent.round()} in 100';
  if (percent > 97) return 'Nearly all';
  return '${(percent / 5).round() * 5} in 100';
}

/// How long after the flash the blast arrives. It starts out faster than
/// sound and slows down to it, so this is a little late for somewhere close.
Duration blastArrives(double meters) => Duration(milliseconds: (meters / 0.35).round());

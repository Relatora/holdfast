/// A trip that calls at more than one place: joining the ways between them
/// into one route, and finding the quickest order.
///
/// Plain Dart, no Flutter, so it is tested directly.
library;

import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'router.dart';

/// Somewhere a trip goes: a stop on the way, or the end of it.
class TripStop {
  const TripStop(this.at, this.label);

  final LatLng at;
  final String label;

  @override
  bool operator ==(Object other) => other is TripStop && other.at == at && other.label == label;
  @override
  int get hashCode => Object.hash(at, label);

  @override
  String toString() => label;
}

/// One route out of [parts], which follow on from each other. [calls] is what
/// to call the place each part but the last ends at.
RoutePlan joinParts(List<RoutePlan> parts, List<String> calls) {
  assert(parts.length == calls.length + 1, 'every part but the last ends at a stop');
  if (parts.length == 1) return parts.single;
  final legs = <RouteLeg>[], stops = <RouteStop>[];
  for (final (i, part) in parts.indexed) {
    if (i == calls.length) {
      legs.addAll(part.legs);
      break;
    }
    // Each part ends with "Arrive at your destination", which a stop isn't.
    final last = part.legs.last, end = last.steps.last;
    legs
      ..addAll(part.legs.take(part.legs.length - 1))
      ..add(
        RouteLeg(
          kind: last.kind,
          points: last.points,
          meters: last.meters,
          duration: last.duration,
          limits: last.limits,
          signs: last.signs,
          paces: last.paces,
          steps: [
            ...last.steps.take(last.steps.length - 1),
            RouteStep(instruction: 'Stop at ${calls[i]}', meters: end.meters, turn: end.turn, at: end.at),
          ],
        ),
      );
    stops.add(RouteStop(calls[i], legs.length));
  }
  return RoutePlan(
    mode: parts.first.mode,
    legs: legs,
    stops: stops,
    // One hazard can be near several parts: the most any of them keeps clear
    // of is the least that is sure to be true of them all.
    avoided: parts.map((p) => p.avoided).reduce(math.max),
    throughHazard: parts.any((p) => p.throughHazard),
    through: {for (final p in parts) ...p.through},
    crossesBorder: parts.any((p) => p.crossesBorder),
  );
}

/// The quickest order to call at the places of [seconds], or null when no
/// order reaches them all.
///
/// `seconds[0][j]` is the way from the start to place `j`, and
/// `seconds[i + 1][j]` from place `i` to place `j`; infinite where there is
/// none. With [keepLast] the last place stays the end of the trip.
///
/// It tries every order, but only once for each set of places already
/// visited: nine places take 40,000 sums, not 360,000 orders.
({List<int> order, double seconds})? quickestOrder(List<List<double>> seconds, {bool keepLast = true}) {
  final n = seconds.length - 1;
  if (n == 0) return (order: const [], seconds: 0);
  final all = 1 << n;
  final best = List.generate(all, (_) => List.filled(n, double.infinity));
  final came = List.generate(all, (_) => List.filled(n, -1));
  for (var j = 0; j < n; j++) {
    best[1 << j][j] = seconds[0][j];
  }
  for (var been = 1; been < all; been++) {
    for (var i = 0; i < n; i++) {
      if (!best[been][i].isFinite) continue;
      for (var j = 0; j < n; j++) {
        if (been & (1 << j) != 0) continue;
        final then = been | (1 << j), so = best[been][i] + seconds[i + 1][j];
        if (so < best[then][j]) {
          best[then][j] = so;
          came[then][j] = i;
        }
      }
    }
  }
  var end = n - 1;
  if (!keepLast) {
    for (var j = 0; j < n; j++) {
      if (best[all - 1][j] < best[all - 1][end]) end = j;
    }
  }
  final total = best[all - 1][end];
  if (!total.isFinite) return null;
  final order = <int>[];
  for (var been = all - 1, at = end; at >= 0;) {
    order.insert(0, at);
    final before = came[been][at];
    been ^= 1 << at;
    at = before;
  }
  return (order: order, seconds: total);
}

/// Where in [places] a stop at [at] makes for the smallest detour as the crow
/// flies, on a trip from [from]. Never after the end.
int smallestDetour(LatLng at, LatLng? from, List<TripStop> places) {
  const distance = Distance();
  var best = 0, least = double.infinity;
  for (final (i, next) in places.indexed) {
    final before = i == 0 ? from : places[i - 1].at;
    if (before == null) continue;
    final further = distance(before, at) + distance(at, next.at) - distance(before, next.at);
    if (further < least) {
      least = further;
      best = i;
    }
  }
  return best;
}

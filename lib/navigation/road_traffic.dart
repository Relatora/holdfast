/// How the traffic moves on the road of a trip: which stretches of it are
/// slow, and which stand still.
///
/// Only what somebody knows is here. A stretch nothing is known of is left as
/// it is, never shown as free: that nobody said so doesn't mean it is.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../hazards/hazard.dart';
import '../hazards/same_event.dart' show isYourSide;
import '../pois/poi.dart' show formatDistance;
import '../routing/router.dart';
import 'route_track.dart';

/// The mildest first.
enum Traffic {
  slow('Slow traffic'),
  standing('A traffic jam');

  const Traffic(this.words);
  final String words;
}

/// A stretch of the road, from and to so many metres down it.
@immutable
class TrafficStretch {
  const TrafficStretch(this.from, this.to, this.traffic);
  final double from, to;
  final Traffic traffic;

  double get length => to - from;

  @override
  bool operator ==(Object other) =>
      other is TrafficStretch && other.from == from && other.to == to && other.traffic == traffic;

  @override
  int get hashCode => Object.hash(from, to, traffic);

  @override
  String toString() => '${traffic.name} ${from.round()}-${to.round()}';
}

/// A jam is reported by somebody standing in it, and cars go on joining the
/// end of it: more of it lies before that spot than after.
const jamBefore = 600.0, jamAfter = 200.0;

/// What the reported jams among [hazards] mean for the road of [track].
List<TrafficStretch> reportedJams(RouteTrack track, Iterable<Hazard> hazards) {
  final found = <TrafficStretch>[];
  for (final hazard in hazards) {
    if (hazard.type != HazardType.trafficJam) continue;
    final traffic = hazard.severity.index >= HazardSeverity.high.index ? Traffic.standing : Traffic.slow;
    for (final place in hazard.everywhere) {
      final at = LatLng(place.latitude, place.longitude);
      for (final along in track.passes(at, NavTracker.trafficMeters)) {
        if (track.kindAt(along) != LegKind.car || !isYourSide(place, track.bearingAt(along))) continue;
        // Not round the corner: nothing is known of the road you turn out of.
        final (from, to) = track.roadAround(along);
        found.add(TrafficStretch(math.max(from, along - jamBefore), math.min(to, along + jamAfter), traffic));
      }
    }
  }
  return layTraffic(found);
}

/// [all] as stretches in order that don't overlap. Where two do, the worse
/// one counts.
List<TrafficStretch> layTraffic(Iterable<TrafficStretch> all) {
  final open = [
    for (final s in all)
      if (s.length > 0) s,
  ]..sort((a, b) => a.from.compareTo(b.from));
  final cuts = {for (final s in open) ...[s.from, s.to]}.toList()..sort();
  final laid = <TrafficStretch>[];
  final here = <TrafficStretch>[];
  var next = 0;
  for (var i = 0; i + 1 < cuts.length; i++) {
    final from = cuts[i], to = cuts[i + 1];
    here.removeWhere((s) => s.to <= from);
    while (next < open.length && open[next].from <= from) {
      here.add(open[next++]);
    }
    if (here.isEmpty) continue;
    final worst = Traffic.values[here.map((s) => s.traffic.index).reduce(math.max)];
    final last = laid.lastOrNull;
    if (last != null && last.to == from && last.traffic == worst) {
      laid.last = TrafficStretch(last.from, to, worst);
    } else {
      laid.add(TrafficStretch(from, to, worst));
    }
  }
  return laid;
}

/// The next of [stretches] for somebody [along] metres down the road, in a
/// sentence; null when there is none.
String? trafficAhead(List<TrafficStretch> stretches, double along) {
  final next = stretches.where((s) => s.to > along + 20).firstOrNull;
  if (next == null) return null;
  final still = formatDistance(next.to - math.max(along, next.from));
  return next.from <= along
      ? '${next.traffic.words} for another $still.'
      : '${next.traffic.words} in ${formatDistance(next.from - along)}, for $still.';
}

/// What to know of [stretches] before setting off; null when there are none.
String? trafficOnTheWay(List<TrafficStretch> stretches) {
  if (stretches.isEmpty) return null;
  final worst = Traffic.values[stretches.map((s) => s.traffic.index).reduce(math.max)];
  final meters = stretches.fold(0.0, (sum, s) => sum + s.length);
  return '${worst.words} on ${formatDistance(meters)} of the way.';
}

/// The traffic on the road of a trip, kept up to date and worked out once for
/// all who show it: the map, the panel and the car.
class RoadTraffic extends ChangeNotifier {
  RoadTraffic({required this.hazards, this.clock = DateTime.now});

  /// The reports to go by.
  final List<Hazard> Function() hazards;
  final DateTime Function() clock;

  /// A report runs out without anybody saying so.
  static const lasts = Duration(seconds: 30);

  RoutePlan? _plan;
  List<TrafficStretch> _stretches = const [];
  DateTime? _at;

  RouteTrack? _planned;

  /// Something it goes by has changed.
  void changed() {
    _at = null;
    notifyListeners();
  }

  List<TrafficStretch> on(RouteTrack? track) {
    if (track == null || track.plan.mode != TravelMode.car) return const [];
    final now = clock();
    if (!identical(track.plan, _plan) || _at == null || now.difference(_at!).abs() > lasts) {
      _plan = track.plan;
      _at = now;
      final found = reportedJams(track, hazards());
      // The same list for as long as it says the same: others compare it.
      if (!listEquals(found, _stretches)) _stretches = found;
    }
    return _stretches;
  }

  /// The road of [plan], for what is shown before setting off.
  RouteTrack trackOf(RoutePlan plan) =>
      identical(_planned?.plan, plan) ? _planned! : _planned = RouteTrack(plan);
}

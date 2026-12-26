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
import '../navigation/route_track.dart';
import '../pois/parking_price.dart' show InSentence;
import '../pois/poi.dart' show formatDistance;
import '../routing/router.dart';
import 'road_cells.dart';
import 'shared_speeds.dart';
import 'traffic_stretch.dart';

export 'traffic_stretch.dart';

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

/// The next of [stretches] for somebody [along] metres down the road, in a
/// sentence; null when there is none.
String? trafficAhead(List<TrafficStretch> stretches, double along) {
  final next = stretches.where((s) => s.to > along + 20).firstOrNull;
  if (next == null) return null;
  final from = math.max(along, next.from), still = formatDistance(next.to - from);
  final extra = _extraWords(extraUntil([next], next.to) - extraUntil([next], from));
  return next.from <= along
      ? '${next.traffic.words} for another $still$extra.'
      : '${next.traffic.words} in ${formatDistance(next.from - along)}, for $still$extra.';
}

/// What to know of [stretches] before setting off; null when there are none.
String? trafficOnTheWay(List<TrafficStretch> stretches) {
  if (stretches.isEmpty) return null;
  String? on(Traffic kind) {
    final meters = stretches.where((s) => s.traffic == kind).fold(0.0, (sum, s) => sum + s.length);
    return meters == 0 ? null : '${kind.words} on ${formatDistance(meters)}';
  }

  final all = [?on(Traffic.standing), ?on(Traffic.slow)];
  final extra = stretches.fold(0.0, (sum, s) => sum + s.extra);
  return '${[all.first, for (final next in all.skip(1)) next.inSentence].join(' and ')} of the way${_extraWords(extra)}.';
}

/// ", 4 min longer than usual", from half a minute on.
String _extraWords(double seconds) => seconds < 30 ? '' : ', ${math.max(1, (seconds / 60).round())} min longer than usual';

/// Slower than this share of the usual speed is slow traffic, and slower than
/// that a jam.
const slowPace = 0.6, standingPace = 0.3;

/// What the shared speeds say of [cells], the road of [track].
List<TrafficStretch> sharedSlowness(
  RouteTrack track,
  List<RoadCell> cells,
  double? Function(RoadCell) paceOf,
) => layTraffic([
  for (final cell in cells)
    if (paceOf(cell) case final pace? when pace < slowPace)
      TrafficStretch(
        cell.from,
        cell.to,
        pace < standingPace ? Traffic.standing : Traffic.slow,
        // Nobody can say how long standing still takes.
        extra: (track.usualSecondsAt(cell.to) - track.usualSecondsAt(cell.from)) * (1 / math.max(pace, 0.1) - 1),
      ),
]);

class _Road {
  _Road(this.cells);

  final List<RoadCell> cells;
  List<TrafficStretch> stretches = const [];

  /// When, and after how many changes, that was worked out.
  DateTime? at;
  int changes = 0;
}

/// The traffic on the road of a trip, kept up to date and worked out once for
/// all who show it: the map, the panel and the car.
class RoadTraffic extends ChangeNotifier {
  RoadTraffic({required this.hazards, this.speeds, this.clock = DateTime.now}) {
    speeds?.addListener(changed);
  }

  /// The reports to go by.
  final List<Hazard> Function() hazards;

  /// What other drivers share.
  final SharedSpeeds? speeds;
  final DateTime Function() clock;

  /// A report runs out without anybody saying so.
  static const lasts = Duration(seconds: 30);

  /// What is known of each road: the trip's own, and the other ways there.
  final _roads = Expando<_Road>();
  int _changes = 0;

  RouteTrack? _planned;

  /// Something it goes by has changed.
  void changed() {
    _changes++;
    notifyListeners();
  }

  /// Where the road of [track] is slow. From then on the times along the track
  /// count with it.
  List<TrafficStretch> on(RouteTrack? track) {
    if (track == null || track.plan.mode != TravelMode.car) return const [];
    final road = _roads[track.plan] ??= _Road(speeds == null ? const [] : roadCells(track));
    final now = clock(), at = road.at;
    if (at == null || road.changes != _changes || now.difference(at).abs() > lasts) {
      road
        ..at = now
        ..changes = _changes;
      speeds?.want({for (final cell in road.cells) cell.square});
      final found = layTraffic([
        ...reportedJams(track, hazards()),
        if (speeds case final speeds?) ...sharedSlowness(track, road.cells, speeds.paceOf),
      ]);
      // The same list for as long as it says the same: others compare it.
      if (!listEquals(found, road.stretches)) road.stretches = found;
    }
    return track.traffic = road.stretches;
  }

  /// The road of [plan] with its traffic, for what is shown before setting off.
  RouteTrack planned(RoutePlan plan) {
    final track = identical(_planned?.plan, plan) ? _planned! : _planned = RouteTrack(plan);
    on(track);
    return track;
  }

  @override
  void dispose() {
    speeds?.removeListener(changed);
    super.dispose();
  }
}

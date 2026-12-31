/// Which junction somebody means who says "there is a traffic light here".
///
/// They say it where they stand, or some seconds after they drove past. The
/// sign belongs at the junction, and has to be put on the very same spot by
/// everybody who adds it, or no two of them would ever agree.
///
/// Plain Dart.
library;

import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../navigation/route_track.dart' show RouteTrack;
import '../pois/poi.dart' show distanceMeters;
import '../routing/road_signs.dart';
import '../routing/routing_graph.dart';
import 'added_sign.dart';

/// A road that cars come to a junction by.
class Approach {
  const Approach(this.way, this.road);

  /// Which way they are going then, in degrees.
  final int way;

  /// The name of the road, if it has one.
  final String? road;

  /// "north", "south-east"…
  String get direction => const [
    'north', 'north-east', 'east', 'south-east', 'south', 'south-west', 'west', 'north-west', //
  ][((way + 22.5) ~/ 45) % 8];
}

class Junction {
  const Junction._(this.at, this.also, this.approaches, this._signs, {required this.minor});

  final LatLng at;

  /// Its other corners, where it is more than one point.
  final List<LatLng> also;

  /// The roads that lead to it, the busiest first.
  final List<Approach> approaches;

  /// It is only one because of a way in: to a car park, a yard. There are
  /// lights at the entrance of many a mall, but a real junction near by is
  /// more likely to be meant.
  final bool minor;

  /// The signs that the map has here, each with the way it is for.
  final List<(RoadSign, int)> _signs;

  /// "Front Street and George Street", or as much of it as the map knows.
  String get name {
    final roads = {for (final a in approaches) ?a.road}.take(2);
    return switch (roads.length) {
      0 => 'this junction',
      1 => 'a junction on ${roads.first}',
      _ => roads.join(' and '),
    };
  }

  /// The same, to stand by itself in a list.
  String get title => approaches.any((a) => a.road != null) ? '${name[0].toUpperCase()}${name.substring(1)}' : 'A junction';

  /// Whether the map has [sign] here already, for those going [way]. Lights
  /// are for everybody.
  bool has(RoadSign sign, {num? way}) => _signs.any(
    (s) => s.$1 == sign && (sign == RoadSign.light || way != null && turnBetween(s.$2, way) <= AddedSign.sameWay),
  );
}

/// The junctions within [radius] metres of [at], the nearest first: where at
/// least three stretches of road meet that cars use.
List<Junction> junctionsNear(RoutingGraph graph, LatLng at, double radius) {
  Iterable<int> halvesAt(int v) => graph.adjacency
      .getRange(graph.adjacencyStart[v], graph.adjacencyStart[v + 1])
      .where((half) => graph.edgeModes[half >> 1] & ModeBits.car != 0);
  bool isRoad(int half) => switch (graph.classOf(half >> 1)) {
    RoadClass.service || RoadClass.track || RoadClass.pedestrian => false,
    _ => true,
  };
  double apart(LatLng place, int v) =>
      distanceMeters(place.latitude, place.longitude, graph.vertexLat[v] / 1e6, graph.vertexLon[v] / 1e6);

  /// The points of the junction at [v]: the junctions that a short piece of
  /// road leads to from there, and on from those.
  Set<int> cornersOf(int v, LatLng place) {
    final corners = {v}, next = [v];
    while (next.isNotEmpty && corners.length <= AddedSign.mostCorners) {
      for (final half in halvesAt(next.removeLast()).where(isRoad)) {
        final edge = half >> 1, other = half & 1 == 0 ? graph.edgeTo[edge] : graph.edgeFrom[edge];
        if (corners.contains(other) || apart(place, other) > _acrossMeters) continue;
        if (halvesAt(other).where(isRoad).length < 3) continue;
        corners.add(other);
        next.add(other);
      }
    }
    return corners;
  }

  final around = _verticesNear(graph, at, radius + AddedSign.sameMeters);
  final found = <(double, Junction)>[];
  for (final (v, meters) in around) {
    if (meters > radius) continue;
    final halves = halvesAt(v).toList();
    if (halves.length < 3) continue;
    halves.sort((a, b) => graph.edgeClass[a >> 1].compareTo(graph.edgeClass[b >> 1]));
    final place = graph.vertex(v), minor = halves.where(isRoad).length < 3;
    final corners = minor ? {v} : cornersOf(v, place);
    final approaches = <Approach>[];
    for (final half in halves) {
      if (!_leadsTo(graph, half)) continue;
      final approach = Approach(_wayIn(graph, v, half), graph.nameOf(half >> 1));
      // The two halves of one road come in side by side.
      if (approaches.any((a) => a.road == approach.road && turnBetween(a.way, approach.way) < 30)) continue;
      approaches.add(approach);
    }
    found.add((
      meters,
      Junction._(
        place,
        [for (final corner in corners) if (corner != v) graph.vertex(corner)],
        approaches,
        [
          // Not only at this very point: the sign stands at the stop line, and
          // a wide junction is several points.
          for (final (w, _) in around)
            if (corners.contains(w) || apart(place, w) <= _stopLineMeters)
              for (final half in halvesAt(w))
                // As seen from here a stretch that leaves forwards is driven
                // backwards by whoever arrives on it.
                if (graph.signAtEnd(half >> 1, backwards: half & 1 == 0) case final sign?
                    when _leadsTo(graph, half))
                  (sign, _wayIn(graph, w, half)),
        ],
        minor: minor,
      ),
    ));
  }
  found.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, junction) in found) junction];
}

/// From one half of a divided road to the other.
const _acrossMeters = 35.0;

/// From the middle of a junction to where the cars wait.
const _stopLineMeters = 25.0;

/// So much nearer a way in has to be, to be meant rather than a junction.
const _minorMeters = 40.0;

/// The junction that somebody means who presses on the map at [at].
Junction? junctionAt(RoutingGraph graph, LatLng at) {
  double off(Junction junction) =>
      const Distance().distance(at, junction.at) + (junction.minor ? _minorMeters / 2 : 0);
  Junction? best;
  for (final junction in junctionsNear(graph, at, AddedSign.sameMeters)) {
    if (best == null || off(junction) < off(best)) best = junction;
  }
  return best;
}

/// Whether a car may come towards the junction on [half], a stretch as seen
/// from there.
bool _leadsTo(RoutingGraph graph, int half) =>
    half & 1 == 1 || graph.edgeFlags[half >> 1] & EdgeFlags.carOneway == 0;

/// Which way a car goes that arrives at [v] on [half].
int _wayIn(RoutingGraph graph, int v, int half) {
  final edge = half >> 1, away = half & 1 == 0;
  final from = graph.shapeStart[edge], to = graph.shapeStart[edge + 1];
  LatLng shape(int i) => LatLng(graph.shapeLat[i] / 1e6, graph.shapeLon[i] / 1e6);
  final here = graph.vertex(v);
  // The last bit of it, but more than the kink at the very end.
  final points = [
    if (away) ...[for (var i = from; i < to; i++) shape(i), graph.vertex(graph.edgeTo[edge])]
    else ...[for (var i = to - 1; i >= from; i--) shape(i), graph.vertex(graph.edgeFrom[edge])],
  ];
  final before = points.firstWhere((p) => const Distance().distance(p, here) >= 15, orElse: () => points.last);
  return const Distance().bearing(before, here).round() % 360;
}

List<(int, double)> _verticesNear(RoutingGraph graph, LatLng at, double radius) {
  final lat = (at.latitude * 1e6).round(), lon = (at.longitude * 1e6).round();
  final high = (radius / 111195 * 1e6).ceil();
  final wide = (high / math.max(0.01, math.cos(at.latitude * math.pi / 180))).ceil();
  const around = 360000000;
  return [
    for (var v = 0; v < graph.vertexCount; v++)
      if ((graph.vertexLat[v] - lat).abs() <= high)
        if ((graph.vertexLon[v] - lon).abs() case final east when east <= wide || around - east <= wide)
          if (distanceMeters(at.latitude, at.longitude, graph.vertexLat[v] / 1e6, graph.vertexLon[v] / 1e6)
              case final meters when meters <= radius)
            (v, meters),
  ];
}

/// The junction that somebody means who says so [along] metres down the road of
/// [track], and which way they came to it. Null when none is near enough to be
/// sure: a sign in the wrong place is worse than none.
///
/// You see it, you pass it, you press: so it is mostly behind you. Ahead it is
/// only when you stand before it.
({Junction junction, int way})? junctionOnTheWay(RoutingGraph graph, RouteTrack track, double along) {
  ({Junction junction, int way})? best;
  var least = double.infinity;
  for (final junction in junctionsNear(graph, track.pointAt(along), behindMeters)) {
    for (final there in track.passes(junction.at, 12)) {
      final behind = along - there;
      if (behind > behindMeters || behind < -aheadMeters) continue;
      // Ten metres past one, that is the one; ten metres before the next, it
      // is that. Halfway, the one that you have been at.
      final off = (behind >= 0 ? behind : -behind * 2) + (junction.minor ? _minorMeters : 0);
      if (off >= least) continue;
      least = off;
      best = (junction: junction, way: track.bearingAt(math.max(0, there - 8)).round() % 360);
    }
  }
  return best;
}

/// Ten seconds in town.
const behindMeters = 150.0;

/// Third in the queue at the lights.
const aheadMeters = 35.0;

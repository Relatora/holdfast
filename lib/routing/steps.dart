/// Puts a way over the streets into words: "Turn left onto Bank St", "Take
/// the ramp to Highway 402", "Keep right".
///
/// Plain Dart. The same steps are the list on the phone, the sign in the car
/// and what the voice says, so each has to make sense heard once.
library;

import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'lanes.dart';
import 'router.dart' show RouteStep, Turn;
import 'road_signs.dart';
import 'routing_graph.dart';

/// A stretch of one street, in the direction it is travelled.
class WayPiece {
  const WayPiece(this.edge, this.shape, this.meters, {this.backwards = false, this.sign});
  final int edge;

  /// Against the direction it is drawn in.
  final bool backwards;
  final List<LatLng> shape;
  final double meters;

  /// What a car comes to at the end of it.
  final RoadSign? sign;
}

/// Pieces told as one step: a street under one name, or a ramp up to where it
/// forks.
class _Group {
  _Group(
    WayPiece piece,
    this.first, {
    required this.label,
    required this.named,
    required this.spoken,
    required this.cls,
    this.side,
    this.same = false,
    this.boat = false,
  }) : meters = piece.meters,
       start = piece.shape,
       end = piece.shape;

  /// The piece of the way where one turns into it: the first of its own, or of
  /// the lane that cuts the corner to it.
  int first;

  final String label;
  final bool named;

  /// Its name for the voice, null when that can't say it.
  final String? spoken;
  final RoadClass cls;

  /// It is a ferry.
  final bool boat;

  /// Which side of the other way on this one is, where the two part at so
  /// small an angle that both look like straight on.
  final Turn? side;

  /// It goes by the same name as the one before: a ramp that has split, or a
  /// street that turns a corner.
  bool same;
  double meters;
  final List<LatLng> start;
  List<LatLng> end;

  bool get ramp => !named && cls.isLink;

  /// Nothing to call it by: "the road" tells nobody anything.
  bool get nameless => !named && !boat && cls.description == 'road';
}

/// The steps of [way], which ends at [to]. [allows] is whether a street may
/// be taken in a direction by whoever is travelling: a way that is closed to
/// them is no fork.
List<RouteStep> stepsFor(
  RoutingGraph graph,
  List<WayPiece> way,
  LatLng to, {
  required bool Function(int edge, bool backwards) allows,
  bool lanes = false,
}) {
  final groups = <_Group>[];
  WayPiece? before;
  for (final (i, piece) in way.indexed) {
    final name = graph.nameOf(piece.edge), cls = graph.classOf(piece.edge);
    final boat = graph.isFerry(piece.edge), label = name ?? (boat ? 'ferry' : cls.description);
    final last = groups.lastOrNull, from = before;
    before = piece;
    final same = last != null && last.label == label && last.named == (name != null) && last.boat == boat;
    final ramp = name == null && cls.isLink;
    // Only ramps are asked about: a street that bends past a side street is
    // still that street, but at a split in a ramp one way is the wrong one.
    final side = from != null && ramp ? _sideOf(graph, from, piece, allows) : null;
    final stays = same && !boat && from != null && _turnsAtChoice(graph, from, piece, allows);
    if (same && !stays && !(ramp && side != null)) {
      last
        ..meters += piece.meters
        ..end = piece.shape;
    } else if (last != null &&
        !boat &&
        !last.boat &&
        name == null &&
        cls.description == 'road' &&
        _turnInto(last, piece) == Turn.straight) {
      // Straight on over a stretch without a name is nothing to do.
      last
        ..meters += piece.meters
        ..end = piece.shape;
    } else {
      groups.add(_Group(piece, i, label: label, named: name != null, spoken: graph.spokenNameOf(piece.edge), cls: cls, side: side, same: same, boat: boat));
    }
  }
  _foldSlipLanes(groups);
  if (groups.isEmpty) {
    return [RouteStep(instruction: 'Head straight to the destination', meters: 0, turn: Turn.arrive, at: to)];
  }
  final first = groups.first;
  final way0 = 'Head ${_compass(_bearing(first.start.first, first.start[1]))}';
  String start(_Naming name) => first.boat ? _boarding(name(first)) : '$way0${_to(' on ', first, name)}';
  return [
    RouteStep(
      instruction: start(_onTheSign),
      spoken: start(_aloud),
      meters: first.meters,
      turn: Turn.start,
      at: first.start.first,
    ),
    for (var i = 1; i < groups.length; i++)
      _step(
        groups,
        i,
        lanes
            ? (turn, splits) => _lanesFor(graph, way, groups[i - 1].first, groups[i].first, turn, splits, allows)
            : null,
      ),
    RouteStep(instruction: 'Arrive at your destination', meters: 0, turn: Turn.arrive, at: to),
  ];
}

/// The lane that cuts a corner at a junction is mapped as a ramp, but to a
/// driver it is just the turn from the one street into the other.
void _foldSlipLanes(List<_Group> groups) {
  for (var i = 1; i < groups.length; i++) {
    if (!groups[i].ramp || groups[i - 1].cls.isFast) continue;
    var end = i;
    var meters = 0.0;
    while (end < groups.length && groups[end].ramp) {
      meters += groups[end++].meters;
    }
    if (end == groups.length || groups[end].cls.isFast || meters > 100) {
      i = end; // A real ramp: on past it.
      continue;
    }
    final before = groups[i - 1]..meters += meters, after = groups[end]..first = groups[i].first;
    groups.removeRange(i, end);
    if (before.label != after.label || before.named != after.named) continue;
    final turn = _turn(_lastBearing(before.end), _bearing(after.start.first, after.start[1]));
    if (turn == Turn.straight || turn == Turn.slightLeft || turn == Turn.slightRight) {
      before
        ..meters += after.meters
        ..end = after.end;
      groups.removeAt(i--);
    } else {
      after.same = true;
    }
  }
}

RouteStep _step(List<_Group> groups, int i, List<LaneHint> Function(Turn turn, bool splits)? lanes) {
  final g = groups[i], previous = groups[i - 1];
  var turn = _turn(_lastBearing(previous.end), _bearing(g.start.first, g.start[1]));
  // How the boat lies at the landing is nothing to steer by.
  if (g.boat || previous.boat) {
    return RouteStep(
      instruction: g.boat ? _boarding(g.label) : 'Leave the ferry${_to(' onto ', g, _onTheSign)}',
      spoken: g.boat ? _boarding(_aloud(g)) : 'Leave the ferry${_to(' onto ', g, _aloud)}',
      meters: g.meters,
      turn: Turn.straight,
      at: g.start.first,
    );
  }
  final gentle = turn == Turn.straight || turn == Turn.slightLeft || turn == Turn.slightRight;
  if (gentle) turn = g.side ?? turn;

  String words(_Naming name) {
    if (g.ramp) {
    // Where the ramp leads is worth more than that it is one.
    final after = groups.skip(i + 1).where((next) => !next.ramp).firstOrNull;
    final leads = after != null && after.named ? _to(' to ', after, name) : '';
    return switch (g) {
      _ when g.same && gentle => '${turn == Turn.slightLeft ? 'Keep left' : 'Keep right'}$leads',
      _ when !gentle => '${_verb(turn)} onto the ramp$leads',
      _ when previous.cls.isFast => 'Take the exit$leads',
      _ => 'Take the ramp$leads',
    };
  }
  if (previous.ramp && g.cls.isFast && gentle) {
    return 'Merge onto ${g.named ? name(g) ?? 'the highway' : 'the highway'}';
  }
  if (g.same && g.named) {
    return '${_verb(turn)} to stay on ${name(g) ?? 'the same street'}';
  }
  return '${_verb(turn)}${_to(' onto ', g, name)}';
  }

  return RouteStep(
    instruction: words(_onTheSign),
    spoken: words(_aloud),
    meters: g.meters,
    turn: turn,
    at: g.start.first,
    lanes: lanes?.call(turn, gentle && g.side != null) ?? const [],
  );
}

/// The arrows count this far beyond where they are painted: over the near half
/// of a wide road, to where one turns into the far one.
const _lanesReach = 60.0;

/// The lanes to be in where the way goes into piece [at], coming from the turn
/// at piece [since].
List<LaneHint> _lanesFor(
  RoutingGraph graph,
  List<WayPiece> way,
  int since,
  int at,
  Turn turn,
  bool splits,
  bool Function(int edge, bool backwards) allows,
) {
  var past = 0.0;
  for (var i = at - 1; i >= since && past <= _lanesReach; i--) {
    final piece = way[i];
    if (graph.lanes[piece.edge * 2 + (piece.backwards ? 1 : 0)] case final lanes?) {
      return laneHints(lanes, turn, splits: splits);
    }
    past += piece.meters;
    // The arrows before a street that goes the same way are for that one.
    if (i > since && turn != Turn.straight && _turnsOffLike(graph, way[i - 1], piece, turn, allows)) break;
  }
  return const [];
}

/// Whether another street leaves between [from] and [to], on the side of [turn].
bool _turnsOffLike(
  RoutingGraph graph,
  WayPiece from,
  WayPiece to,
  Turn turn,
  bool Function(int edge, bool backwards) allows,
) {
  final vertex = _between(graph, from, to);
  if (vertex == null) return false;
  final right = turn == Turn.slightRight || turn == Turn.right || turn == Turn.sharpRight;
  final heading = _lastBearing(from.shape);
  for (var i = graph.adjacencyStart[vertex]; i < graph.adjacencyStart[vertex + 1]; i++) {
    final edge = graph.adjacency[i] >> 1, backwards = (graph.adjacency[i] & 1) == 1;
    if (edge == from.edge || edge == to.edge || !allows(edge, backwards)) continue;
    final shape = graph.shape(edge, backwards: backwards);
    final off = _delta(heading, _bearing(shape.first, _along(shape, meters: 15)));
    if (off.abs() > 15 && off.abs() < 165 && (off > 0) == right) return true;
  }
  return false;
}

/// "Take the Wolfe Island Ferry", "Take the ferry Kingston - Wolfe Island".
/// What to call a street that has a name, or null for not at all.
typedef _Naming = String? Function(_Group street);
String? _onTheSign(_Group street) => street.label;
String? _aloud(_Group street) => street.named ? street.spoken : street.label;

/// " onto Bank St", " onto the path", or nothing when there is no name for it.
String _to(String joiner, _Group g, _Naming name) => switch (name(g)) {
  null => '',
  _ when g.nameless => '',
  final called => '$joiner${g.named ? called : 'the $called'}',
};

String _boarding(String? boat) => switch (boat?.toLowerCase()) {
  null || 'ferry' => 'Take the ferry',
  final name when name.contains('ferry') =>
    'Take the ${boat!.replaceFirst(RegExp('^the ', caseSensitive: false), '')}',
  _ => 'Take the ferry $boat',
};

String _verb(Turn turn) => switch (turn) {
  Turn.straight => 'Continue',
  Turn.slightLeft => 'Bear left',
  Turn.left => 'Turn left',
  Turn.sharpLeft => 'Turn sharp left',
  Turn.slightRight => 'Bear right',
  Turn.right => 'Turn right',
  Turn.sharpRight => 'Turn sharp right',
  _ => 'Make a U-turn',
};

/// Whether [taken] leaves [from] to the left or the right of every other way
/// on; null when there is no other, or it is between them.
Turn? _sideOf(RoutingGraph graph, WayPiece from, WayPiece taken, bool Function(int edge, bool backwards) allows) {
  final vertex = _between(graph, from, taken);
  if (vertex == null) return null;
  final heading = _lastBearing(from.shape);
  double off(List<LatLng> shape) => _delta(heading, _bearing(shape.first, _along(shape)));
  final mine = off(taken.shape);
  var left = false, right = false;
  for (var i = graph.adjacencyStart[vertex]; i < graph.adjacencyStart[vertex + 1]; i++) {
    final edge = graph.adjacency[i] >> 1, backwards = (graph.adjacency[i] & 1) == 1;
    if (edge == from.edge || edge == taken.edge || !allows(edge, backwards)) continue;
    final other = off(graph.shape(edge, backwards: backwards));
    // A street across the end of a ramp is a turn, not a split.
    if (other.abs() > 60) continue;
    if (other < mine) {
      right = true;
    } else {
      left = true;
    }
  }
  if (left == right) return null;
  return right ? Turn.slightRight : Turn.slightLeft;
}

/// Whether going from [from] into [to] is a turn with somewhere else to go: a
/// road that only bends needs no telling.
///
/// Not between the short pieces of a roundabout, which would each be a turn.
bool _turnsAtChoice(RoutingGraph graph, WayPiece from, WayPiece to, bool Function(int edge, bool backwards) allows) {
  if (from.meters < 40 || to.meters < 40) return false;
  if (_delta(_lastBearing(from.shape), _bearing(to.shape.first, to.shape[1])).abs() < 45) return false;
  final vertex = _between(graph, from, to);
  if (vertex == null) return false;
  for (var i = graph.adjacencyStart[vertex]; i < graph.adjacencyStart[vertex + 1]; i++) {
    final edge = graph.adjacency[i] >> 1;
    if (edge != from.edge && edge != to.edge && allows(edge, (graph.adjacency[i] & 1) == 1)) return true;
  }
  return false;
}

/// The junction where [a] goes over into [b].
int? _between(RoutingGraph graph, WayPiece a, WayPiece b) {
  final ends = {graph.edgeFrom[a.edge], graph.edgeTo[a.edge]};
  for (final vertex in [graph.edgeFrom[b.edge], graph.edgeTo[b.edge]]) {
    if (!ends.contains(vertex)) continue;
    final at = b.shape.first;
    if ((graph.vertexLat[vertex] / 1e6 - at.latitude).abs() < 2e-6 &&
        (graph.vertexLon[vertex] / 1e6 - at.longitude).abs() < 2e-6) {
      return vertex;
    }
  }
  return null;
}

/// The point some way along [shape]: where two roads part, their first metres
/// say little about which goes left.
LatLng _along(List<LatLng> shape, {double meters = 40}) {
  const distance = Distance(roundResult: false);
  var left = meters;
  for (var i = 1; i < shape.length; i++) {
    final step = distance(shape[i - 1], shape[i]);
    if (step >= left && step > 0) {
      final t = left / step, a = shape[i - 1], b = shape[i];
      return LatLng(a.latitude + (b.latitude - a.latitude) * t, a.longitude + (b.longitude - a.longitude) * t);
    }
    left -= step;
  }
  return shape.last;
}

double _lastBearing(List<LatLng> shape) => _bearing(shape[shape.length - 2], shape.last);

Turn _turnInto(_Group from, WayPiece to) => _turn(_lastBearing(from.end), _bearing(to.shape.first, to.shape[1]));

/// From one bearing to another: -180 to 180, right is positive.
double _delta(double before, double after) => ((after - before + 540) % 360) - 180;

Turn _turn(double before, double after) {
  final delta = _delta(before, after), a = delta.abs();
  if (a < 20) return Turn.straight;
  if (a > 160) return Turn.uTurn;
  final right = delta > 0;
  if (a < 45) return right ? Turn.slightRight : Turn.slightLeft;
  if (a < 120) return right ? Turn.right : Turn.left;
  return right ? Turn.sharpRight : Turn.sharpLeft;
}

double _bearing(LatLng a, LatLng b) {
  final lat1 = a.latitude * math.pi / 180, lat2 = b.latitude * math.pi / 180;
  final dLon = (b.longitude - a.longitude) * math.pi / 180;
  final y = math.sin(dLon) * math.cos(lat2);
  final x = math.cos(lat1) * math.sin(lat2) - math.sin(lat1) * math.cos(lat2) * math.cos(dLon);
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}

String _compass(double bearing) => const [
  'north',
  'northeast',
  'east',
  'southeast',
  'south',
  'southwest',
  'west',
  'northwest',
][((bearing + 22.5) % 360 ~/ 45)];

/// Offline directions over a [RoutingGraph]: walk, bike, car and train.
///
/// Plain Dart, no Flutter: the same rules give the same route in a test, on
/// a phone and on a desktop.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:latlong2/latlong.dart';

import '../map/distance.dart';
import '../borders/borders.dart';
import 'lanes.dart';
import 'road_kinds.dart';
import 'road_signs.dart';
import '../voice/sayable.dart';
import 'routing_graph.dart';
import 'steps.dart';

enum TravelMode {
  walk('Walk'),
  bike('Bike'),
  car('Car'),

  /// Walk to a station, ride the rail network, walk from the station.
  train('Train');

  const TravelMode(this.label);
  final String label;
}

/// How a leg is travelled; a train route has walk and rail legs.
enum LegKind { walk, bike, car, rail }

/// An area the route must keep out of, e.g. a reported flood.
class Avoid {
  const Avoid(this.center, this.radiusMeters, {this.source, this.core = false});
  final LatLng center;
  final double radiusMeters;

  /// The thing itself (the fire, the flood) rather than ground its cloud may
  /// drift over: the last place to go through when nothing avoids it all.
  final bool core;

  /// What the area belongs to, when one hazard takes several: a cloud is
  /// avoided as a row of circles.
  final Object? source;
}

enum Turn { start, straight, slightLeft, left, sharpLeft, slightRight, right, sharpRight, uTurn, arrive }

class RouteStep {
  const RouteStep({
    required this.instruction,
    required this.meters,
    required this.turn,
    required this.at,
    this.lanes = const [],
    String? spoken,
  }) : spoken = spoken ?? instruction;
  final String instruction;

  /// The same for the voice, which can't say a name in another alphabet.
  final String spoken;
  final double meters;
  final Turn turn;

  /// Where the step begins, so the UI can show it on the map.
  final LatLng at;

  /// The lanes before it, where it matters which one you are in.
  final List<LaneHint> lanes;
}

class RouteLeg {
  const RouteLeg({
    required this.kind,
    required this.points,
    required this.meters,
    required this.duration,
    required this.steps,
    this.limits = const [],
    this.signs = const [],
    this.oneWays = const [],
    this.paces = const [],
    this.kinds = const {},
    this.boats = const [],
  });
  final LegKind kind;
  final List<LatLng> points;
  final double meters;
  final Duration duration;
  final List<RouteStep> steps;

  /// The posted limits of a drive, each from one of [points] on until the
  /// next; null where none is known.
  final List<(int, SpeedLimit?)> limits;

  /// The signs a drive comes to, each at one of [points].
  final List<(int, RoadSign)> signs;

  /// Whether a drive is on a one-way road, each from one of [points] on until
  /// the next. The halves of a divided road are two of those.
  final List<(int, bool)> oneWays;

  /// How long a metre takes, in seconds: each from the stretch that ends at
  /// one of [points] on, until the next. Empty where it is the same all the
  /// way.
  final List<(int, double)> paces;

  /// How many metres of it are on roads that people like to keep off.
  final Map<RoadKind, double> kinds;

  /// Where it goes by ferry, each from one of [points] to another.
  final List<(int, int)> boats;

  /// The same with other steps.
  RouteLeg withSteps(List<RouteStep> steps) => RouteLeg(
    kind: kind,
    points: points,
    meters: meters,
    duration: duration,
    steps: steps,
    limits: limits,
    signs: signs,
    oneWays: oneWays,
    paces: paces,
    kinds: kinds,
    boats: boats,
  );
}

/// A place a trip calls at on its way, after so many of its [legs].
class RouteStop {
  const RouteStop(this.label, this.legs);
  final String label;
  final int legs;
}

class RoutePlan {
  const RoutePlan({
    required this.mode,
    required this.legs,
    this.stops = const [],
    this.avoided = 0,
    this.throughHazard = false,
    this.through = const {},
    this.crossesBorder = false,
  });
  final TravelMode mode;
  final List<RouteLeg> legs;

  /// Where it calls before the end, in order (see trip_stops.dart).
  final List<RouteStop> stops;

  /// Where the stop [stop] is on the road.
  LatLng placeOf(RouteStop stop) => legs[stop.legs - 1].points.last;

  /// Hazards near the route that it was planned around.
  final int avoided;

  /// No route avoided every hazard, so this one passes through at least one.
  final bool throughHazard;

  /// What it passes through, by [Avoid.source]. An area with no source, such
  /// as poisoned ground, stands for itself.
  final Set<Object> through;

  /// It goes into another country, if only for a while.
  final bool crossesBorder;

  double get meters => legs.fold(0, (sum, leg) => sum + leg.meters);

  /// The whole way as one line.
  List<LatLng> get points => [for (final leg in legs) ...leg.points];
  Duration get duration => legs.fold(Duration.zero, (sum, leg) => sum + leg.duration);
  List<RouteStep> get steps => [for (final leg in legs) ...leg.steps];

  /// See [RouteLeg.kinds].
  Set<RoadKind> get kinds => {for (final leg in legs) ...leg.kinds.keys};
}

/// Why no route was found, in words for the user.
class NoRouteException implements Exception {
  const NoRouteException(this.message);
  final String message;
  @override
  String toString() => message;
}

class Router {
  Router(this.graph, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  /// Some turns are only forbidden at certain hours.
  final DateTime Function() _clock;

  final RoutingGraph graph;

  /// Rough average train speed between stations, including stops. With no
  /// network there are no live timetables, so train times are estimates.
  static const trainSpeedKmh = 60.0;

  /// Added to a train route for waiting on the platform.
  static const boardingWait = Duration(minutes: 8);

  /// Furthest a start or end point may be from the network.
  static const maxSnapMeters = 2000.0;

  /// A place further from the road than this isn't at the end of a driveway:
  /// a drive to it ends on the road, and says how far there is to go.
  static const setBackMeters = 150.0;

  // ---- Public API ----------------------------------------------------------

  /// Whether [point] is close enough to this map's paths to start a route
  /// from. False for a GPS position outside the downloaded region.
  bool covers(LatLng point) => _nearestSpot(point, _Profile.walk) != null;

  /// Plans a route. Tries to keep out of every [avoid] area; if that leaves
  /// no route at all, returns the one that spends least time in them,
  /// flagged [RoutePlan.throughHazard], because a warned route beats none.
  /// Someone already in the path of a cloud always gets this one, so it has
  /// to be the quickest way out of it, not the shortest way across.
  ///
  /// With [borders] it stays in the country both ends are in, even if the
  /// way through a cloud is then the only one left: a road somebody can't
  /// take is no way out. Only when no road at all stays on this side, or
  /// when [mayCross], does it go over, and [RoutePlan.crossesBorder] says so.
  ///
  /// With [heading], in degrees, it doesn't begin by turning round. It keeps
  /// off the kinds of road in [without] as long as there is another way.
  RoutePlan plan(
    LatLng from,
    LatLng to,
    TravelMode mode, {
    List<Avoid> avoid = const [],
    Borders? borders,
    bool mayCross = false,
    double? heading,
    Set<RoadKind> without = const {},
  }) {
    _heading = heading;
    _without = RoadKind.bitsOf(without);
    double unwanted(RoutePlan plan) => plan.legs
        .expand((leg) => leg.kinds.entries)
        .fold(0, (meters, kind) => meters + (without.contains(kind.key) ? kind.value : 0));
    try {
      final plan = _planWithin(from, to, mode, avoid, borders, mayCross);
      final left = unwanted(plan);
      if (left == 0) return plan;
      // An island has to be sailed to. Then a long way round to a slightly
      // shorter crossing helps nobody.
      final way = _lastWay;
      _without = 0;
      final quickest = _planWithin(from, to, mode, avoid, borders, mayCross);
      if (left > unwanted(quickest) * _worthwhile) return quickest;
      _lastWay = way;
      return plan;
    } finally {
      _heading = null;
      _without = 0;
    }
  }

  /// The [RoadKind]s to keep off in the plan being made.
  int _without = 0;

  /// How much further somebody would go to keep off such a road: an hour, for
  /// three minutes of it. Nearly any other way is better, and no way at all
  /// isn't. Out of danger they go by whatever leads there.
  static const _unwantedPrice = 20.0;

  /// Going out of the way has to save at least a quarter of such roads.
  static const _worthwhile = 0.75;
  double _kindPrice(int edge) =>
      _without == 0 || _lastResort || graph.kindsOf(edge) & _without == 0 ? 1 : _unwantedPrice;

  RoutePlan _planWithin(LatLng from, LatLng to, TravelMode mode, List<Avoid> avoid, Borders? borders, bool mayCross) {
    if (borders == null || borders.isEmpty) return _planAround(from, to, mode, avoid);
    if (!mayCross && !borders.between(from, to)) {
      _closed = _overBorder(borders);
      try {
        return _planAround(from, to, mode, avoid);
      } on NoRouteException {
        // Some towns are only reached through another country.
      } finally {
        _closed = null;
      }
    }
    final plan = _planAround(from, to, mode, avoid);
    return RoutePlan(
      mode: plan.mode,
      legs: plan.legs,
      avoided: plan.avoided,
      throughHazard: plan.throughHazard,
      through: plan.through,
      crossesBorder: plan.legs.any((leg) => borders.crossedBy(leg.points)),
    );
  }

  /// The best way to [to], and then up to [most] others that are worth
  /// showing beside it: mostly another road, and not much slower.
  ///
  /// Each is a search of its own, done when it is asked for, so the screen can
  /// go on in between. A road costs more with every way that has used it,
  /// which is what makes the next search look for another one. With [heading]
  /// they all set off that way: nobody driving wants to hear of a road behind.
  Iterable<RoutePlan> ways(
    LatLng from,
    LatLng to,
    TravelMode mode, {
    double? heading,
    List<Avoid> avoid = const [],
    Borders? borders,
    bool mayCross = false,
    Set<RoadKind> without = const {},
    int most = 2,
  }) sync* {
    final worn = Uint8List(graph.edgeCount), kept = <Set<int>>[];
    RoutePlan? best;
    // Two more tries than are wanted: the first road found beside another is
    // often the lane that runs along it.
    for (var tries = 0; tries < most + 3 && kept.length <= most; tries++) {
      final RoutePlan plan;
      final List<WayPiece> way;
      _worn = tries == 0 ? null : worn;
      try {
        plan = this.plan(from, to, mode, avoid: avoid, borders: borders, mayCross: mayCross, heading: heading, without: without);
        way = _lastWay;
      } on NoRouteException {
        return;
      } finally {
        _worn = null;
      }
      for (final piece in way) {
        if (worn[piece.edge] < _wornPrice.length - 1) worn[piece.edge]++;
      }
      final unwanted = plan.kinds.intersection(without);
      if (best == null || best.kinds.containsAll(unwanted) && _worthShowing(plan, way, best, kept)) {
        best ??= plan;
        kept.add({for (final piece in way) piece.edge});
        yield plan;
      }
    }
  }

  /// Whether somebody would thank you for [plan] beside the ways in [kept], of
  /// which [best] is the quickest.
  static bool _worthShowing(RoutePlan plan, List<WayPiece> way, RoutePlan best, List<Set<int>> kept) {
    if (!best.through.containsAll(plan.through) || plan.crossesBorder && !best.crossesBorder) return false;
    if (plan.duration > best.duration * 1.4 + const Duration(minutes: 1)) return false;
    if (plan.steps.any((step) => step.turn == Turn.uTurn)) return false;
    for (final other in kept) {
      // One long stretch on another road. A way that leaves the other for a
      // block here and there is the same way with more turns.
      var apart = 0.0, run = 0.0, longest = 0.0;
      for (final piece in way) {
        if (other.contains(piece.edge)) {
          run = 0;
        } else {
          apart += piece.meters;
          run += piece.meters;
          longest = math.max(longest, run);
        }
      }
      if (longest < math.max(400, plan.meters * 0.2) || longest < apart * 0.5) return false;
    }
    return true;
  }

  /// How often each road has been used by the ways found so far, while others
  /// are looked for, and what it costs then.
  Uint8List? _worn;
  static const _wornPrice = [1.0, 1.4, 1.8, 2.2];

  /// The roads of the last way that was found.
  List<WayPiece> _lastWay = const [];

  /// Where a trip that is under way is heading, while it is planned anew.
  double? _heading;

  /// Whether [piece] can be set off along without turning round first.
  bool _goesOn(WayPiece piece) {
    final heading = _heading;
    if (heading == null || piece.meters < 1) return true;
    final off = (const Distance().bearing(piece.shape[0], piece.shape[1]) - heading + 540) % 360 - 180;
    return off.abs() < 110;
  }

  /// How far it is on foot to [to] from each of [from], along the streets;
  /// null where that is over [within] metres or goes over one of [borders].
  ///
  /// One search outwards from [to], over the few streets that close by. A
  /// route from each would go through a whole city for every place that
  /// turns out to have no way there.
  List<double?> walksTo(LatLng to, List<LatLng> from, {required double within, Borders? borders}) {
    const profile = _Profile.walk;
    // Nobody takes a boat from the car park to the door.
    final closed = borders == null || borders.isEmpty ? null : _overBorder(borders);
    bool open(int edge) => (closed == null || closed[edge] == 0) && !graph.isFerry(edge);
    // Nearest first. The very nearest may be a path that leads nowhere,
    // inside a building say.
    List<_Spot> spotsBy(LatLng point) =>
        _spotsNear(point, profile, 250).where((spot) => open(spot.edge)).toList()
          ..sort((a, b) => a.off.compareTo(b.off));

    final starts = [for (final point in from) spotsBy(point)];
    final reached = <int>{};
    for (final end in spotsBy(to)) {
      if (reached.contains(graph.edgeFrom[end.edge])) continue;
      final meters = <int, double>{}, done = <int>{};
      final heap = _MinHeap();
      void offer(int vertex, double so) {
        if (so > within || so >= (meters[vertex] ?? double.infinity)) return;
        meters[vertex] = so;
        heap.push(so, vertex);
      }

      // Everybody on foot can go both ways, so from the door is to the door.
      for (final (vertex, piece, _) in _waysOff(end, profile)) {
        offer(vertex, end.off + piece.meters);
      }
      while (heap.isNotEmpty) {
        final v = heap.pop();
        if (!done.add(v)) continue;
        for (var i = graph.adjacencyStart[v]; i < graph.adjacencyStart[v + 1]; i++) {
          final edge = graph.adjacency[i] >> 1, backwards = (graph.adjacency[i] & 1) == 1;
          if (!profile.allows(graph, edge, backwards) || !open(edge)) continue;
          offer(backwards ? graph.edgeFrom[edge] : graph.edgeTo[edge], meters[v]! + graph.lengthMeters(edge));
        }
      }
      reached.addAll(done);

      double? walk(List<_Spot> spots) {
        for (final spot in spots) {
          var least = double.infinity;
          if (spot.edge == end.edge) {
            least = end.off + (spot.along - end.along).abs() * graph.lengthMeters(end.edge);
          }
          for (final (vertex, piece, _) in _waysOff(spot, profile)) {
            least = math.min(least, (meters[vertex] ?? double.infinity) + piece.meters);
          }
          if (least.isFinite) return least + spot.off <= within ? least + spot.off : null;
        }
        return null;
      }

      final walks = [for (final spots in starts) walk(spots)];
      if (walks.any((walk) => walk != null)) return walks;
    }
    return List.filled(from.length, null);
  }

  /// Roads nobody may use for the plan being made.
  Uint8List? _closed;
  (Borders, Uint8List)? _closedBy;

  /// The roads that go over one of [borders], worked out once for each.
  Uint8List _overBorder(Borders borders) {
    if (_closedBy case (final of, final roads) when identical(of, borders)) return roads;
    final roads = Uint8List(graph.edgeCount), box = borders.box;
    int micro(double degrees) => (degrees * 1e6).round();
    final south = micro(box.south), north = micro(box.north), west = micro(box.west), east = micro(box.east);
    // A road may bow over the line between its ends, by a kilometre at most.
    const spare = 15000;
    for (var e = 0; e < graph.edgeCount; e++) {
      final v = graph.edgeFrom[e];
      final reach = spare + graph.edgeLengthDm[e]; // A decimetre is about a millionth of a degree.
      if (graph.vertexLat[v] < south - reach || graph.vertexLat[v] > north + reach) continue;
      if (graph.vertexLon[v] < west - 3 * reach || graph.vertexLon[v] > east + 3 * reach) continue;
      if (borders.crossedBy(graph.shape(e))) roads[e] = 1;
    }
    _closedBy = (borders, roads);
    return roads;
  }

  RoutePlan _planAround(LatLng from, LatLng to, TravelMode mode, List<Avoid> given) {
    // The wildfire lists cover a continent and this graph a city, and each
    // area costs a pass over every road.
    final avoid = [
      for (final a in given)
        if (_byTheMap(a, _nearMeters)) a,
    ];
    // Streets bow out past their ends, hence the kilometre to spare.
    _areas = [
      for (final a in avoid)
        if (_byTheMap(a, 1000)) a,
    ];
    final blocked = _blockedFor(given);
    try {
      final legs = _plan(from, to, mode, blocked);
      return RoutePlan(mode: mode, legs: legs, avoided: _crossed(legs, avoid, within: _nearMeters).length);
    } on NoRouteException {
      if (avoid.isEmpty) rethrow;
      _lastResort = true;
      try {
        final legs = _plan(from, to, mode, blocked);
        final through = _crossed(legs, avoid);
        return RoutePlan(
          mode: mode,
          legs: legs,
          avoided: _crossed(legs, avoid, within: _nearMeters).difference(through).length,
          // Not when it only sets off from a road that has one further back.
          throughHazard: through.isNotEmpty,
          through: through,
        );
      } finally {
        _lastResort = false;
      }
    }
  }

  /// What the plan being made keeps out of.
  List<Avoid> _areas = const [];

  /// While set, avoided roads may be used, at a price.
  bool _lastResort = false;

  /// What a metre of avoided road costs then, against a clear one: a long
  /// way round is worth it, and a longer one still to miss the thing itself.
  static const _cloudCost = 10.0, _coreCost = 100.0;

  /// Values of [_blockedEdges].
  static const _inCloud = 1, _inCore = 2;

  /// How close a hazard has to be for a route to be said to keep clear of it.
  static const _nearMeters = 20000.0;

  /// What the route goes through, or comes [within] metres of.
  Set<Object> _crossed(List<RouteLeg> legs, List<Avoid> avoid, {double within = 0}) => {
    for (final a in avoid)
      if (legs.any((leg) => _comesWithin(leg.points, _Reach(a, within)))) a.source ?? a,
  };

  static bool _comesWithin(List<LatLng> line, _Reach reach) {
    for (var i = 0; i < line.length; i++) {
      final a = line[math.max(0, i - 1)], b = line[i];
      if (reach.touches(a.latitude * 1e6, a.longitude * 1e6, b.latitude * 1e6, b.longitude * 1e6)) return true;
    }
    return false;
  }

  /// The corners of the graph, in millionths of a degree.
  late final ({int south, int north, int west, int east}) _bounds = () {
    var south = 90000000, north = -90000000, west = 180000000, east = -180000000;
    for (var v = 0; v < graph.vertexLat.length; v++) {
      south = math.min(south, graph.vertexLat[v]);
      north = math.max(north, graph.vertexLat[v]);
      west = math.min(west, graph.vertexLon[v]);
      east = math.max(east, graph.vertexLon[v]);
    }
    return (south: south, north: north, west: west, east: east);
  }();

  /// Whether [area] comes within [spare] metres of the roads here.
  bool _byTheMap(Avoid area, double spare) {
    final dLat = (area.radiusMeters + spare) / 111000 * 1e6;
    final dLon = dLat / math.max(0.1, math.cos(area.center.latitude * math.pi / 180));
    final lat = area.center.latitude * 1e6, lon = area.center.longitude * 1e6;
    return lat + dLat >= _bounds.south &&
        lat - dLat <= _bounds.north &&
        lon + dLon >= _bounds.west &&
        lon - dLon <= _bounds.east;
  }

  List<RouteLeg> _plan(LatLng from, LatLng to, TravelMode mode, Uint8List? blocked) => switch (mode) {
        TravelMode.walk => [_leg(from, to, _Profile.walk, blocked)],
        TravelMode.bike => [_leg(from, to, _Profile.bike, blocked)],
        TravelMode.car => [_leg(from, to, _Profile.car, blocked)],
        TravelMode.train => _trainLegs(from, to, blocked),
      };

  // ---- Single-mode legs ----------------------------------------------------

  RouteLeg _leg(LatLng from, LatLng to, _Profile profile, Uint8List? blocked) {
    final start = _nearestSpot(from, profile), end = _nearestSpot(to, profile, stopping: true);
    if (start == null || end == null) {
      throw NoRouteException('No ${profile.noun} within ${maxSnapMeters ~/ 1000} km of the '
          '${start == null ? 'start' : 'destination'}.');
    }
    var way = _wayBetween(start, end, profile, blocked);
    if (way == null) {
      final ends = _connectedEnds(start, end, from, to, profile);
      if (ends != null) way = _wayBetween(ends.$1, ends.$2, profile, blocked);
      if (way == null && profile == _Profile.car && graph.turnNotes.isNotEmpty) {
        // The map can have a rule wrong. Better a way with a turn to think
        // twice about than none.
        way = _wayBetween(ends?.$1 ?? start, ends?.$2 ?? end, profile, blocked, anyTurn: true);
      }
    }
    if (way == null) {
      throw NoRouteException('No ${profile.noun} connects these two points in this map.');
    }
    _lastWay = way;
    return _toLeg(way, profile, from, to);
  }

  /// The quickest way from one spot to another: the rest of the street it
  /// starts on, whole streets, and the part of the last one up to the end.
  ///
  /// With [anyTurn] a car may take forbidden turns.
  List<WayPiece>? _wayBetween(_Spot start, _Spot end, _Profile profile, Uint8List? blocked, {bool anyTurn = false}) {
    double? price(WayPiece piece) => _priceOf(piece, profile, blocked);
    List<_End> priced(Iterable<(int, WayPiece, int)> ways) => [
      for (final (vertex, piece, half) in ways)
        if (price(piece) case final cost?) _End(vertex, piece, half, cost),
    ];
    final starts = priced(_waysOff(start, profile).where((way) => _goesOn(way.$2)));
    final ends = priced(_waysOnto(end, profile));
    // Further along the same street.
    WayPiece? direct;
    double? directCost;
    if (start.edge == end.edge) {
      final backwards = end.along < start.along;
      if (start.along == end.along) return const [];
      if (profile.allows(graph, start.edge, backwards)) {
        direct = _part(start, end);
        if (_goesOn(direct)) directCost = price(direct);
      }
    }
    final found = profile == _Profile.car
        ? _drive(starts, ends, end.at, blocked, anyTurn: anyTurn)
        : _astar(starts, ends, end.at, profile, blocked);
    if (directCost != null && directCost <= (found?.cost ?? double.infinity)) return [direct!];
    if (found == null) return null;
    return [
      found.from.piece,
      ..._whole(found.path),
      found.to.piece,
    ].where((piece) => piece.meters > 0).toList();
  }

  List<WayPiece> _whole(List<int> path) => [
    for (final half in path)
      WayPiece(
        half >> 1,
        graph.shape(half >> 1, backwards: (half & 1) == 1),
        graph.lengthMeters(half >> 1),
        backwards: (half & 1) == 1,
        sign: graph.signAtEnd(half >> 1, backwards: (half & 1) == 1),
      ),
  ];

  /// The ends of its street that can be gone to from [spot], the way, and the
  /// half-edge that is part of.
  Iterable<(int, WayPiece, int)> _waysOff(_Spot spot, _Profile profile) => [
    if (profile.allows(graph, spot.edge, false)) 
      (graph.edgeTo[spot.edge], _part(spot, _spotAtEnd(spot.edge)), spot.edge * 2),
    if (profile.allows(graph, spot.edge, true)) 
      (graph.edgeFrom[spot.edge], _part(spot, _spotAtStart(spot.edge)), spot.edge * 2 + 1),
  ];

  /// The same the other way: from where [spot] can be come to.
  Iterable<(int, WayPiece, int)> _waysOnto(_Spot spot, _Profile profile) => [
    if (profile.allows(graph, spot.edge, false)) 
      (graph.edgeFrom[spot.edge], _part(_spotAtStart(spot.edge), spot), spot.edge * 2),
    if (profile.allows(graph, spot.edge, true)) 
      (graph.edgeTo[spot.edge], _part(_spotAtEnd(spot.edge), spot), spot.edge * 2 + 1),
  ];

  _Spot _spotAtStart(int edge) => _Spot(edge, 0, 0, graph.vertex(graph.edgeFrom[edge]), 0);
  _Spot _spotAtEnd(int edge) => _Spot(
    edge,
    graph.shapeStart[edge + 1] - graph.shapeStart[edge],
    1,
    graph.vertex(graph.edgeTo[edge]),
    0,
  );

  /// The street between two spots on it, in the direction travelled.
  WayPiece _part(_Spot a, _Spot b) {
    final backwards = b.along < a.along;
    final (first, last) = backwards ? (b, a) : (a, b);
    final shape = graph.shape(first.edge);
    // Not the same point twice, where a spot is right on a bend: the
    // direction it sets off in is read from the first two.
    final points = [first.at];
    for (final p in shape.sublist(first.segment + 1, last.segment + 1)) {
      if (_metres(points.last, p) > 0.5 && _metres(p, last.at) > 0.5) points.add(p);
    }
    points.add(last.at);
    return WayPiece(
      first.edge,
      backwards ? points.reversed.toList() : points,
      // The share of the road's own length, which was measured in full.
      (last.along - first.along) * graph.lengthMeters(first.edge),
      backwards: backwards,
      // Only when it goes all the way to where the sign is.
      sign: b.along == (backwards ? 0 : 1) ? graph.signAtEnd(first.edge, backwards: backwards) : null,
    );
  }

  /// What going along [piece] costs in seconds, or null when it may not be
  /// used. Only the part that is travelled counts: a fire at the far end of
  /// a long road is no reason not to leave by the near one.
  double? _priceOf(WayPiece piece, _Profile profile, Uint8List? blocked) {
    if (piece.meters <= 0) return 0;
    if (_closed?[piece.edge] == 1 && (_closedBy?.$1.crossedBy(piece.shape) ?? true)) return null;
    var danger = 0;
    if (blocked != null && blocked[piece.edge] != 0) {
      for (final area in _areas) {
        if (_comesWithin(piece.shape, _Reach(area))) {
          danger = math.max(danger, area.core ? _inCore : _inCloud);
        }
      }
    }
    if (danger != 0 && !_lastResort) return null;
    return _dangerPrice(danger) * _kindPrice(piece.edge) * piece.meters / profile.speed(graph, piece.edge);
  }

  static double _dangerPrice(int danger) => switch (danger) {
    0 => 1,
    _inCore => _coreCost,
    _ => _cloudCost,
  };

  /// Where to join and leave the roads when the ones nearest to [from] and
  /// [to] have nothing to do with each other. The pin of an airport is among
  /// its runways, where the nearest road is a service road behind the fence;
  /// the way there is the nearest road that can be reached.
  ///
  /// Null when [start] and [end] are connected after all, and only a hazard
  /// or a border is in the way: stopping short of that would be no answer.
  /// Null as well when so much of the way would be off the road that there
  /// is nothing left to travel.
  (_Spot, _Spot)? _connectedEnds(_Spot start, _Spot end, LatLng from, LatLng to, _Profile profile) {
    final networks = _networksOf(profile);
    Set<int> networksOf(Iterable<(int, WayPiece, int)> ways) => {for (final (vertex, _, _) in ways) networks[vertex]};
    if (networksOf(_waysOff(start, profile)).intersection(networksOf(_waysOnto(end, profile))).isNotEmpty) return null;
    final closed = _closed;
    _closed = null;
    try {
      // One-way roads: apart, and still a way from the one to the other.
      if (_wayBetween(start, end, profile, null, anyTurn: true) != null) return null;
    } finally {
      _closed = closed;
    }
    Map<int, _Spot> nearest(LatLng point, {bool stopping = false}) {
      final best = <int, _Spot>{};
      for (final spot in _spotsNear(point, profile, maxSnapMeters, stopping: stopping)) {
        for (final network in networksOf(stopping ? _waysOnto(spot, profile) : _waysOff(spot, profile))) {
          if (spot.off < (best[network]?.off ?? maxSnapMeters)) best[network] = spot;
        }
      }
      return best;
    }

    final joins = nearest(from), leaves = nearest(to, stopping: true);
    var least = _metres(from, to);
    (_Spot, _Spot)? ends;
    for (final MapEntry(key: network, value: join) in joins.entries) {
      final leave = leaves[network];
      if (leave == null || join.off + leave.off >= least) continue;
      least = join.off + leave.off;
      ends = (join, leave);
    }
    return ends;
  }

  final Map<_Profile, Int32List> _connected = {};

  /// Labels each vertex with its network: a set of places from each of which
  /// every other can be reached, one-way streets included. This is Tarjan's
  /// algorithm, with a stack of its own because a province is far too deep
  /// for the call stack. Worked out once, the first time a route needs it.
  Int32List _networksOf(_Profile profile) => _connected.putIfAbsent(profile, () {
    final n = graph.vertexCount;
    final label = Int32List(n)..fillRange(0, n, -1);
    final found = Int32List(n), low = Int32List(n); // Found: 0 is not yet.
    final at = Int32List.fromList(Int32List.sublistView(graph.adjacencyStart, 0, n));
    final open = <int>[], trail = <int>[];
    var count = 0, networks = 0;
    for (var root = 0; root < n; root++) {
      if (found[root] != 0) continue;
      trail.add(root);
      open.add(root);
      found[root] = low[root] = ++count;
      while (trail.isNotEmpty) {
        final v = trail.last;
        if (at[v] < graph.adjacencyStart[v + 1]) {
          final half = graph.adjacency[at[v]++];
          final edge = half >> 1, backwards = (half & 1) == 1;
          if (!profile.allows(graph, edge, backwards)) continue;
          final w = backwards ? graph.edgeFrom[edge] : graph.edgeTo[edge];
          if (found[w] == 0) {
            trail.add(w);
            open.add(w);
            found[w] = low[w] = ++count;
          } else if (label[w] == -1) {
            low[v] = math.min(low[v], found[w]);
          }
          continue;
        }
        trail.removeLast();
        if (trail.isNotEmpty) low[trail.last] = math.min(low[trail.last], low[v]);
        if (low[v] != found[v]) continue;
        int w;
        do {
          w = open.removeLast();
          label[w] = networks;
        } while (w != v);
        networks++;
      }
    }
    return label;
  });

  /// Whether a trip can end on this road: not on a motorway or a ramp,
  /// however near it passes.
  bool _canStop(int edge, _Profile profile) =>
      profile != _Profile.car ||
      switch (graph.classOf(edge)) {
        RoadClass.motorway || RoadClass.motorwayLink || RoadClass.trunkLink => false,
        _ => true,
      };

  // ---- Train ---------------------------------------------------------------

  /// Walk → train → walk, with as many changes of line as it takes, each a
  /// short walk between stations. A change is needed when lines share no
  /// track; Ottawa's O-Train Lines 1 and 2, for one, only meet at Bayview by
  /// a walk between platforms, and a metro has little else.
  List<RouteLeg> _trainLegs(LatLng from, LatLng to, Uint8List? blocked) {
    final usable = _stationVertices();
    if (usable.isEmpty) throw const NoRouteException('This map has no train stations.');

    List<(Station, int)> nearest(LatLng point) {
      final sorted = [
        for (final s in usable)
          if (_metres(point, s.$1.position) case final m when m < 8000) (m, s),
      ]..sort((a, b) => a.$1.compareTo(b.$1));
      // Four entries, not three: a station served by two lines appears
      // once per line.
      return [for (final (_, s) in sorted.take(4)) s];
    }

    final origins = nearest(from), destinations = nearest(to);
    if (origins.isEmpty) throw const NoRouteException('No train station within 8 km of the start.');
    if (destinations.isEmpty) throw const NoRouteException('No train station within 8 km of the destination.');

    // Walking legs are the expensive searches (the whole street network),
    // so each is planned once and reused across station combinations.
    final walks = <(LatLng, LatLng), RouteLeg?>{};
    RouteLeg? walk(LatLng a, LatLng b) => walks.putIfAbsent((a, b), () {
          try {
            return _leg(a, b, _Profile.walk, blocked);
          } on NoRouteException {
            return null;
          }
        });

    final starts = [
      for (final s in origins)
        if (walk(from, s.$1.position) case final way?) (s, way.duration.inSeconds.toDouble()),
    ];
    final ends = [
      for (final s in destinations)
        if (walk(s.$1.position, to) case final way?) (s, way.duration.inSeconds.toDouble()),
    ];
    // A change is found by how far apart the stations are. When there turns
    // out to be no way between them, look again without it.
    final noWay = <(Station, Station)>{};
    while (true) {
      final rides = _rides(starts, ends, to, noWay);
      if (rides == null) {
        throw const NoRouteException('No rail line links stations near the start and the destination.');
      }
      final legs = <RouteLeg?>[walk(from, rides.first.board.position)];
      for (final (i, ride) in rides.indexed) {
        if (i > 0) {
          final off = rides[i - 1].alight, on = ride.board;
          final change = identical(off, on) ? _platformChange(off) : walk(off.position, on.position);
          if (change == null) noWay.add((off, on));
          legs.add(change);
        }
        legs.add(
          _toLeg(
            _whole(ride.path),
            _Profile.rail,
            ride.board.position,
            ride.alight.position,
            boardAt: ride.board,
            alightAt: ride.alight,
          ),
        );
      }
      legs.add(walk(rides.last.alight.position, to));
      if (!legs.contains(null)) return legs.cast<RouteLeg>();
    }
  }

  /// The quickest train rides from one of [starts] to one of [ends], given
  /// what the walk to or from each takes. Null when no line links them.
  ///
  /// Every rail junction counts twice: waiting there for a train, and there
  /// on one. Only somebody on a train can get off it.
  List<({Station board, Station alight, List<int> path})>? _rides(
    List<((Station, int), double)> starts,
    List<((Station, int), double)> ends,
    LatLng to,
    Set<(Station, Station)> noWay,
  ) {
    const speed = trainSpeedKmh / 3.6;
    final wait = boardingWait.inSeconds.toDouble();
    final cost = <int, double>{}, done = <int>{};
    // How each was reached: along a track, or by a change of trains.
    final via = <int, ({int before, int half, Station? off, Station? on})>{};
    final open = _MinHeap();
    // The last station is within 8 km of where they are going.
    double left(int v) => math.max(0, _metresV(v, to) - 8000) / speed;
    void offer(int state, double so, int before, {int half = -1, Station? off, Station? on}) {
      if (so >= (cost[state] ?? double.infinity)) return;
      cost[state] = so;
      via[state] = (before: before, half: half, off: off, on: on);
      open.push(so + left(state >> 1), state);
    }

    for (final ((station, v), walk) in starts) {
      offer(v * 2, walk + wait, -1, on: station);
    }
    final changes = _changes();
    int? last;
    Station? alight;
    var least = double.infinity;
    while (open.isNotEmpty && open.least < least) {
      final state = open.pop();
      if (!done.add(state)) continue;
      final v = state >> 1, so = cost[state]!;
      if (state.isOdd) {
        for (final ((station, at), walk) in ends) {
          if (at != v || so + walk >= least) continue;
          least = so + walk;
          last = state;
          alight = station;
        }
        for (final (:off, :on, :at, :seconds) in changes[v] ?? const <_Change>[]) {
          if (!noWay.contains((off, on))) offer(at * 2, so + seconds + wait, state, off: off, on: on);
        }
      }
      for (var i = graph.adjacencyStart[v]; i < graph.adjacencyStart[v + 1]; i++) {
        final half = graph.adjacency[i], edge = half >> 1;
        if (graph.edgeModes[edge] & ModeBits.rail == 0) continue;
        final next = half.isOdd ? graph.edgeFrom[edge] : graph.edgeTo[edge];
        offer(next * 2 + 1, so + graph.lengthMeters(edge) / speed, state, half: half);
      }
    }
    if (last == null) return null;

    final rides = <({Station board, Station alight, List<int> path})>[];
    var path = <int>[], state = last;
    while (state >= 0) {
      final (:before, :half, :off, :on) = via[state]!;
      if (half >= 0) {
        path.add(half);
      } else {
        rides.add((board: on!, alight: alight!, path: path.reversed.toList()));
        path = [];
        alight = off;
      }
      state = before;
    }
    return rides.reversed.toList();
  }

  Map<int, List<_Change>>? _changesAt;

  /// The changes of line there are, by the rail junction of the station to
  /// get off at: to any station on another network near enough to walk to.
  Map<int, List<_Change>> _changes() {
    final existing = _changesAt;
    if (existing != null) return existing;
    final network = _railNetworks(), usable = _stationVertices();
    final byCell = <int, List<(Station, int)>>{};
    for (final entry in usable) {
      final at = entry.$1.position;
      (byCell[_key(at.latitude, at.longitude)] ??= []).add(entry);
    }
    final result = <int, List<_Change>>{};
    for (final (off, v) in usable) {
      for (final cell in _cellsAround(off.position, maxTransferMeters)) {
        for (final (on, at) in byCell[cell] ?? const <(Station, int)>[]) {
          if (network[at] == network[v]) continue;
          final meters = _metres(off.position, on.position);
          if (meters > maxTransferMeters) continue;
          // Streets are never as straight as a bird flies.
          final seconds = identical(off, on) ? _platformChange(off).duration.inSeconds.toDouble() : meters * 1.3 / 1.35;
          (result[v] ??= []).add((off: off, on: on, at: at, seconds: seconds));
        }
      }
    }
    return _changesAt = result;
  }

  /// Furthest apart two stations can be and still count as a change of line.
  static const maxTransferMeters = 500.0;

  /// Changing lines inside one station (two lines, two platforms, no
  /// shared track): a short walk between platforms.
  RouteLeg _platformChange(Station station) => RouteLeg(
        kind: LegKind.walk,
        points: [station.position],
        meters: 0,
        duration: const Duration(minutes: 3),
        steps: [
          RouteStep(
            instruction: 'Change trains at ${station.name}',
            spoken: 'Change trains at ${sayable(station.name) ?? 'the next station'}',
            meters: 0,
            turn: Turn.straight,
            at: station.position,
          ),
        ],
      );

  List<(Station, int)>? _stations;

  /// Each station paired with its closest rail vertex on every rail network
  /// within 400 m: one entry for most stations, two for a station where two
  /// lines meet without sharing track.
  List<(Station, int)> _stationVertices() {
    final existing = _stations;
    if (existing != null) return existing;
    final network = _railNetworks();
    final result = <(Station, int)>[];
    for (final station in graph.stations) {
      final best = <int, (int, double)>{};
      for (final v in _verticesNear(station.position, _Profile.rail, 400)) {
        final m = _metresV(v, station.position);
        if (m > 400) continue;
        final current = best[network[v]];
        if (current == null || m < current.$2) best[network[v]] = (v, m);
      }
      for (final (v, _) in best.values) {
        result.add((station, v));
      }
    }
    return _stations = result;
  }

  Int32List? _networks;

  /// Labels each vertex with its connected rail network (-1 for none), so
  /// the planner knows when a trip needs a change of line.
  Int32List _railNetworks() {
    final existing = _networks;
    if (existing != null) return existing;
    final label = Int32List(graph.vertexCount)..fillRange(0, graph.vertexCount, -1);
    var next = 0;
    for (var e = 0; e < graph.edgeCount; e++) {
      if (graph.edgeModes[e] & ModeBits.rail == 0 || label[graph.edgeFrom[e]] != -1) continue;
      final stack = [graph.edgeFrom[e]];
      label[graph.edgeFrom[e]] = next;
      while (stack.isNotEmpty) {
        final v = stack.removeLast();
        for (var i = graph.adjacencyStart[v]; i < graph.adjacencyStart[v + 1]; i++) {
          final edge = graph.adjacency[i] >> 1;
          if (graph.edgeModes[edge] & ModeBits.rail == 0) continue;
          final w = (graph.adjacency[i] & 1) == 1 ? graph.edgeFrom[edge] : graph.edgeTo[edge];
          if (label[w] == -1) {
            label[w] = next;
            stack.add(w);
          }
        }
      }
      next++;
    }
    return _networks = label;
  }

  // ---- Search --------------------------------------------------------------

  /// A* with travel time in seconds as the cost and straight-line distance
  /// at the profile's top speed as the (admissible) heuristic.
  ///
  /// It may set out from any of [starts] and finish at any of [goals], each
  /// with what getting there from the start, or from there to [goalPoint],
  /// costs. Returns the path as half-edges (see [RoutingGraph.adjacency]).
  _Found? _astar(
    List<_End> starts,
    List<_End> goals,
    LatLng goalPoint,
    _Profile profile,
    Uint8List? blocked,
  ) {
    if (starts.isEmpty || goals.isEmpty) return null;
    final n = graph.vertexCount;
    final cost = Float64List(n)..fillRange(0, n, double.infinity);
    final via = Int32List(n)..fillRange(0, n, -1);
    final done = Uint8List(n);
    final estimate = _estimateTo(goalPoint, profile);

    final open = _MinHeap();
    for (final start in starts) {
      if (start.cost >= cost[start.vertex]) continue;
      cost[start.vertex] = start.cost;
      open.push(start.cost + estimate(start.vertex), start.vertex);
    }
    _End? goal;
    var least = double.infinity;
    // Until nothing left could still beat the way that was found.
    while (open.isNotEmpty && open.least < least) {
      final v = open.pop();
      if (done[v] == 1) continue;
      done[v] = 1;
      for (final end in goals) {
        if (end.vertex != v || cost[v] + end.cost >= least) continue;
        least = cost[v] + end.cost;
        goal = end;
      }
      for (var i = graph.adjacencyStart[v]; i < graph.adjacencyStart[v + 1]; i++) {
        final half = graph.adjacency[i];
        final edge = half >> 1;
        final backwards = (half & 1) == 1;
        if (!_open(edge, backwards, profile, blocked)) continue;
        final next = backwards ? graph.edgeFrom[edge] : graph.edgeTo[edge];
        final candidate = cost[v] + _secondsAlong(edge, profile, blocked);
        if (candidate < cost[next]) {
          cost[next] = candidate;
          via[next] = half;
          open.push(candidate + estimate(next), next);
        }
      }
    }
    if (goal == null) return null;

    final path = <int>[];
    var v = goal.vertex;
    while (via[v] != -1) {
      final half = via[v];
      path.add(half);
      v = (half & 1) == 1 ? graph.edgeTo[half >> 1] : graph.edgeFrom[half >> 1];
    }
    final from = starts.where((start) => start.vertex == v).reduce((a, b) => b.cost < a.cost ? b : a);
    return (path: path.reversed.toList(), from: from, to: goal, cost: least);
  }

  /// The least time it can take from a junction to [goal], in seconds.
  ///
  /// By water one can be faster than on foot, so the straight line isn't it
  /// where there are ferries. Then it is that, or the way to the nearest
  /// landing and from the nearest one to the goal, whichever is less.
  double Function(int vertex) _estimateTo(LatLng goal, _Profile profile) {
    double direct(int v) => _metresV(v, goal) / profile.topSpeed;
    if (profile != _Profile.walk && profile != _Profile.bike || graph.landings.isEmpty) return direct;
    final landings = [for (final (lat, lon) in graph.landings) LatLng(lat / 1e6, lon / 1e6)];
    final after = landings.map((l) => _metres(l, goal)).reduce(math.min) / profile.topSpeed;
    return (v) {
      final straight = direct(v);
      if (straight <= after) return straight;
      var least = double.infinity;
      for (final landing in landings) {
        least = math.min(least, _metresV(v, landing));
      }
      return math.min(straight, least / profile.topSpeed + after);
    };
  }

  /// Whether the search may go along [edge].
  bool _open(int edge, bool backwards, _Profile profile, Uint8List? blocked) =>
      profile.allows(graph, edge, backwards) &&
      _closed?[edge] != 1 &&
      (blocked == null || blocked[edge] == 0 || _lastResort);

  /// What going along all of [edge] costs.
  double _secondsAlong(int edge, _Profile profile, Uint8List? blocked) =>
      _dangerPrice(blocked == null ? 0 : blocked[edge]) *
      (_worn == null ? 1 : _wornPrice[_worn![edge]]) *
      _kindPrice(edge) *
      graph.lengthMeters(edge) /
      profile.speed(graph, edge);

  /// What turning round in the road costs, in seconds. Not what it takes: it
  /// is a poor thing to ask of a driver, and without a price it would be the
  /// way around every forbidden turn. A few minutes round the block are better,
  /// a quarter of an hour isn't.
  static const _turningRound = 300.0;

  /// [_astar] for cars, which may not go every way from a junction: that
  /// depends on the road they come by. So it goes from road to road instead of
  /// from junction to junction. Its states are those of [TurnRules].
  ///
  /// A junction is still only gone on from twice, unless a rule begins there.
  /// Whoever is there first gets everywhere sooner, except back along the road
  /// they came by, and whoever is second gets there.
  _Found? _drive(List<_End> starts, List<_End> goals, LatLng goalPoint, Uint8List? blocked, {bool anyTurn = false}) {
    if (starts.isEmpty || goals.isEmpty) return null;
    const profile = _Profile.car;
    final rules = graph.turns, departure = _clock();
    // Behind the states of the rules, one for each start that is right at a
    // junction, and so on no road yet.
    final count = rules.states + starts.length;
    final cost = Float64List(count)..fillRange(0, count, double.infinity);
    final before = Int32List(count)..fillRange(0, count, -1);
    final done = Uint8List(count), visits = Uint8List(graph.vertexCount);
    double estimate(int v) => _metresV(v, goalPoint) / profile.topSpeed;
    int streetOf(int state) => state < rules.states ? rules.streetOf(state) : -1;
    int endOf(int half) => half.isOdd ? graph.edgeFrom[half >> 1] : graph.edgeTo[half >> 1];

    final open = _MinHeap();
    final startOf = <int, _End>{};
    for (final (i, start) in starts.indexed) {
      final state = start.half < 0 ? rules.states + i : start.half;
      cost[state] = start.cost;
      startOf[state] = start;
      open.push(start.cost + estimate(start.vertex), state);
    }
    _End? goal;
    var last = -1, least = double.infinity;
    while (open.isNotEmpty && open.least < least) {
      final state = open.pop();
      if (done[state] == 1) continue;
      done[state] = 1;
      final street = streetOf(state), so = cost[state];
      final v = street < 0 ? startOf[state]!.vertex : endOf(street);
      final ruled = !anyTurn && street >= 0 && rules.matters(state);
      if (visits[v] >= 2) continue;
      if (!ruled) visits[v]++;

      // At the end of a road there is nothing to do but turn.
      var deadEnd = street >= 0;
      for (var i = graph.adjacencyStart[v]; deadEnd && i < graph.adjacencyStart[v + 1]; i++) {
        final half = graph.adjacency[i];
        if (half != street ^ 1 && _open(half >> 1, half.isOdd, profile, blocked)) deadEnd = false;
      }

      /// What going on from here onto [half] costs; null when it is forbidden.
      double? turnTo(int half) {
        if (street < 0 || half < 0) return 0;
        if (ruled && rules.forbids(state, half, () => departure.add(Duration(seconds: so.round())))) return null;
        return half == street ^ 1 && !deadEnd ? _turningRound : 0;
      }

      for (final end in goals) {
        if (end.vertex != v) continue;
        final turn = turnTo(end.half);
        if (turn == null || so + turn + end.cost >= least) continue;
        least = so + turn + end.cost;
        goal = end;
        last = state;
      }
      for (var i = graph.adjacencyStart[v]; i < graph.adjacencyStart[v + 1]; i++) {
        final half = graph.adjacency[i];
        if (!_open(half >> 1, half.isOdd, profile, blocked)) continue;
        final turn = turnTo(half);
        if (turn == null) continue;
        final next = ruled ? rules.after(state, half) : half;
        final candidate = so + turn + _secondsAlong(half >> 1, profile, blocked);
        if (candidate < cost[next]) {
          cost[next] = candidate;
          before[next] = state;
          open.push(candidate + estimate(endOf(half)), next);
        }
      }
    }
    if (goal == null) return null;

    final path = <int>[];
    while (before[last] != -1) {
      path.add(streetOf(last));
      last = before[last];
    }
    return (path: path.reversed.toList(), from: startOf[last]!, to: goal, cost: least);
  }

  // ---- Snapping ------------------------------------------------------------

  final Map<_Profile, Map<int, List<int>>> _grids = {};

  /// Grid cells of ~1 km holding the vertices a profile can use.
  static const _cell = 0.01;
  static int _key(double lat, double lon) => ((lat / _cell).floor() << 16) ^ ((lon / _cell).floor() & 0xffff);

  /// The nearest place to join the network, or with [stopping] to end a
  /// trip. Anywhere along a street will do: between two junctions in the
  /// country there can be kilometres.
  _Spot? _nearestSpot(LatLng point, _Profile profile, {bool stopping = false}) {
    // In town there is something close by, and no need to measure it all.
    for (final within in const [250.0, maxSnapMeters]) {
      _Spot? best;
      for (final spot in _spotsNear(point, profile, within, stopping: stopping)) {
        if (spot.off < (best?.off ?? within)) best = spot;
      }
      if (best != null) return best;
    }
    return null;
  }

  final Map<_Profile, Map<int, List<int>>> _streetGrids = {};

  /// The closest spot on each street within [within] metres of [point].
  Iterable<_Spot> _spotsNear(LatLng point, _Profile profile, double within, {bool stopping = false}) sync* {
    final grid = _streetGrids.putIfAbsent(profile, () => _streetGrid(profile));
    final seen = <int>{};
    for (final cell in _cellsAround(point, within)) {
      for (final edge in grid[cell] ?? const <int>[]) {
        if (!seen.add(edge) || (stopping && !_canStop(edge, profile))) continue;
        final spot = _closestOn(edge, point);
        if (spot.off <= within) yield spot;
      }
    }
  }

  /// Which streets pass through each cell.
  Map<int, List<int>> _streetGrid(_Profile profile) {
    final cells = <int, List<int>>{};
    for (var e = 0; e < graph.edgeCount; e++) {
      // Nobody boards a ferry in the middle of the water.
      if (graph.edgeModes[e] & profile.bit == 0 || graph.isFerry(e)) continue;
      void through(double lat, double lon) {
        final streets = cells.putIfAbsent(_key(lat, lon), () => []);
        if (streets.isEmpty || streets.last != e) streets.add(e);
      }

      var lat = graph.vertexLat[graph.edgeFrom[e]] / 1e6, lon = graph.vertexLon[graph.edgeFrom[e]] / 1e6;
      through(lat, lon);
      final first = graph.shapeStart[e], end = graph.shapeStart[e + 1];
      for (var i = first; i <= end; i++) {
        final toLat = (i < end ? graph.shapeLat[i] : graph.vertexLat[graph.edgeTo[e]]) / 1e6;
        final toLon = (i < end ? graph.shapeLon[i] : graph.vertexLon[graph.edgeTo[e]]) / 1e6;
        // A straight stretch can be longer than a cell is wide.
        final parts = (math.max((toLat - lat).abs(), (toLon - lon).abs()) / (_cell / 2)).ceil();
        for (var k = 1; k <= parts; k++) {
          through(lat + (toLat - lat) * k / parts, lon + (toLon - lon) * k / parts);
        }
        lat = toLat;
        lon = toLon;
      }
    }
    return cells;
  }

  /// The spot on [edge] closest to [point]. Flat geometry, which over the
  /// two kilometres that matter here is right to a centimetre.
  _Spot _closestOn(int edge, LatLng point) {
    final east = 111320 * math.cos(point.latitude * math.pi / 180);
    double x(int lon) => (lon / 1e6 - point.longitude) * east;
    double y(int lat) => (lat / 1e6 - point.latitude) * 111320;

    final from = graph.edgeFrom[edge], to = graph.edgeTo[edge];
    final first = graph.shapeStart[edge], end = graph.shapeStart[edge + 1];
    var ax = x(graph.vertexLon[from]), ay = y(graph.vertexLat[from]);
    var off = double.infinity, before = 0.0, length = 0.0, segment = 0, atX = ax, atY = ay;
    for (var i = first; i <= end; i++) {
      final bx = x(i < end ? graph.shapeLon[i] : graph.vertexLon[to]);
      final by = y(i < end ? graph.shapeLat[i] : graph.vertexLat[to]);
      final dx = bx - ax, dy = by - ay, square = dx * dx + dy * dy;
      final share = square == 0 ? 0.0 : (-(ax * dx + ay * dy) / square).clamp(0.0, 1.0);
      final px = ax + share * dx, py = ay + share * dy, away = math.sqrt(px * px + py * py);
      if (away < off) {
        off = away;
        before = length + share * math.sqrt(square);
        segment = i - first;
        (atX, atY) = (px, py);
      }
      length += math.sqrt(square);
      (ax, ay) = (bx, by);
    }
    final along = length == 0 ? 0.0 : before / length;
    // Exactly a junction, not a hair beside it.
    if (along <= 0) return _Spot(edge, 0, 0, graph.vertex(from), off);
    if (along >= 1) return _Spot(edge, end - first, 1, graph.vertex(to), off);
    return _Spot(edge, segment, along, LatLng(point.latitude + atY / 111320, point.longitude + atX / east), off);
  }

  /// The cells that hold everything within [within] metres of [point], and
  /// some more.
  static Iterable<int> _cellsAround(LatLng point, double within) sync* {
    final up = (within / 1000 / (_cell * 111)).ceil();
    final across = (within / 1000 / (_cell * 111 * math.max(0.1, math.cos(point.latitude * math.pi / 180)))).ceil();
    final baseLat = (point.latitude / _cell).floor(), baseLon = (point.longitude / _cell).floor();
    for (var dLat = -up; dLat <= up; dLat++) {
      for (var dLon = -across; dLon <= across; dLon++) {
        yield ((baseLat + dLat) << 16) ^ ((baseLon + dLon) & 0xffff);
      }
    }
  }

  /// Vertices the profile can use in the grid cells around [point]: a
  /// superset of those within [within] metres.
  Iterable<int> _verticesNear(LatLng point, _Profile profile, double within) sync* {
    final grid = _grids.putIfAbsent(profile, () {
      final cells = <int, List<int>>{};
      for (var e = 0; e < graph.edgeCount; e++) {
        if (graph.edgeModes[e] & profile.bit == 0) continue;
        for (final v in [graph.edgeFrom[e], graph.edgeTo[e]]) {
          cells.putIfAbsent(_key(graph.vertexLat[v] / 1e6, graph.vertexLon[v] / 1e6), () => []).add(v);
        }
      }
      return cells;
    });
    for (final cell in _cellsAround(point, within)) {
      yield* grid[cell] ?? const <int>[];
    }
  }

  // ---- Hazards -------------------------------------------------------------

  (List<Avoid>, Uint8List?)? _blockedBy;

  /// [_blockedEdges] for [_areas], those of [given] that are on this map. Kept
  /// for the next plan: a trip with stops, or one looked at beside others,
  /// goes round the same things every time.
  Uint8List? _blockedFor(List<Avoid> given) {
    if (_blockedBy case (final of, final blocked) when identical(of, given)) return blocked;
    final blocked = _blockedEdges(_areas);
    _blockedBy = (given, blocked);
    return blocked;
  }

  /// Marks every edge that comes into an avoid area, also where it only passes
  /// through: a tree lies half way down a straight street as often as at its
  /// corner.
  ///
  /// There can be hundreds of areas and half a million streets, and this is
  /// done while somebody drives. So the map is cut into squares, and a street
  /// is only held against the areas in its own.
  Uint8List? _blockedEdges(List<Avoid> avoid) {
    if (avoid.isEmpty) return null;
    const side = 64;
    final south = _bounds.south, west = _bounds.west;
    final perRow = (_bounds.north - south) / side + 1, perColumn = (_bounds.east - west) / side + 1;
    int row(num lat) => ((lat - south) / perRow).floor().clamp(0, side - 1);
    int column(num lon) => ((lon - west) / perColumn).floor().clamp(0, side - 1);
    final squares = List<List<_Reach>?>.filled(side * side, null);
    for (final area in avoid) {
      final reach = _Reach(area);
      for (var r = row(reach.south); r <= row(reach.north); r++) {
        for (var c = column(reach.west); c <= column(reach.east); c++) {
          (squares[r * side + c] ??= []).add(reach);
        }
      }
    }

    final blocked = Uint8List(graph.edgeCount);
    for (var e = 0; e < graph.edgeCount; e++) {
      final a = graph.edgeFrom[e], b = graph.edgeTo[e], first = graph.shapeStart[e], end = graph.shapeStart[e + 1];
      var low = math.min(graph.vertexLat[a], graph.vertexLat[b]), high = math.max(graph.vertexLat[a], graph.vertexLat[b]);
      var left = math.min(graph.vertexLon[a], graph.vertexLon[b]), right = math.max(graph.vertexLon[a], graph.vertexLon[b]);
      for (var i = first; i < end; i++) {
        low = math.min(low, graph.shapeLat[i]);
        high = math.max(high, graph.shapeLat[i]);
        left = math.min(left, graph.shapeLon[i]);
        right = math.max(right, graph.shapeLon[i]);
      }
      final lastRow = row(high), lastColumn = column(right);
      for (var r = row(low); r <= lastRow; r++) {
        for (var c = column(left); c <= lastColumn; c++) {
          for (final reach in squares[r * side + c] ?? const <_Reach>[]) {
            if (blocked[e] < reach.mark && _edgeComesInto(reach, a, b, first, end)) blocked[e] = reach.mark;
          }
        }
      }
    }
    return blocked;
  }

  bool _edgeComesInto(_Reach reach, int a, int b, int first, int end) {
    var lat = graph.vertexLat[a].toDouble(), lon = graph.vertexLon[a].toDouble();
    for (var i = first; i <= end; i++) {
      final nextLat = (i < end ? graph.shapeLat[i] : graph.vertexLat[b]).toDouble();
      final nextLon = (i < end ? graph.shapeLon[i] : graph.vertexLon[b]).toDouble();
      if (reach.touches(lat, lon, nextLat, nextLon)) return true;
      lat = nextLat;
      lon = nextLon;
    }
    return false;
  }

  // ---- Turning a path into a leg -------------------------------------------

  RouteLeg _toLeg(List<WayPiece> way, _Profile profile, LatLng from, LatLng to, {Station? boardAt, Station? alightAt}) {
    final points = <LatLng>[from];
    var meters = 0.0, seconds = 0.0;
    final boats = <(int, int)>[];
    final kinds = <RoadKind, double>{};
    final limits = <(int, SpeedLimit?)>[], signs = <(int, RoadSign)>[], oneWays = <(int, bool)>[];
    final toRoad = 1 / profile.snapSpeed, paces = [(1, toRoad)];
    void goAt(int point, double pace) {
      if (paces.last.$2 != pace) paces.add((point, pace));
    }

    for (final WayPiece(:edge, :shape, meters: length, :sign) in way) {
      if (profile == _Profile.car) {
        final limit = graph.limitOf(edge);
        if (limits.isEmpty || limits.last.$2 != limit) limits.add((points.length, limit));
        if (sign != null) signs.add((points.length + shape.length - 1, sign));
        final oneWay = graph.edgeFlags[edge] & EdgeFlags.carOneway != 0;
        if ((oneWays.lastOrNull?.$2 ?? false) != oneWay) oneWays.add((points.length, oneWay));
      }
      final bits = graph.kindsOf(edge);
      for (final kind in RoadKind.values) {
        // Only who drives pays the toll.
        if (bits & kind.bit == 0 || profile != _Profile.car && kind != RoadKind.ferry) continue;
        kinds[kind] = (kinds[kind] ?? 0) + length;
      }
      if (graph.isFerry(edge)) {
        final from = boats.lastOrNull?.$2 == points.length - 1 ? boats.removeLast().$1 : points.length;
        boats.add((from, points.length + shape.length - 1));
      }
      goAt(points.length + 1, 1 / profile.speed(graph, edge));
      points.addAll(shape);
      meters += length;
      seconds += length / profile.speed(graph, edge);
    }
    // A car stops where the road does. A line on from there, over a runway
    // or a lake, would be one to follow that nobody can.
    final short = profile == _Profile.car && way.isNotEmpty && _metres(points.last, to) > setBackMeters;
    final arrive = short ? points.last : to;
    if (!short) {
      goAt(points.length, toRoad);
      points.add(to);
    }

    // The walk from the exact start point to the network, and from the
    // network to the exact destination, at the profile's speed.
    final snap = way.isEmpty
        ? _metres(from, to)
        : _metres(from, points[1]) + (short ? 0 : _metres(points[points.length - 2], to));
    meters += snap;
    seconds += snap / profile.snapSpeed;

    final steps = boardAt != null
        ? [
            RouteStep(instruction: 'Board at ${boardAt.name}', spoken: 'Board at ${sayable(boardAt.name) ?? 'the station'}', meters: 0, turn: Turn.start, at: boardAt.position),
            RouteStep(
              instruction: 'Ride the train ${_distance(meters)} to ${alightAt!.name} '
                  '(estimated: no live timetables offline)',
              spoken: 'Ride the train ${_distance(meters)} to ${sayable(alightAt.name) ?? 'your station'}',
              meters: meters,
              turn: Turn.straight,
              at: boardAt.position,
            ),
            RouteStep(instruction: 'Get off at ${alightAt.name}', spoken: 'Get off at ${sayable(alightAt.name) ?? 'the station'}', meters: 0, turn: Turn.arrive, at: alightAt.position),
          ]
        : stepsFor(graph, way, arrive, allows: (edge, backwards) => profile.allows(graph, edge, backwards), lanes: profile == _Profile.car);

    var duration = Duration(seconds: seconds.round());
    if (boardAt != null) duration += boardingWait;
    return RouteLeg(
      kind: profile.kind,
      points: points,
      meters: meters,
      duration: duration,
      steps: steps,
      limits: limits,
      signs: signs,
      oneWays: oneWays,
      // A train's time is an estimate for the whole of its ride.
      paces: boardAt == null ? paces : const [],
      kinds: kinds,
      boats: boats,
    );
  }

  static String _distance(double meters) =>
      meters < 1000 ? '${(meters / 10).round() * 10} m' : '${(meters / 1000).toStringAsFixed(1)} km';

  double _metres(LatLng a, LatLng b) => distanceMeters(a.latitude, a.longitude, b.latitude, b.longitude);
  double _metresV(int v, LatLng p) =>
      distanceMeters(graph.vertexLat[v] / 1e6, graph.vertexLon[v] / 1e6, p.latitude, p.longitude);
}

/// A place along a street: [along] of the way from its one end to the other,
/// after the [segment]th point of its shape, and [off] metres from where it
/// was looked for.
class _Spot {
  const _Spot(this.edge, this.segment, this.along, this.at, this.off);
  final int edge, segment;
  final double along;
  final LatLng at;
  final double off;
}

/// Getting off at one station to go on from another, whose junction is [at].
typedef _Change = ({Station off, Station on, int at, double seconds});

/// Who may use an edge, in which direction, and how fast they go on it.
enum _Profile {
  walk(ModeBits.foot, LegKind.walk, 'walkable path'),
  bike(ModeBits.bike, LegKind.bike, 'bikeable road'),
  car(ModeBits.car, LegKind.car, 'drivable road'),
  rail(ModeBits.rail, LegKind.rail, 'rail line');

  const _Profile(this.bit, this.kind, this.noun);
  final int bit;
  final LegKind kind;
  final String noun;

  bool allows(RoutingGraph graph, int edge, bool backwards) {
    if (graph.edgeModes[edge] & bit == 0) return false;
    if (!backwards) return true;
    final flags = graph.edgeFlags[edge];
    return switch (this) {
      _Profile.car => flags & EdgeFlags.carOneway == 0,
      _Profile.bike => flags & EdgeFlags.bikeOneway == 0,
      _ => true, // pedestrians and trains aren't bound by one-way streets
    };
  }

  /// Metres per second on an edge.
  double speed(RoutingGraph graph, int edge) {
    if (graph.isFerry(edge)) return graph.ferrySpeed(edge) / 3.6;
    final cls = graph.classOf(edge);
    return switch (this) {
      _Profile.walk => cls == RoadClass.steps ? 0.8 : 1.35, // ~4.9 km/h
      _Profile.bike => switch (cls) {
          RoadClass.footway || RoadClass.pedestrian || RoadClass.steps => 2.8, // slow, shared space
          RoadClass.track || RoadClass.path => 3.6,
          _ => 4.6, // ~16.5 km/h
        },
      _Profile.car => _carSpeed(graph.edgeMaxSpeed[edge], cls),
      _Profile.rail => Router.trainSpeedKmh / 3.6,
    };
  }

  static double _carSpeed(int posted, RoadClass cls) {
    // Posted limits are a ceiling, not an average: take 90% of them.
    if (posted > 0) return posted * 0.9 / 3.6;
    final kmh = switch (cls) {
      RoadClass.motorway => 100,
      RoadClass.trunk => 80,
      RoadClass.primary => 60,
      RoadClass.secondary => 50,
      RoadClass.tertiary => 45,
      RoadClass.unclassified => 40,
      RoadClass.motorwayLink => 60,
      RoadClass.trunkLink || RoadClass.primaryLink => 45,
      RoadClass.secondaryLink || RoadClass.tertiaryLink => 35,
      RoadClass.livingStreet => 10,
      RoadClass.service => 15,
      _ => 30,
    };
    return kmh / 3.6;
  }

  /// Fastest possible speed, for the A* heuristic (must never overestimate
  /// progress, or the route stops being the fastest).
  double get topSpeed => switch (this) {
        _Profile.walk => 1.35,
        _Profile.bike => 4.6,
        _Profile.car => 140 / 3.6,
        _Profile.rail => Router.trainSpeedKmh / 3.6,
      };

  /// Speed off the network: the stretch from the exact start point to the
  /// nearest road is on foot, or at a crawl for vehicles.
  double get snapSpeed => this == _Profile.car ? 5 : 1.35;
}

/// Where a search begins or ends: at [vertex], after or before [piece], which
/// is part of the half-edge [half] and costs [cost].
class _End {
  _End(this.vertex, this.piece, int half, this.cost) : half = piece.meters < 1 ? -1 : half;
  final int vertex;
  final WayPiece piece;

  /// -1 when it is at the junction itself, on no road in particular.
  final int half;
  final double cost;
}

/// The way a search found: whole streets as half-edges, between two ends.
typedef _Found = ({List<int> path, _End from, _End to, double cost});

/// The ground within an area to avoid, and so many metres more, in the
/// millionths of a degree the graph is in. Every road is held against every
/// area, so what is far away has to be told quickly.
class _Reach {
  _Reach(Avoid area, [double within = 0])
    : _lat = area.center.latitude * 1e6,
      _lon = area.center.longitude * 1e6,
      _meters = area.radiusMeters + within,
      _dLat = (area.radiusMeters + within) / _perUnit,
      mark = area.core ? Router._inCore : Router._inCloud,
      _perLon = _perUnit * math.max(0.1, math.cos(area.center.latitude * math.pi / 180));

  /// Metres in a millionth of a degree of latitude.
  static const _perUnit = 0.111195;

  final double _lat, _lon, _meters, _dLat, _perLon;
  late final double _dLon = _meters / _perLon;

  /// What a road that comes in is marked with.
  final int mark;

  double get south => _lat - _dLat;
  double get north => _lat + _dLat;
  double get west => _lon - _dLon;
  double get east => _lon + _dLon;

  /// Whether the straight line from the first place to the second comes in.
  bool touches(double latA, double lonA, double latB, double lonB) {
    final south = latA - _lat, north = latB - _lat;
    if (south > _dLat && north > _dLat || south < -_dLat && north < -_dLat) return false;
    final west = lonA - _lon, east = lonB - _lon;
    if (west > _dLon && east > _dLon || west < -_dLon && east < -_dLon) return false;
    // In metres from the middle, which is near enough to flat this close by.
    final ax = west * _perLon, ay = south * _perUnit;
    final dx = east * _perLon - ax, dy = north * _perUnit - ay;
    final square = dx * dx + dy * dy;
    final t = square == 0 ? 0.0 : (-(ax * dx + ay * dy) / square).clamp(0.0, 1.0);
    final x = ax + t * dx, y = ay + t * dy;
    return x * x + y * y <= _meters * _meters;
  }
}

/// Binary min-heap of (priority, vertex) without per-entry objects.
class _MinHeap {
  final _priority = <double>[];
  final _value = <int>[];

  bool get isNotEmpty => _value.isNotEmpty;

  /// The priority of what [pop] returns next.
  double get least => _priority.first;

  void push(double priority, int value) {
    _priority.add(priority);
    _value.add(value);
    var i = _value.length - 1;
    while (i > 0) {
      final parent = (i - 1) >> 1;
      if (_priority[parent] <= _priority[i]) break;
      _swap(i, parent);
      i = parent;
    }
  }

  int pop() {
    final top = _value.first;
    final lastP = _priority.removeLast(), lastV = _value.removeLast();
    if (_value.isNotEmpty) {
      _priority[0] = lastP;
      _value[0] = lastV;
      var i = 0;
      while (true) {
        final l = 2 * i + 1, r = l + 1;
        var m = i;
        if (l < _value.length && _priority[l] < _priority[m]) m = l;
        if (r < _value.length && _priority[r] < _priority[m]) m = r;
        if (m == i) break;
        _swap(i, m);
        i = m;
      }
    }
    return top;
  }

  void _swap(int a, int b) {
    final p = _priority[a];
    _priority[a] = _priority[b];
    _priority[b] = p;
    final v = _value[a];
    _value[a] = _value[b];
    _value[b] = v;
  }
}

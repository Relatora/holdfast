/// Following a planned route as you travel it: where you are along it, the
/// next turn, the time left, whether you've left it, and the hazards near
/// the road ahead.
///
/// Plain Dart, no Flutter, so every rule is unit-tested. The drive view
/// (drive_view.dart) only draws what [NavTracker] works out.
library;

import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../hazards/hazard.dart';
import '../hazards/hazard_engine.dart' show onlyItsFeedDecides;
import '../hazards/same_event.dart' show isYourSide;
import '../routing/directions.dart' show avoidAreas;
import '../routing/lanes.dart';
import '../routing/road_signs.dart';
import '../routing/router.dart';
import '../signs/added_sign.dart';
import '../traffic/traffic_stretch.dart';

/// A step of the route with how far along the route it starts.
class TrackStep {
  const TrackStep(this.step, this.alongMeters, this.kind);
  final RouteStep step;
  final double alongMeters;
  final LegKind kind;
}

/// A stop on the way, with how far along the route it is.
class TrackStop {
  const TrackStop(this.label, this.alongMeters);
  final String label;
  final double alongMeters;
}

/// A stop sign or a traffic light, with how far along the route it is.
class TrackSign {
  const TrackSign(this.sign, this.alongMeters);
  final RoadSign sign;
  final double alongMeters;
}

/// The nearest point of a route to a position.
class Snap {
  const Snap({required this.point, required this.alongMeters, required this.offMeters});

  /// The point on the route.
  final LatLng point;

  /// How far along the route it is.
  final double alongMeters;

  /// How far the position is from the route.
  final double offMeters;
}

/// A route as one line, with the distance and the planned travel time at
/// every vertex, so any position maps to "this far along, this long left".
class RouteTrack {
  RouteTrack._(
    this.plan,
    this.points,
    this._along,
    this._planned,
    this.steps,
    this.stops,
    this._accesses,
    this._limits,
    this._oneWays,
    this._posted,
    this._boats,
  );

  factory RouteTrack(RoutePlan plan) {
    final points = <LatLng>[];
    final along = <double>[];
    final seconds = <double>[];
    final steps = <TrackStep>[];
    final stops = <TrackStop>[];
    final accesses = <int>{};
    final limits = <(double, SpeedLimit?)>[];
    final oneWays = <(double, bool)>[];
    final posted = <TrackSign>[], boats = <(double, double)>[];
    for (final (i, leg) in plan.legs.indexed) {
      final paceAt = _pacesOf(leg);
      final legStart = points.length;
      // Where each of the leg's points is along the route.
      final reached = <double>[];
      for (final (n, p) in leg.points.indexed) {
        if (points.isEmpty) {
          points.add(p);
          along.add(0);
          seconds.add(0);
          reached.add(0);
          continue;
        }
        final d = _meters(points.last, p);
        reached.add(along.last + d);
        // Legs meet at a shared point; don't add it twice.
        if (d < 0.01) continue;
        if (n == 1 && leg.kind != LegKind.rail && d < accessMeters) accesses.add(points.length - 1);
        points.add(p);
        along.add(along.last + d);
        seconds.add(seconds.last + d * paceAt(n));
      }
      // A step starts where the route passes closest to it, searching
      // forward from the previous step so a route that doubles back on
      // itself keeps its steps in order.
      var from = legStart == 0 ? 0 : legStart - 1;
      for (final step in leg.steps) {
        final best = _nearestFrom(points, along, step.at, from);
        steps.add(TrackStep(step, best.$2, leg.kind));
        from = best.$1;
      }
      // The way to the road, and a leg that isn't driven, have no limit.
      if (reached.isNotEmpty) limits.add((reached.first, null));
      for (final (point, limit) in leg.limits) {
        limits.add((reached[point], limit));
      }
      if (reached.isNotEmpty) oneWays.add((reached.first, false));
      for (final (point, oneWay) in leg.oneWays) {
        oneWays.add((reached[point], oneWay));
      }
      for (final (from, to) in leg.boats) {
        boats.add((reached[from], reached[to]));
      }
      for (final (point, sign) in leg.signs) {
        posted.add(TrackSign(sign, reached[point]));
      }
      for (final stop in plan.stops) {
        if (stop.legs == i + 1) stops.add(TrackStop(stop.label, along.last));
      }
    }
    return RouteTrack._(plan, points, along, seconds, steps, stops, accesses, limits, oneWays, posted, boats);
  }

  /// How many seconds a metre takes on the stretch of [leg] that ends at one of
  /// its points: a motorway is quicker than the streets on the way to it. All
  /// of them together come to the leg's own time.
  static double Function(int point) _pacesOf(RouteLeg leg) {
    final planned = leg.duration.inMilliseconds / 1000, paces = leg.paces;
    if (paces.isEmpty) {
      final same = leg.meters <= 0 ? 0.0 : planned / leg.meters;
      return (_) => same;
    }
    final each = List.filled(leg.points.length, 0.0);
    var total = 0.0, next = 0;
    for (var i = 1; i < each.length; i++) {
      while (next + 1 < paces.length && paces[next + 1].$1 <= i) {
        next++;
      }
      each[i] = paces[next].$2;
      total += each[i] * _meters(leg.points[i - 1], leg.points[i]);
    }
    final scale = total <= 0 ? 0.0 : planned / total;
    return (point) => each[point] * scale;
  }

  /// Two of the same sign closer than this, one after the other, are for one
  /// junction.
  static const sameSignMeters = 45.0;

  /// From the crossing before a wide junction to the one after it.
  static const wideJunctionMeters = 80.0;

  final RoutePlan plan;

  /// Where the road is slow now, in order (see lib/traffic). The times along
  /// it count with that, except the usual ones.
  List<TrafficStretch> traffic = const [];

  final List<LatLng> points;
  final List<double> _along;

  /// When each point is reached as planned, and at the [speeds] chosen.
  final List<double> _planned;
  late List<double> _seconds = _planned;
  final List<TrackStep> steps;

  /// The speeds somebody has chosen for a preview, in metres a second, by the
  /// number of the step. All other steps go as planned, and every time along
  /// the route follows from both.
  Map<int, double> get speeds => _speeds;
  Map<int, double> _speeds = const {};

  set speeds(Map<int, double> chosen) {
    _speeds = Map.unmodifiable(chosen);
    if (chosen.isEmpty) {
      _seconds = _planned;
      return;
    }
    final seconds = <double>[if (points.isNotEmpty) 0];
    for (var i = 0; i + 1 < points.length; i++) {
      final middle = (_along[i] + _along[i + 1]) / 2;
      final speed = isBoatAt(middle) ? null : chosen[stepAt(middle)];
      seconds.add(seconds.last + (speed == null ? _planned[i + 1] - _planned[i] : (_along[i + 1] - _along[i]) / speed));
    }
    _seconds = seconds;
  }

  /// The number of the step that is under way [along] metres down the route.
  int stepAt(double along) => math.max(0, steps.lastIndexWhere((s) => s.alongMeters <= along + 0.5));

  /// How far it is from the start of step [index] to the next one.
  (double from, double to) spanOf(int index) =>
      (steps[index].alongMeters, index + 1 < steps.length ? steps[index + 1].alongMeters : length);

  /// Whether the speed on step [index] is for whoever travels to choose: not
  /// on a train or a ferry, nor where the step has no length.
  bool canChooseSpeed(int index) {
    if (index >= steps.length) return false;
    final (from, to) = spanOf(index);
    return to - from >= 1 && steps[index].kind != LegKind.rail && !isBoatAt((from + to) / 2);
  }

  /// The speed on step [index] in metres a second: the one chosen, or what
  /// the plan makes of it on average.
  double speedOf(int index) {
    if (_speeds[index] case final chosen?) return chosen;
    final (from, to) = spanOf(index);
    final seconds = _secondsIn(_planned, to) - _secondsIn(_planned, from);
    return seconds <= 0 ? 0 : (to - from) / seconds;
  }

  /// The segments from where you stand to the road, by their first point.
  final Set<int> _accesses;

  /// Longer than this, the way to the road is a way of its own.
  static const accessMeters = 40.0;

  /// The places it calls at before the end.
  final List<TrackStop> stops;

  final List<(double, SpeedLimit?)> _limits;
  final List<(double, bool)> _oneWays;

  /// Where it goes by ferry.
  final List<(double, double)> _boats;

  /// Whether that is by ferry, [along] metres down the route.
  bool isBoatAt(double along) => _boats.any((b) => along >= b.$1 && along < b.$2);

  /// Every sign that the map has on the way, in order.
  final List<TrackSign> _posted;

  /// The stop signs and traffic lights a drive comes to, in order: those of
  /// the map, and those that people have added to it (see [addSigns]). Another
  /// list when there are others.
  List<TrackSign> get signs => _signs ??= _inSets(_posted);
  List<TrackSign>? _signs;

  /// The added signs that [signs] was made with.
  List<SignSpot> _added = const [];

  /// Puts what people have [added] among the map's own signs, in place of what
  /// was there of theirs.
  void addSigns(List<SignSpot> added) {
    // Of the map's own signs only drivers are told.
    if (identical(added, _added) || plan.mode != TravelMode.car) return;
    _added = added;
    // Most are in other towns: a look at the whole way before one at each point.
    var south = 90.0, north = -90.0, west = 180.0, east = -180.0;
    for (final p in points) {
      south = math.min(south, p.latitude);
      north = math.max(north, p.latitude);
      west = math.min(west, p.longitude);
      east = math.max(east, p.longitude);
    }
    bool nearby(LatLng at) =>
        at.latitude > south - 0.0001 &&
        at.latitude < north + 0.0001 &&
        at.longitude > west - 0.001 &&
        at.longitude < east + 0.001;
    final on = [
      for (final spot in added)
        if (spot.corners.any(nearby))
          for (final at in _comesTo(spot)) TrackSign(spot.sign, at),
    ];
    final all = on.isEmpty ? _posted : [..._posted, ...on];
    if (on.isNotEmpty) all.sort((a, b) => a.alongMeters.compareTo(b.alongMeters));
    final signs = _inSets(all);
    // The same signs stay the same list, which is how others see a change.
    final same =
        signs.length == this.signs.length &&
        signs.indexed.every((s) => s.$2.sign == this.signs[s.$1].sign && s.$2.alongMeters == this.signs[s.$1].alongMeters);
    if (!same) _signs = signs;
  }

  /// Where the way comes to [spot]: at one of its corners, and not on a bridge
  /// over it. A route turns nowhere else, so it has a point just there.
  Iterable<double> _comesTo(SignSpot spot) sync* {
    for (final (i, point) in points.indexed) {
      final near = spot.corners.any(
        (corner) => (corner.latitude - point.latitude).abs() < 0.0001 && _meters(corner, point) <= 5,
      );
      if (near && (spot.way == null || i > 0 && spot.first.isFor(bearingAt(math.max(0, _along[i] - 8))))) {
        yield _along[i];
      }
    }
  }

  /// Where each half of a wide road has its own lights, or the crossing before
  /// a junction and the one after it, you still meet them as one set, at the
  /// first. But not on and on: where the blocks are short, the last crossing
  /// of one junction is near the first of the next.
  static List<TrackSign> _inSets(List<TrackSign> posted) {
    final signs = <TrackSign>[], sets = <RoadSign, ({double first, double last})>{};
    for (final each in posted) {
      final TrackSign(:sign, alongMeters: at) = each;
      final set = sets[sign];
      if (set != null && at - set.last < sameSignMeters && at - set.first < wideJunctionMeters) {
        sets[sign] = (first: set.first, last: at);
        continue;
      }
      sets[sign] = (first: at, last: at);
      signs.add(each);
    }
    return signs;
  }

  /// Those from [along] on, the nearest first. All of them: how far the map
  /// can see is for whoever draws it to say.
  Iterable<TrackSign> signsAhead(double along) => signs.skipWhile((s) => s.alongMeters < along - 5);

  /// The limit posted for the road [along] metres down the route; null when
  /// it isn't known. Never a guess from the kind of road.
  SpeedLimit? limitAt(double along) {
    SpeedLimit? limit;
    for (final (from, next) in _limits) {
      if (from > along) break;
      limit = next;
    }
    return limit;
  }

  /// Which way the road leads [along] metres down the route, in degrees, if
  /// it is a one-way road; null on any other.
  double? oneWayAt(double along) {
    final oneWay = _oneWays.where((w) => w.$1 <= along).lastOrNull?.$2 ?? false;
    return oneWay ? bearingAt(along) : null;
  }

  /// Whether people drive by miles an hour [along] metres down the route:
  /// what the last sign was in, or else the next one.
  bool milesAt(double along) {
    SpeedLimit? last;
    for (final (from, limit) in _limits) {
      if (from > along && last != null) break;
      last = limit ?? last;
    }
    return last?.miles ?? false;
  }

  /// How you travel at [along] metres: a trip by train starts on foot.
  LegKind kindAt(double along) {
    var kind = plan.legs.first.kind;
    for (final s in steps) {
      if (s.alongMeters > along + 1) break;
      kind = s.kind;
    }
    return kind;
  }

  double get length => _along.isEmpty ? 0 : _along.last;

  /// How far along the route its [point]th point is.
  double alongOf(int point) => _along[point];

  /// The route's points from [along] on, each with how far along it is; where
  /// it comes by twice, the first time.
  Map<LatLng, double> pointsFrom(double along) {
    final found = <LatLng, double>{};
    for (final (i, point) in points.indexed) {
      if (_along[i] >= along) found.putIfAbsent(point, () => _along[i]);
    }
    return found;
  }

  /// Where the stretch between [from] and [to] metres first comes within
  /// [radius] metres of [center], or null when it never does.
  double? entersAt(LatLng center, double radius, {required double from, required double to}) {
    if (points.length < 2) return null;
    for (var i = _segmentAt(from); i < points.length - 1 && _along[i] <= to; i++) {
      if (_crossing(center, points[i], points[i + 1], radius) case (final tIn, final tOut)) {
        final span = _along[i + 1] - _along[i], enters = _along[i] + span * tIn;
        if (_along[i] + span * tOut < from || enters > to) continue;
        return math.max(enters, from);
      }
    }
    return null;
  }

  /// How far along the route it comes past [at], within [radius] metres of it:
  /// once for each time that it does, where it is closest.
  List<double> passes(LatLng at, double radius) {
    final found = <double>[];
    var closest = double.infinity, best = 0.0;
    for (var i = 0; i + 1 < points.length; i++) {
      final (t, off) = _project(at, points[i], points[i + 1]);
      if (off <= radius) {
        if (off < closest) {
          closest = off;
          best = _along[i] + (_along[i + 1] - _along[i]) * t;
        }
      } else if (closest <= radius) {
        found.add(best);
        closest = double.infinity;
      }
    }
    if (closest <= radius) found.add(best);
    return found;
  }

  /// The road that [along] is on: from the turn onto it to the turn off it.
  (double from, double to) roadAround(double along) {
    var from = 0.0, to = length;
    for (final s in steps) {
      // To go straight on is to stay on it, whatever it is called from there.
      if (s.step.turn == Turn.straight || s.step.turn == Turn.start) continue;
      if (s.alongMeters <= along) {
        from = s.alongMeters;
      } else {
        to = s.alongMeters;
        break;
      }
    }
    return (from, to);
  }

  /// The planned time from the start to [meters] along the route.
  Duration timeAt(double meters) => Duration(seconds: secondsAt(meters).round());

  /// The index of the segment containing [meters] along the route.
  int _segmentAt(double meters) {
    if (points.length < 2) return 0;
    var lo = 0, hi = points.length - 2;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_along[mid] <= meters) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  /// The point [meters] along the route (clamped to its ends).
  LatLng pointAt(double meters) {
    if (points.length < 2) return points.isEmpty ? const LatLng(0, 0) : points.first;
    final m = meters.clamp(0.0, length);
    final i = _segmentAt(m);
    final span = _along[i + 1] - _along[i];
    final t = span <= 0 ? 0.0 : (m - _along[i]) / span;
    final a = points[i], b = points[i + 1];
    // The short way round, where the road crosses the date line.
    var east = b.longitude - a.longitude;
    if (east.abs() > 180) east -= 360 * east.sign;
    final longitude = a.longitude + east * t;
    return LatLng(
      a.latitude + (b.latitude - a.latitude) * t,
      longitude > 180 ? longitude - 360 : longitude < -180 ? longitude + 360 : longitude,
    );
  }

  /// The direction of travel [meters] along the route, in degrees from north.
  ///
  /// On the few metres to the road it is already the road's: a car stands
  /// along the street, not across it, whatever side of the line GPS puts it.
  double bearingAt(double meters) {
    if (points.length < 2) return 0;
    var i = _segmentAt(meters.clamp(0.0, length));
    if (_accesses.contains(i) && i + 2 < points.length) i++;
    return bearingDegrees(points[i], points[i + 1]);
  }

  /// Seconds from the start to [meters] along the route, in the traffic there
  /// is.
  double secondsAt(double meters) => usualSecondsAt(meters) + extraUntil(traffic, meters);

  /// The same on a road without traffic.
  double usualSecondsAt(double meters) => _secondsIn(_seconds, meters);

  double _secondsIn(List<double> reached, double meters) {
    if (points.length < 2) return 0;
    final m = meters.clamp(0.0, length);
    final i = _segmentAt(m);
    final span = _along[i + 1] - _along[i];
    final t = span <= 0 ? 0.0 : (m - _along[i]) / span;
    return reached[i] + (reached[i + 1] - reached[i]) * t;
  }

  double get totalSeconds => secondsAt(length);

  /// The same at the speeds of the plan, whatever was chosen since.
  double get plannedSeconds => _secondsIn(_planned, length);

  /// How far along the route the planned clock reads [seconds] (the
  /// inverse of [usualSecondsAt]), for playing the route back.
  double alongAtSeconds(double seconds) {
    if (points.length < 2) return 0;
    if (seconds <= 0) return 0;
    if (seconds >= _seconds.last) return length;
    var lo = 0, hi = points.length - 2;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_seconds[mid] <= seconds) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    final span = _seconds[lo + 1] - _seconds[lo];
    final t = span <= 0 ? 0.0 : (seconds - _seconds[lo]) / span;
    return _along[lo] + (_along[lo + 1] - _along[lo]) * t;
  }

  /// The route's points between [from] and [to] metres along, with the
  /// exact end points, for drawing the part already travelled and the part
  /// still ahead.
  List<LatLng> slice(double from, double to) {
    if (points.length < 2 || to <= from) return const [];
    final a = _segmentAt(from), b = _segmentAt(to);
    return [pointAt(from), for (var i = a + 1; i <= b; i++) points[i], pointAt(to)];
  }

  /// The nearest point of the route to [p]. With [near], only the stretch
  /// from [behind] metres before it to [ahead] metres after is searched:
  /// on a route that passes the same corner twice, the one you're at is
  /// the one near where you were.
  ///
  /// Only the stretch between [from] and [to] counts. A trip often leaves a
  /// stop by the road it came on, and there is no telling which way you are
  /// going from where you are.
  Snap snap(LatLng p, {double? near, double behind = 150, double ahead = 800, double from = 0, double? to}) {
    if (points.length < 2) {
      return Snap(
        point: points.isEmpty ? p : points.first,
        alongMeters: 0,
        offMeters: points.isEmpty ? 0 : _meters(p, points.first),
      );
    }
    final end = to ?? length;
    final first = _segmentAt(near == null ? from : math.max(from, near - behind));
    // A stop is where one piece of road ends and the next begins: not that one.
    final last = math.max(first, _segmentAt((near == null ? end : math.min(end, near + ahead)) - 0.01));
    Snap? best;
    for (var i = first; i <= last; i++) {
      final (t, d) = _project(p, points[i], points[i + 1]);
      if (best == null || d < best.offMeters) {
        final a = points[i], b = points[i + 1];
        best = Snap(
          point: LatLng(a.latitude + (b.latitude - a.latitude) * t, a.longitude + (b.longitude - a.longitude) * t),
          alongMeters: _along[i] + (_along[i + 1] - _along[i]) * t,
          offMeters: d,
        );
      }
    }
    return best!;
  }

  static (int, double) _nearestFrom(List<LatLng> points, List<double> along, LatLng p, int from) {
    if (points.length < 2) return (0, 0);
    var bestIndex = from, bestAlong = along[math.min(from, along.length - 1)];
    var bestD = double.infinity;
    for (var i = math.min(from, points.length - 2); i < points.length - 1; i++) {
      final (t, d) = _project(p, points[i], points[i + 1]);
      // Strictly closer, so a step at a shared point stays on the earlier
      // segment rather than jumping to a later pass.
      if (d < bestD - 0.5) {
        bestD = d;
        bestIndex = i;
        bestAlong = along[i] + (along[i + 1] - along[i]) * t;
      }
    }
    return (bestIndex, bestAlong);
  }
}

/// Where [p] falls on the segment [a]-[b] (0 to 1) and its distance from
/// it in metres, on a local flat projection: exact enough over the length
/// of one street segment.
(double, double) _project(LatLng p, LatLng a, LatLng b) {
  final k = math.cos(a.latitude * math.pi / 180);
  const m = 111320.0; // metres per degree of latitude
  final bx = (b.longitude - a.longitude) * k * m, by = (b.latitude - a.latitude) * m;
  final px = (p.longitude - a.longitude) * k * m, py = (p.latitude - a.latitude) * m;
  final len2 = bx * bx + by * by;
  final t = len2 <= 0 ? 0.0 : ((px * bx + py * by) / len2).clamp(0.0, 1.0);
  final dx = px - bx * t, dy = py - by * t;
  return (t, math.sqrt(dx * dx + dy * dy));
}

/// How far [p] is from the nearest part of [line].
double metersFromLine(List<LatLng> line, LatLng p) {
  var least = double.infinity;
  for (var i = 0; i + 1 < line.length; i++) {
    least = math.min(least, _project(p, line[i], line[i + 1]).$2);
  }
  return least;
}

double _meters(LatLng a, LatLng b) => const Distance().as(LengthUnit.Meter, a, b);

/// The compass bearing from [a] to [b], 0 to 360.
double bearingDegrees(LatLng a, LatLng b) {
  final lat1 = a.latitudeInRad, lat2 = b.latitudeInRad;
  final dLon = b.longitudeInRad - a.longitudeInRad;
  final y = math.sin(dLon) * math.cos(lat2);
  final x = math.cos(lat1) * math.sin(lat2) - math.sin(lat1) * math.cos(lat2) * math.cos(dLon);
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}

/// Where guidance stands.
enum NavState {
  /// On the route, next turn ahead.
  guiding,

  /// Away from the route for long enough to plan again.
  offRoute,

  /// At the destination.
  arrived,
}

/// A reported hazard near the road ahead.
class HazardAhead {
  const HazardAhead({required this.hazard, required this.aheadMeters, required this.clearanceMeters});
  final Hazard hazard;

  /// How far along the route until the closest approach.
  final double aheadMeters;

  /// Whether you are in it now, rather than coming up to it or passing it.
  bool get inside => aheadMeters < 15 && clearanceMeters <= 0;

  /// "Flood ahead", or "Flood here" once you are in it or beside it.
  String get title => '${hazard.kindLabel} ${aheadMeters < 15 ? 'here' : 'ahead'}';

  /// Whether to ask "Still there?". Not about an official fire: its agency
  /// knows, and a driver sees one side of it at most.
  bool get asks => !onlyItsFeedDecides(hazard);

  /// How far outside the hazard's area the route passes at its closest:
  /// zero or less means through it.
  final double clearanceMeters;
}

/// Progress along the route at one moment.
class NavProgress {
  const NavProgress({
    required this.state,
    required this.at,
    required this.alongMeters,
    required this.offMeters,
    required this.heading,
    required this.remainingMeters,
    required this.remaining,
    required this.next,
    required this.toNextMeters,
    required this.then,
    required this.hazards,
    this.stopsDone = 0,
    this.lanes = const [],
  });

  final NavState state;

  /// The lanes before the next turn, once it is time to change over.
  final List<LaneHint> lanes;

  /// How many of the track's stops you have been to.
  final int stopsDone;

  /// Where to draw you: on the road when you're on the route.
  final LatLng at;
  final double alongMeters;
  final double offMeters;

  /// Direction of travel, degrees from north.
  final double heading;
  final double remainingMeters;
  final Duration remaining;

  /// The next turn (or the arrival), and how far to it.
  final TrackStep? next;
  final double toNextMeters;

  /// The turn right after [next], when it comes too soon to wait for.
  final TrackStep? then;

  /// Hazards near the road ahead, nearest first.
  final List<HazardAhead> hazards;
}

/// Turns positions into progress along one [RouteTrack].
///
/// It keeps a little state between positions: where along the route you
/// were (so a corner passed twice resolves to the right pass) and how many
/// positions in a row were off the route (one bad GPS fix isn't a wrong
/// turn).
class NavTracker {
  NavTracker(this.track, {double? offRouteMeters, double? arriveMeters})
    : offRouteMeters = offRouteMeters ?? (track.plan.mode == TravelMode.car ? 45 : 30),
      arriveMeters = arriveMeters ?? (track.plan.mode == TravelMode.car ? 35 : 20);

  final RouteTrack track;

  /// Further than this from the route counts as off it.
  final double offRouteMeters;

  /// As far as a ferry can be from the line on the map.
  static const boatMeters = 3000.0;

  /// Closer than this to the end counts as arrived.
  final double arriveMeters;

  /// Off-route positions in a row needed before re-planning.
  static const offRouteFixes = 3;

  /// The turn after the next shows when it is this close after it.
  static const thenWithinMeters = 150.0;

  /// The lanes show when the turn is this near, whichever comes first.
  static const lanesMeters = 250.0, lanesSeconds = 45.0;

  /// Hazards are looked for this far down the road.
  static const lookAheadMeters = 3000.0;

  /// How much further a cloud is taken to have drifted than it has by now:
  /// about as long as it takes to drive as far as an alert looks.
  static const alertHours = 0.05;

  /// A hazard counts as on the way when the route passes this close to
  /// the edge of its area.
  static const hazardMarginMeters = 150.0;

  /// How far around what a driver reported it still is the same road: the
  /// far carriageway, and a position that was a little off.
  static const trafficMeters = 40.0;

  double? _along;
  int _offCount = 0;
  bool _arrived = false;
  int _stopsDone = 0;

  /// Where along the route the last position was.
  double? get alongMeters => _along;

  /// Progress at [at], a position whose likely error is [accuracyMeters].
  NavProgress update(LatLng at, {double accuracyMeters = 0, Iterable<Hazard> hazards = const [], DateTime? now}) {
    // From the last stop you have been to, to the next: a place isn't
    // visited until you have been there, however the road runs.
    final from = _stopsDone == 0 ? 0.0 : track.stops[_stopsDone - 1].alongMeters;
    final to = _stopsDone < track.stops.length ? track.stops[_stopsDone].alongMeters : null;
    var snap = track.snap(at, near: _along, from: from, to: to);
    // Lost the thread (a long gap, or a jump): look along the whole route.
    if (_along != null && snap.offMeters > offRouteMeters) {
      final anywhere = track.snap(at, from: from, to: to);
      if (anywhere.offMeters < snap.offMeters) snap = anywhere;
    }
    // A rough fix can't tell a parallel street from the route; allow for
    // half its error before calling it off route.
    final limit = offRouteMeters + math.min(accuracyMeters, 60) / 2;
    // A boat goes its own way over the water. Nobody on it has taken a wrong
    // turn.
    final afloat = snap.offMeters < boatMeters && track.isBoatAt(snap.alongMeters);
    final off = snap.offMeters > limit && !afloat;
    _offCount = off ? _offCount + 1 : 0;
    if (!off) _along = snap.alongMeters;
    if (!off && to != null && to - snap.alongMeters <= arriveMeters) {
      _stopsDone++;
      _along = to;
    }
    final along = _along ?? snap.alongMeters;

    final remainingMeters = math.max(0.0, track.length - along);
    if (!off && _stopsDone == track.stops.length && remainingMeters <= arriveMeters) _arrived = true;
    final state = _arrived
        ? NavState.arrived
        : _offCount >= offRouteFixes
        ? NavState.offRoute
        : NavState.guiding;

    // The next step that starts ahead of you (the start step never counts).
    TrackStep? next, then;
    for (final (i, s) in track.steps.indexed) {
      if (s.step.turn == Turn.start && s.kind != LegKind.rail) continue;
      if (s.alongMeters > along + 3) {
        next = s;
        if (i + 1 < track.steps.length) {
          final after = track.steps[i + 1];
          if (after.alongMeters - s.alongMeters <= thenWithinMeters) then = after;
        }
        break;
      }
    }

    final toNext = next == null ? 0.0 : next.alongMeters - along;
    final lanesNow =
        next != null &&
        (toNext <= lanesMeters || track.secondsAt(next.alongMeters) - track.secondsAt(along) <= lanesSeconds);

    return NavProgress(
      state: state,
      lanes: lanesNow ? next.step.lanes : const [],
      at: snap.offMeters > limit ? at : snap.point,
      alongMeters: along,
      offMeters: snap.offMeters,
      heading: track.bearingAt(along + 1),
      remainingMeters: remainingMeters,
      remaining: Duration(milliseconds: ((track.totalSeconds - track.secondsAt(along)) * 1000).round()),
      next: next,
      toNextMeters: next == null ? remainingMeters : math.max(0, next.alongMeters - along),
      then: then,
      hazards: hazardsAhead(track, along, hazards, now: now),
      stopsDone: _stopsDone,
    );
  }
}

/// Hazards whose area (the spot itself, and any plume drifting from it)
/// comes within [NavTracker.hazardMarginMeters] of the route in the next
/// [lookAhead] metres after [along], nearest first.
///
/// The distance ahead is to where the road enters the area, which is what
/// a driver needs warning of; for a road that only passes close by, it is
/// to the closest approach. Already inside one, it is zero.
///
/// A cloud counts as far as it has drifted by [now], and a little more for
/// the minutes it takes to drive up to it. Where it will be in three hours
/// matters to the route; asking "Still there?" about smoke that hasn't come
/// yet would be asking about nothing.
List<HazardAhead> hazardsAhead(
  RouteTrack track,
  double along,
  Iterable<Hazard> hazards, {
  double lookAhead = NavTracker.lookAheadMeters,
  DateTime? now,
}) {
  if (track.points.length < 2) return const [];
  final end = math.min(track.length, along + lookAhead);
  final first = track._segmentAt(along), last = track._segmentAt(end);
  double alongOf(int i, double t) => track._along[i] + (track._along[i + 1] - track._along[i]) * t;
  final found = <HazardAhead>[];
  final onWheels = track.plan.mode == TravelMode.car || track.plan.mode == TravelMode.bike;
  for (final hazard in hazards) {
    if (!hazard.type.isDanger) continue;
    final traffic = hazard.type.isTraffic;
    if (traffic && !onWheels) continue;
    final areas = traffic
        ? [Avoid(LatLng(hazard.latitude, hazard.longitude), NavTracker.trafficMeters)]
        : avoidAreas([hazard], now: now, hours: NavTracker.alertHours);
    if (areas.isEmpty) continue;
    double edge(double meters) =>
        areas.map((a) => const Distance().distance(a.center, track.pointAt(meters)) - a.radiusMeters).reduce(math.min);
    // The closest you come from here on, starting with where you are.
    var clearance = edge(along), closest = along;
    double? entered;
    for (var i = first; i <= last; i++) {
      final a = track.points[i], b = track.points[i + 1];
      for (final area in areas) {
        final (t, d) = _project(area.center, a, b);
        final at = alongOf(i, t);
        if (at >= along && at <= end && d - area.radiusMeters < clearance) {
          clearance = d - area.radiusMeters;
          closest = at;
        }
        // Where the road crosses into the area, if it does, and is still
        // inside it from here.
        if (_crossing(area.center, a, b, area.radiusMeters) case (final tIn, final tOut)) {
          final inAt = alongOf(i, tIn), outAt = alongOf(i, tOut);
          if (outAt < along || inAt > end) continue;
          final entry = math.max(inAt, along);
          if (entered == null || entry < entered) entered = entry;
        }
      }
    }
    // A jam on the road next to yours is somebody else's.
    if (traffic && entered == null) continue;
    // And so is one on the other side of it.
    if (hazard.type == HazardType.trafficJam && !isYourSide(hazard, track.bearingAt(entered!))) continue;
    if (clearance > NavTracker.hazardMarginMeters) {
      // Not close at its closest; but you may be inside an area whose
      // centre is behind you.
      if (entered == null) continue;
    }
    // Driving away from one, the closest you will be is where you are now.
    // It stays for a moment, for whoever just saw it to answer, and goes.
    if (entered == null && closest == along && edge(math.max(0, along - NavTracker.hazardMarginMeters)) <= clearance) {
      continue;
    }
    found.add(
      HazardAhead(
        hazard: hazard,
        aheadMeters: (entered ?? closest) - along,
        // A road that enters the area passes through it: never a positive
        // clearance, even when its closest point is already behind you.
        clearanceMeters: entered != null ? math.min(clearance, 0) : clearance,
      ),
    );
  }
  found.sort((a, b) => a.aheadMeters.compareTo(b.aheadMeters));
  return found;
}

/// Where the segment [a]-[b] is inside the circle around [c] of [radius]
/// metres: the entry and exit as fractions of the segment, or null when it
/// never is.
(double, double)? _crossing(LatLng c, LatLng a, LatLng b, double radius) {
  final k = math.cos(a.latitude * math.pi / 180);
  const m = 111320.0;
  final bx = (b.longitude - a.longitude) * k * m, by = (b.latitude - a.latitude) * m;
  final cx = (c.longitude - a.longitude) * k * m, cy = (c.latitude - a.latitude) * m;
  final len2 = bx * bx + by * by;
  if (len2 <= 0) return cx * cx + cy * cy <= radius * radius ? (0, 1) : null;
  final t0 = (cx * bx + cy * by) / len2;
  final px = cx - bx * t0, py = cy - by * t0;
  final perp2 = px * px + py * py;
  if (perp2 > radius * radius) return null;
  final half = math.sqrt(radius * radius - perp2) / math.sqrt(len2);
  final tIn = t0 - half, tOut = t0 + half;
  if (tOut < 0 || tIn > 1) return null;
  return (math.max(0.0, tIn), math.min(1.0, tOut));
}

/// A turn distance the way a driver reads it: "Now", "40 m", "350 m",
/// "1.2 km", "14 km". Rounded harder the further it is, since nobody
/// needs to know it's 347 metres.
String formatTurnDistance(double meters) {
  if (meters < 15) return 'Now';
  if (meters < 100) return '${(meters / 10).round() * 10} m';
  if (meters < 1000) {
    final rounded = (meters / 50).round() * 50;
    return rounded >= 1000 ? '1.0 km' : '$rounded m';
  }
  if (meters < 10000) return '${(meters / 1000).toStringAsFixed(1)} km';
  return '${(meters / 1000).round()} km';
}

/// The words of a step split for a sign: the road in large type, the
/// action above it. "Turn left onto Bank St" is ("Turn left", "Bank St").
(String, String) signWords(String instruction) {
  for (final joiner in const [' to stay on ', ' onto ', ' on ', ' at ', ' to ']) {
    final i = instruction.indexOf(joiner);
    if (i > 0) return (instruction.substring(0, i), instruction.substring(i + joiner.length));
  }
  return ('', instruction);
}

/// Plays a route back as if travelling it, [speedUp] times faster than
/// planned: the preview, for seeing a route before taking it, or with no
/// location at all (a desktop, a test).
class RouteSimulator {
  RouteSimulator(this.track, {this.speedUp = 4});

  final RouteTrack track;
  final double speedUp;

  /// How long the playback lasts.
  Duration get duration => Duration(milliseconds: (track.totalSeconds / speedUp * 1000).round());

  /// Where the traveller is after [elapsed] of playback, how fast they're
  /// going (planned speed, metres per second) and which way.
  ({LatLng at, double speedMps, double heading, bool done}) at(Duration elapsed) {
    final seconds = elapsed.inMilliseconds / 1000 * speedUp;
    final along = track.alongAtSeconds(seconds);
    // Planned speed over the next second of travel.
    final ahead = track.alongAtSeconds(seconds + 1);
    return (
      at: track.pointAt(along),
      speedMps: math.max(0.0, ahead - along),
      heading: track.bearingAt(along + 1),
      done: seconds >= track.totalSeconds,
    );
  }
}

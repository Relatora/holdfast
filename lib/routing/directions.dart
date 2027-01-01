/// State for the directions panel: where to, how, from where, and the
/// resulting route.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../hazards/effects/danger_zone.dart';
import '../pois/poi.dart' show Poi;
import '../borders/borders.dart';
import '../hazards/effects/spread.dart';
import '../hazards/hazard.dart';
import '../location/locator.dart';
import '../outlook/outlook.dart' show hoursSinceStart;
import 'area_streets.dart';
import 'road_kinds.dart';
import 'router.dart';
import 'routing_graph.dart';
import 'trip_stops.dart';
import 'trip_streets.dart';

/// How long a trip might take: a route keeps out of where a cloud is now
/// and where it will be by then.
const _tripHours = 3.0;

/// The ground a route planned at [now] should keep out of. A cloud is
/// counted from when it started, as the outlook counts it, so one reported
/// two hours ago is avoided as far as it will be in [hours] more.
List<Avoid> avoidAreas(Iterable<Hazard> hazards, {DateTime? now, double hours = _tripHours}) {
  final at = now ?? DateTime.now();
  return [
    // Reports of one event are one mark, and every place in them counts. A
    // wind the app only estimated moves no route: the hazard's own ground
    // is kept clear of, and its cloud is left to be seen and warned of.
    for (final h in hazards.expand((h) => h.withoutEstimates.everywhere)) ...[
      if (dangerZoneMeters(h) > 0)
        Avoid(LatLng(h.latitude, h.longitude), dangerZoneMeters(h), source: h.id, core: true),
      // Where smoke, gas, ash or fallout is likely to be by the end. Not that
      // of a demo (see RealHazards): a pretend cloud is tens of kilometres
      // long, and would take real trips the long way round.
      if (!h.isDemo)
        for (final c in plumeCircles(h, hours: hours + math.max(hoursSinceStart(h, at), 0)))
          Avoid(c.center, c.radius, source: h.id),
    ],
  ];
}

/// Whether a route from [from] to [to] leads out of danger: it starts inside
/// one of the [avoid] areas and ends outside them all.
bool leadsOut(LatLng from, LatLng to, List<Avoid> avoid) {
  const distance = Distance();
  bool inside(LatLng p) => avoid.any((a) => distance(p, a.center) <= a.radiusMeters);
  return inside(from) && !inside(to);
}

/// The device's GPS position, or null when it has none or may not share it.
///
/// GPS works with no network at all, which is the point; but a desktop
/// without a location service, or a refused permission, is normal and
/// simply means routes start from the middle of the map instead. The home
/// screen passes its own [DeviceLocator] so routes start from the dot on the map.
Future<LatLng?> currentLocation() async => switch (await DeviceLocator().gps()) {
  Located(:final fix) => fix.at,
  LocateFailed() => null,
};

RoutingGraph _decode(Uint8List bytes) => RoutingGraph.decode(bytes);

/// A place to leave the car near the destination, and how far the walk from
/// it is along the streets.
typedef ParkingOption = ({Poi lot, double walkMeters});

class Directions extends ChangeNotifier {
  Directions({
    required this.loadPack,
    this.areaStreets,
    required this.mapCenter,
    this.locate = currentLocation,
    this.bordersBetween,
    this.mayCross,
    this.parkingNear,
    this.parksFirst,
    this.keepsOff,
  });

  /// Loads the routing pack of a region, by the id it was asked for with
  /// (null when it has none).
  final Future<Uint8List?> Function(String regionId) loadPack;

  /// The streets of a region that has them in squares: a saved area. Null for
  /// any other. They are too many to have at once, so only what a trip needs
  /// is read, and again when it goes somewhere else.
  final Future<AreaStreets?> Function(String regionId)? areaStreets;

  /// The middle of the map right now: the fallback start point.
  final LatLng Function() mapCenter;
  final Future<LatLng?> Function() locate;

  /// The borders on the way from one place to another, and whether going
  /// over them is all right. Without the first, routes ignore them.
  final Future<Borders> Function(LatLng from, LatLng to)? bordersBetween;
  final bool Function()? mayCross;
  Borders? _borders;

  /// The kinds of road the settings say to keep off.
  final Set<RoadKind> Function()? keepsOff;

  /// Those to keep off on this trip only.
  Set<RoadKind> get offOnThisTrip => _alsoOff;
  Set<RoadKind> _alsoOff = const {};

  /// All of them.
  Set<RoadKind> get without => {...?keepsOff?.call(), ..._alsoOff};

  /// Keeps off [kind] for this trip, or no longer.
  void keepOff(RoadKind kind, bool value) {
    if (_alsoOff.contains(kind) == value) return;
    _alsoOff = value ? {..._alsoOff, kind} : _alsoOff.difference({kind});
    _replan();
  }

  /// The parking around a place, nearest first. Without it none is offered.
  final Iterable<Poi> Function(LatLng at)? parkingNear;

  /// Nobody walks further than this from the car if they can help it.
  static const maxParkingWalk = 1500.0;

  /// Where a drive could end instead of at the door, the shortest walk
  /// first. Empty for any other way of getting there.
  List<ParkingOption> get parking => mode == TravelMode.car ? _parking : const [];
  List<ParkingOption> _parking = const [];

  /// The place [_parking] was looked up for.
  LatLng? _parkingFor;

  /// The one the route leads to now, instead of to the [door].
  ParkingOption? parkedAt;

  /// The place itself, and its name, while the route leads to parking.
  LatLng? _door;
  String _doorLabel = '';
  /// [places] as they were asked for: the place itself, also while the route
  /// leads to parking for it.
  List<TripStop> get placesMeant => parkedAt == null ? places : [..._stops, TripStop(_door!, _doorLabel)];

  String get doorLabel => _door == null ? destinationLabel : _doorLabel;
  LatLng? get door => _door ?? destination;

  Router? _router;
  String? _routerRegion;

  /// The map of this trip, when its streets have no stop sign or traffic light
  /// anywhere.
  String? get mapWithoutSigns => _router?.graph.hasSigns ?? true ? null : _routerRegion;

  /// The saved area the streets are from, when they are, and those of them
  /// that [_router] knows.
  AreaStreets? _area;
  TripStreets? _trip;

  /// Counts what was asked to be read, as only the last one still matters.
  int _asked = 0;
  List<LatLng>? _readingTrip;

  /// Counts the questions put to it: another place, start or order. An answer
  /// to an older one is thrown away.
  int _question = 0;
  int get question => _question;

  /// [_trip] has the side roads too: there is no more to be had.
  bool _wide = false;

  LatLng? destination;
  String destinationLabel = '';

  /// The places to call at before [destination], in order.
  List<TripStop> get stops => _stops;
  List<TripStop> _stops = const [];

  /// Every place the trip goes to, the end of it last.
  List<TripStop> get places => [..._stops, if (destination case final to?) TripStop(to, destinationLabel)];

  /// More than anybody has on one trip, and what the quickest order of can
  /// still be worked out in a few seconds.
  static const maxPlaces = 9;
  bool get isFull => places.length >= maxPlaces;
  TravelMode mode = TravelMode.walk;

  LatLng? origin;

  /// True when [origin] is the device's position rather than the map centre.
  bool fromMyLocation = false;
  LatLng? _myLocation;

  /// The place the trip starts at, once another was put first (see
  /// [setPoints] and [swapEnds]). Null while it starts at your position or the
  /// map centre.
  TripStop? get start => _start;
  TripStop? _start;

  /// The whole trip in order: where it starts, and every place it goes to.
  List<TripStop> get points => [if (origin case final from?) _start ?? _firstStart(from), ...places];
  TripStop _firstStart(LatLng at) => TripStop(at, fromMyLocation ? 'My location' : 'The map centre');

  /// Where the map was centred is somewhere else by now. Anywhere but at the
  /// start, that is a spot like any other.
  static const spot = 'A spot on the map';
  TripStop _nowSpot(TripStop p) =>
      !fromMyLocation && _start == null && p.at == origin && p.label == 'The map centre' ? TripStop(p.at, spot) : p;

  /// What the trip started from before that, and whether it was your position.
  LatLng? _swappedFrom;
  bool _swappedMine = false;

  /// Whether your position is still in the trip, only not at its start.
  bool get goesHome => _start != null && _swappedMine && places.any((p) => p.at == _swappedFrom);

  /// Whether swapping its ends makes the trip start from there again.
  bool get swapsBack => _start != null && door == _swappedFrom;

  /// What had been decided about parking by then: the lot, or null for the
  /// door. Null as a whole when nobody had.
  ({ParkingOption? lot})? _swappedParking;

  /// Where the map was centred when directions were asked for. Opening a
  /// place flies the map to it, so "the map centre" afterwards would be the
  /// destination itself; the caller passes the view from before the flight.
  LatLng? _viewCenter;

  RoutePlan? plan;
  String? error;

  /// Something worth knowing that isn't an error, e.g. why the route starts
  /// from the map view instead of the device's position.
  String? notice;

  /// Why the trip starts by the [mode] it does, when that needs saying: until
  /// you choose for yourself.
  String? why;
  bool busy = false;

  List<Avoid> _avoid = const [];

  bool get isOpen => destination != null;

  /// Opens directions to [to]. [regionId] keys the cached router, so the
  /// pack is only decoded again after switching maps. [why] is what is worth
  /// knowing about going [by] that.
  Future<void> open({
    required LatLng to,
    required String label,
    required String regionId,
    required List<Avoid> avoid,
    LatLng? viewCenter,
    TravelMode? by,
    String? why,
  }) async {
    final mine = ++_question;
    this.why = why;
    destination = to;
    _stops = const [];
    _start = null;
    _alsoOff = const {};
    _forgetParking();
    if (by != null) mode = by;
    _viewCenter = viewCenter;
    destinationLabel = label;
    _setAvoid(avoid);
    plan = null;
    error = null;
    busy = true;
    notifyListeners();

    try {
      await _ready(regionId);
    } on RoutingFormatException catch (e) {
      error = 'This map\'s directions data could not be read (${e.message}).';
    }
    // Closed, or asked for somewhere else, while the pack was read.
    if (mine != _question) return;
    if (_router == null && _area == null) {
      busy = false;
      error ??=
          'This map has no streets to find a way on.';
      notifyListeners();
      return;
    }

    // Asked every time: you may have come a long way since the last route.
    _myLocation = await locate();
    if (mine != _question) return;
    notice = null;
    final here = _myLocation;
    if (here != null && !covers(here)) {
      // A real position, but outside this map: starting there can only
      // fail, so start from the map view and say why.
      fromMyLocation = false;
      notice = 'You are outside this map, so the route starts from the map view.';
    } else {
      fromMyLocation = here != null;
    }
    origin = fromMyLocation ? here! : (_viewCenter ?? mapCenter());
    _borders = null;
    await _prepare();
  }

  /// The map of this trip was updated, and goes by [regionId] now: reads its
  /// streets again and plans the same trip on them.
  Future<void> readAgain(String regionId) async {
    if (!isOpen || busy || origin == null || _routerRegion == null || _routerRegion == regionId) return;
    final mine = ++_question;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await _ready(regionId);
    } on RoutingFormatException catch (e) {
      error = 'This map\'s directions data could not be read (${e.message}).';
    }
    if (mine != _question) return;
    if (_router != null || _area != null) return _readAndPlan();
    plan = null;
    error ??= 'This map has no streets to find a way on.';
    busy = false;
    notifyListeners();
  }

  /// Learns which borders are near the trip as it is now, reads its streets,
  /// and plans it.
  Future<void> _prepare() async {
    final from = origin, mine = _question;
    if (from == null) return;
    if (bordersBetween case final between?) {
      // The two corners of the ground it covers.
      final all = [from, for (final p in places) p.at];
      final lats = [for (final p in all) p.latitude], lons = [for (final p in all) p.longitude];
      final borders = _stops.isEmpty
          ? await between(from, all.last)
          : await between(
              LatLng(lats.reduce(math.min), lons.reduce(math.min)),
              LatLng(lats.reduce(math.max), lons.reduce(math.max)),
            );
      if (mine != _question) return;
      _borders = borders;
    }
    await _readAndPlan();
  }

  // ---- Stops -----------------------------------------------------------------

  /// Also calls at [stop], where that makes for the smallest detour.
  Future<void> addStop(TripStop stop, {LatLng? from}) {
    if (!isOpen || isFull || places.any((p) => p.at == stop.at)) return Future.value();
    final to = placesMeant;
    return setPlaces([...to]..insert(smallestDetour(stop.at, from ?? origin, to), stop), from: from);
  }

  /// Leaves out place [index] of [places]. Without its last one the trip is off.
  Future<void> removePlace(int index) => setPlaces([...places]..removeAt(index));

  /// Goes to [to] instead, in that order.
  ///
  /// While driving, [from] is where you are now.
  Future<void> setPlaces(List<TripStop> to, {LatLng? from}) async {
    if (!isOpen) return;
    if (from != null) _startAt(from);
    if (to.isEmpty) return close();
    _callAt(_parkedLast(to), from: from);
    await _prepare();
  }

  /// Goes by [to] instead, which has the start of the trip too, as [points]
  /// has. Whatever is first is where it starts. Your own position is live again
  /// once it is back there; anywhere else it is the spot it was when it left.
  Future<void> setPoints(List<TripStop> to) async {
    final from = origin;
    if (!isOpen || from == null) return;
    if (to.length < 2) return close();
    to = _parkedLast(to);
    if (to.first != points.first) to = [for (final p in to) _nowSpot(p)];
    final first = to.first;
    if (first == points.first) return setPlaces(to.sublist(1));
    if (_start == null) {
      _swappedFrom = from;
      _swappedMine = fromMyLocation;
    }
    // What was decided about parking was for another trip than this.
    _swappedParking = null;
    final again = first.at == _swappedFrom;
    _start = again ? null : first;
    origin = first.at;
    fromMyLocation = again && _swappedMine;
    notice = null;
    _callAt(to.sublist(1));
    if (fromMyLocation && !await _whereYouAreNow()) return;
    await _prepare();
  }

  /// A car park is where a drive ends. Anywhere else in the trip it is the
  /// place itself that was meant.
  List<TripStop> _parkedLast(List<TripStop> to) {
    if (parkedAt == null) return to;
    final lot = places.last, itself = TripStop(_door!, _doorLabel);
    return [for (final (i, p) in to.indexed) p == lot && i < to.length - 1 ? itself : p];
  }

  /// The trip starts where you are, and you may have moved since that was last
  /// looked up. False when something else was asked for meanwhile.
  Future<bool> _whereYouAreNow() async {
    final mine = _question, here = await locate();
    if (mine != _question) return false;
    if (here != null && covers(here)) origin = _myLocation = here;
    return true;
  }

  void _callAt(List<TripStop> to, {LatLng? from}) {
    _question++;
    if (parkedAt != null && to.last.at == destination) {
      _stops = to.sublist(0, to.length - 1);
    } else {
      // Whoever chose the door goes to the door, also by way of a stop.
      final toDoor = _parkingSettled && parkedAt == null && to.last.at == destination;
      _forgetParking();
      _parkingSettled = toDoor;
      _stops = to.sublist(0, to.length - 1);
      destination = to.last.at;
      destinationLabel = to.last.label;
    }
    // On the road the way to a new place isn't changed once more. And on the
    // way back to where you were, nobody asked for a car park.
    if (from != null || _start != null && destination == _swappedFrom) _parkingSettled = true;
    plan = null;
    error = null;
    saved = null;
    busy = true;
    notifyListeners();
  }

  /// The way back: from the destination to where the trip started, by the same
  /// stops the other way round. It is worked out anew, as one-way streets and
  /// banned turns make it another way. Once more, and it is as it was.
  Future<void> swapEnds() async {
    final from = origin, to = door;
    if (from == null || to == null) return;
    final mine = ++_question, toLabel = doorLabel;
    final end = _start ?? _nowSpot(_firstStart(from));
    // Not when another destination was chosen since: that is where it starts.
    final asItWas = swapsBack;
    if (_start == null) {
      _swappedFrom = from;
      _swappedMine = fromMyLocation;
      _swappedParking = _parkingSettled ? (lot: parkedAt) : null;
    }
    final parking = asItWas ? _swappedParking : (lot: null);
    _forgetParking();
    // On the way home nobody asked for a car park. They are still offered.
    _parkingSettled = parking != null;
    _start = asItWas ? null : TripStop(to, toLabel);
    _stops = _stops.reversed.toList();
    destination = end.at;
    destinationLabel = end.label;
    origin = to;
    fromMyLocation = asItWas && _swappedMine;
    plan = null;
    error = null;
    notice = null;
    saved = null;
    busy = true;
    notifyListeners();
    if (fromMyLocation && !await _whereYouAreNow()) return;
    await _prepare();
    if (parking?.lot case final lot? when mine == _question && mode == TravelMode.car) park(lot);
  }

  /// Whether somebody at [here] is where the trip starts, and can set off.
  bool startsAt(LatLng? here) =>
      fromMyLocation ||
      here != null && _start != null && const Distance().distance(here, _start!.at) <= _atStartMeters;

  /// From one end of a large shop's car park to the other.
  static const _atStartMeters = 250.0;

  /// What the last [findQuickestOrder] came to: how much sooner you are
  /// there. Zero when the order was the quickest already.
  Duration? saved;

  /// Puts the places in the order that is the quickest to drive, walk or
  /// ride; with [keepLast] the trip still ends where it does.
  ///
  /// Every way between two places is looked for, one at a time, so that the
  /// screen goes on in between. Those that turn out to be needed are then
  /// there already.
  Future<void> findQuickestOrder({bool keepLast = true, LatLng? here}) async {
    if (here != null && !busy) _startAt(here);
    final from = origin, all = places;
    if (from == null || all.length < 2 || busy || parkedAt != null) return;
    final mine = _question, by = mode;
    busy = true;
    saved = null;
    notifyListeners();
    final starts = [from, for (final p in all) p.at];
    final seconds = [for (final _ in starts) List.filled(all.length, double.infinity)];
    for (final (i, start) in starts.indexed) {
      for (final (j, end) in all.indexed) {
        if (i == j + 1) continue;
        // Nobody leaves the end of the trip, or goes there first.
        if (keepLast && (i == all.length || i == 0 && j == all.length - 1)) continue;
        await Future<void>.delayed(Duration.zero);
        final router = _router;
        if (mine != _question || by != mode || router == null) return;
        try {
          seconds[i][j] = _leg(router, start, end.at).duration.inMilliseconds / 1000;
        } on NoRouteException {
          // Not from there, then.
        }
      }
    }
    final best = quickestOrder(seconds, keepLast: keepLast);
    busy = false;
    if (best == null) {
      error = 'There is no way to one of these places.';
      return notifyListeners();
    }
    // Against the same places as they are now, from here: on the road the plan
    // has what is behind you in it.
    var asIs = seconds[0][0];
    for (var i = 1; i < all.length; i++) {
      asIs += seconds[i][i];
    }
    final sooner = asIs.isFinite
        ? Duration(milliseconds: ((asIs - best.seconds) * 1000).round())
        : null;
    // A few seconds are no reason to change what somebody had in mind.
    if (sooner != null && sooner < const Duration(seconds: 30)) {
      saved = Duration.zero;
      return notifyListeners();
    }
    await setPlaces([for (final i in best.order) all[i]]);
    saved = sooner;
    notifyListeners();
  }

  /// The trip starts where you are again. What was your position when another
  /// place was put first no longer is.
  void _leaveSwap() {
    if (_start == null) return;
    _start = null;
    if (!_swappedMine) return;
    const then = 'Where you set out';
    if (destination == _swappedFrom) destinationLabel = then;
    _stops = [for (final stop in _stops) stop.at == _swappedFrom ? TripStop(stop.at, then) : stop];
  }

  void _startAt(LatLng here) {
    _leaveSwap();
    origin = here;
    _myLocation = here;
    fromMyLocation = true;
  }

  /// Guidance has been to the first [count] stops: they are behind you.
  void visited(int count) {
    _stops = _stops.sublist(math.min(count, _stops.length));
    notifyListeners();
  }

  /// Ways already found, from place to place: changing one stop leaves most
  /// of the trip as it was.
  final _legs = <(LatLng, LatLng), RoutePlan>{};
  Object? _legsOf;

  RoutePlan _leg(Router router, LatLng from, LatLng to) {
    final cross = mayCross?.call() ?? false;
    final off = without;
    final of = (router, mode, _borders, cross, RoadKind.bitsOf(off));
    if (of != _legsOf || _legs.length > 200) _legs.clear();
    _legsOf = of;
    return _legs[(from, to)] ??= router.plan(from, to, mode, avoid: _avoid, borders: _borders, mayCross: cross, without: off);
  }

  void _setAvoid(List<Avoid> avoid) {
    _avoid = avoid;
    _legs.clear();
  }

  RoutePlan _planTrip(Router router, LatLng from) {
    final parts = <RoutePlan>[];
    var at = from;
    for (final place in places) {
      try {
        parts.add(_leg(router, at, place.at));
      } on NoRouteException catch (e) {
        throw _stops.isEmpty ? e : NoRouteException('${place.label}: ${e.message}');
      }
      at = place.at;
    }
    return joinParts(parts, [for (final stop in _stops) stop.label]);
  }

  /// Whether a trip can start or stop at [point]. True when it isn't known.
  bool covers(LatLng point) => _area?.covers(point) ?? _router?.covers(point) ?? true;

  /// The trip from [from], as the points it has to know the streets around.
  List<LatLng> _pointsFrom(LatLng from) => [from, for (final p in places) p.at];

  /// Whether the streets between [points] are in memory: always, for a map
  /// that has all of them there.
  bool _knows(List<LatLng> points) {
    if (_area == null) return true;
    final trip = _trip;
    if (trip == null) return false;
    if (mode == TravelMode.train && !trip.changes) return false;
    return points.every(trip.hasAllAround);
  }

  /// Reads the streets for a trip along [points], if they aren't here. With
  /// [ahead] also when they are, as they soon won't be.
  Future<void> _readFor(List<LatLng> points, {bool wide = false, bool ahead = false}) async {
    final area = _area;
    if (area == null || !wide && !ahead && _knows(points)) return;
    final mine = ++_asked;
    _readingTrip = points;
    _unreadable = '';
    try {
      final trip = await area.between({...points}.toList(), limits: wide
          ? StreetLimits.wider
          : mode == TravelMode.train
          ? StreetLimits.train
          : const StreetLimits());
      if (mine != _asked || !identical(area, _area)) return;
      _trip = trip;
      _router = Router(trip.graph);
      _wide = wide;
    } on RoutingFormatException catch (e) {
      if (mine == _asked) _unreadable = '(${e.message})';
    } catch (e) {
      debugPrint('Streets unreadable: $e'); // The files are gone, or no memory for them.
    } finally {
      if (mine == _asked) _readingTrip = null;
    }
  }

  String _unreadable = '';

  /// Plans the trip once its streets are here.
  Future<void> _readAndPlan() async {
    final from = origin, mine = _question;
    if (from == null || !isOpen) return;
    final points = _pointsFrom(from);
    await _readFor(points);
    if (mine != _question || origin != from) return;
    if (_knows(points)) return _replan();
    if (_readingTrip != null) return; // Asked for anew meanwhile.
    plan = null;
    error = ['This area\'s streets could not be read', if (_unreadable.isNotEmpty) _unreadable].join(' ');
    busy = false;
    notifyListeners();
  }

  /// There may be a way, or one around the danger, over roads that were left
  /// out: a second look with more of them.
  bool get _worthMore =>
      _area != null &&
      !_wide &&
      _readingTrip == null &&
      _trip?.whole == false &&
      mode != TravelMode.train && // All of the rails are there already.
      (plan == null || plan!.throughHazard || plan!.kinds.any(without.contains));

  Future<void> _lookFurther() async {
    final from = origin, by = mode, mine = _question;
    if (from == null || !isOpen) return;
    busy = true;
    error = null;
    notifyListeners();
    await _readFor(_pointsFrom(from), wide: true);
    if (mine != _question || origin != from) return;
    // Another way of travelling was picked meanwhile: that is a new question.
    if (mode != by && !_wide) return;
    _replan();
  }

  /// Guidance has come to [at]. Reads the streets around there before they
  /// are needed: leaving the route has to give a new one at once.
  void follow(LatLng at) {
    if (_area == null || !isOpen || _readingTrip != null) return;
    if (_trip?.hasAllAround(at, spare: 1500) ?? false) return;
    _readFor(_pointsFrom(at), ahead: true);
  }

  Future<void>? _reading;
  String? _readingRegion;

  /// Reads the directions data of [regionId] unless it is in memory, once
  /// however many ask while it is being read.
  Future<void> _ready(String regionId) async {
    if (_routerRegion == regionId) return;
    if (_readingRegion != regionId) {
      _readingRegion = regionId;
      _reading = () async {
        _router = null;
        _routerRegion = null;
        _area = null;
        _trip = null;
        _asked++;
        _readingTrip = null;
        if (await areaStreets?.call(regionId) case final area?) {
          if (_readingRegion != regionId) return;
          _area = area;
          _routerRegion = regionId;
          return;
        }
        final bytes = await loadPack(regionId);
        if (bytes == null) return;
        // Decoding a city's 7 MB pack takes a moment: keep it off the UI
        // thread where the platform allows.
        final router = Router(await compute(_decode, bytes));
        if (_readingRegion != regionId) return;
        _router = router;
        _routerRegion = regionId;
      }();
    }
    try {
      await _reading;
    } finally {
      if (_readingRegion == regionId) _readingRegion = null;
    }
  }

  /// The streets of [regionId], for a map drawn from them (the car's), or
  /// null when it has no directions data. Of a saved area only those around
  /// [near] are sure to be among them.
  Future<RoutingGraph?> streets(String regionId, {LatLng? near}) async {
    try {
      await _ready(regionId);
    } on RoutingFormatException {
      return null; // Said in the panel when a route is asked for.
    }
    if (_area != null && near != null && !(_trip?.hasAllAround(near, spare: 1500) ?? false)) {
      if (destination != null) {
        follow(near);
      } else if (_readingTrip == null) {
        await _readFor([near], ahead: true);
      }
    }
    return _router?.graph;
  }

  /// Where you are, or null when that is unknown or off the map of
  /// [regionId]. A route asked for now would start here, so whoever picks a
  /// destination by how near it is has to measure from the same place.
  Future<LatLng?> whereYouAre(String regionId) async {
    final here = await locate();
    if (here == null) return null;
    try {
      await _ready(regionId);
    } on RoutingFormatException {
      return here; // Said in the panel when the route is asked for.
    }
    return covers(here) ? here : null;
  }

  void setMode(TravelMode value) {
    if (mode == value) return;
    mode = value;
    why = null;
    if (value != TravelMode.car) _backToTheDoor();
    _replan();
  }

  /// Leads the drive to [option] instead, or with null to the door again.
  void park(ParkingOption? option) {
    if (!isOpen) return;
    _question++;
    _parkingSettled = true;
    _backToTheDoor();
    if (option != null) _leadTo(option);
    _replan();
  }

  void _leadTo(ParkingOption option) {
    _door = destination;
    _doorLabel = destinationLabel;
    parkedAt = option;
    destination = LatLng(option.lot.latitude, option.lot.longitude);
    destinationLabel = 'Parking for $_doorLabel';
  }

  /// Whether a drive to there is set up to the closest parking, from the
  /// settings. It is only picked: the door and the other lots are there to
  /// choose, and nothing sets off by itself.
  final bool Function(LatLng to)? parksFirst;

  /// You have picked where to park, or are on the road already.
  bool _parkingSettled = false;

  /// You set off: from here on nothing but you changes where the drive goes.
  void settleParking() => _parkingSettled = true;

  void _parkFirst(Router router, LatLng from) {
    if (_parkingSettled || _parking.isEmpty || !(parksFirst?.call(destination!) ?? false)) return;
    final toDoor = plan;
    _leadTo(_parking.first);
    try {
      plan = _planTrip(router, from);
    } on NoRouteException {
      // It can be walked to and not driven to.
      _backToTheDoor();
      plan = toDoor;
    }
  }

  /// The car is parked: from [from] on foot to the place itself. Returns the
  /// plan, or null when there is no way.
  RoutePlan? walkFromParking(LatLng from) {
    mode = TravelMode.walk;
    _stops = const [];
    _backToTheDoor();
    return rerouteFrom(from);
  }

  void _backToTheDoor() {
    if (_door case final door?) {
      destination = door;
      destinationLabel = _doorLabel;
    }
    _door = null;
    parkedAt = null;
  }

  void _forgetParking() {
    _parkingSettled = false;
    _door = null;
    parkedAt = null;
    _parkingFor = null;
    _parking = const [];
  }

  /// Looks once for each place. The walk is measured along the streets: the
  /// lot across the river is close only for a bird, and one across a border
  /// is no help at all.
  void _findParking(Router router, LatLng at) {
    if (_parkingFor == at) return;
    _parkingFor = at;
    const distance = Distance();
    final lots = [
      for (final lot in parkingNear?.call(at) ?? const <Poi>[])
        if (!_avoid.any((a) => distance(lot.wayIn, a.center) <= a.radiusMeters)) lot,
    ];
    // The place is a parking lot itself, and not a shop with one at the door.
    if (lots.any((lot) => distance(lot.wayIn, at) < 3)) {
      _parking = const [];
      return;
    }
    final walks = router.walksTo(at, [for (final lot in lots) lot.wayIn], within: maxParkingWalk, borders: _borders);
    final found = <ParkingOption>[
      for (final (i, lot) in lots.indexed)
        if (walks[i] case final walk?) (lot: lot, walkMeters: math.max(walk, distance(lot.wayIn, at))),
    ];
    found.sort((a, b) => a.walkMeters.compareTo(b.walkMeters));
    _parking = found.take(5).toList();
  }

  /// Switches the start between the device's position and the map centre.
  Future<void> useMyLocation(bool value) async {
    notice = null;
    if (value) {
      _myLocation = await locate();
      final here = _myLocation;
      if (here == null) {
        notice = _start == null
            ? 'This device isn\'t sharing a location, so the route starts from the map view.'
            : 'This device isn\'t sharing a location, and Go needs one.';
        notifyListeners();
        return;
      }
      if (!covers(here)) {
        notice = _start == null
            ? 'You are outside this map, so the route starts from the map view.'
            : 'You are outside this map, so you can\'t set off from here.';
        notifyListeners();
        return;
      }
    }
    _leaveSwap();
    fromMyLocation = value;
    _question++;
    final from = origin = value ? _myLocation : (_viewCenter ?? mapCenter());
    if (from != null && isOpen && !_knows(_pointsFrom(from))) {
      busy = true;
      notifyListeners();
      return _readAndPlan();
    }
    _replan();
  }

  /// Guidance left the route: plan again from [from], where the device is
  /// now. Returns the new plan, or null when there is no way from there.
  ///
  /// Null also when the streets there are still being read; the next position
  /// asks again.
  RoutePlan? rerouteFrom(LatLng from) {
    if (!isOpen || !_knows(_pointsFrom(from))) {
      follow(from);
      return null;
    }
    _question++;
    _parkingSettled = true;
    _startAt(from);
    notice = null;
    _replan(further: false);
    if (_worthMore && plan == null) _readFor(_pointsFrom(from), wide: true);
    return plan;
  }

  /// The best way on from [from], heading so many degrees, and others beside
  /// it: each all the way to the end. They differ up to the next stop, and
  /// from there on it is the same trip. One search at a time, so the screen
  /// goes on in between.
  Future<List<RoutePlan>> waysFrom(LatLng from, double heading) async {
    final router = _router, mine = _question, by = mode;
    if (!isOpen || router == null || by == TravelMode.train || !_knows(_pointsFrom(from))) return const [];
    final found = <RoutePlan>[];
    try {
      final ways = router.ways(
        from,
        places.first.at,
        by,
        heading: heading,
        avoid: _avoid,
        borders: _borders,
        mayCross: mayCross?.call() ?? false,
        without: without,
      );
      for (final way in ways) {
        found.add(_goOn(router, way));
        await Future<void>.delayed(Duration.zero);
        if (mine != _question || by != mode) return const [];
      }
    } on NoRouteException {
      return const []; // To a later stop.
    }
    return found;
  }

  /// [first] goes to the next place, and this from there to the end.
  RoutePlan _goOn(Router router, RoutePlan first) {
    final to = places;
    return joinParts(
      [first, for (var i = 1; i < to.length; i++) _leg(router, to[i - 1].at, to[i].at)],
      [for (final stop in _stops) stop.label],
    );
  }

  /// A way on from [from] that keeps out of [source] (see [Avoid.source]) and
  /// of everything else that is known, or null. It only begins by turning
  /// round when it has to, and where every way has something on it, [source]
  /// is the one to miss.
  Future<RoutePlan?> around(LatLng from, double heading, Object source) async {
    final points = _pointsFrom(from), mine = _question, by = mode;
    if (!isOpen || by == TravelMode.train) return null;
    final avoid = [
      for (final a in _avoid) Avoid(a.center, a.radiusMeters, source: a.source, core: a.source == source),
    ];
    RoutePlan? look() {
      final router = _router;
      if (router == null || !_knows(points)) return null;
      for (final way in [heading, null]) {
        try {
          final first = router.plan(
            from,
            places.first.at,
            by,
            avoid: avoid,
            borders: _borders,
            mayCross: mayCross?.call() ?? false,
            without: without,
            heading: way,
          );
          final plan = _goOn(router, first);
          if (!plan.through.contains(source)) return plan;
        } on NoRouteException {
          // Not without turning round, or not at all.
        }
      }
      return null;
    }

    final plan = look();
    if (plan != null || _area == null || _wide || _readingTrip != null) return plan;
    // The way round may be over side roads that were left out.
    await _readFor(points, wide: true);
    return mine == _question && by == mode ? look() : null;
  }

  /// Guidance has gone over to [way].
  void take(RoutePlan way) {
    if (!isOpen) return;
    plan = way;
    error = null;
    notifyListeners();
  }

  /// What is known of the hazards while a trip is under way: the next plan
  /// keeps out of them, and the road stays the one you are on.
  void learn(List<Avoid> avoid) => _setAvoid(avoid);

  /// New hazard reports arrived: plan again around them.
  void updateAvoid(List<Avoid> avoid) {
    if (!isOpen) return;
    _setAvoid(avoid);
    _replan();
  }

  void close() {
    _question++;
    destination = null;
    _stops = const [];
    _start = null;
    _alsoOff = const {};
    _legs.clear();
    saved = null;
    _forgetParking();
    plan = null;
    error = null;
    notice = null;
    why = null;
    busy = false;
    if (_area != null) {
      // Up to 100 MB, and quick to have again.
      _trip = null;
      _router = null;
      _wide = false;
      _asked++;
      _readingTrip = null;
    }
    notifyListeners();
  }

  /// With [further], it looks again among more roads when these give no good
  /// way; that takes a moment, and changes the plan when it is done.
  void _replan({bool further = true}) {
    final router = _router, from = origin, to = destination;
    if (router == null && _area == null || from == null || to == null) return;
    final points = _pointsFrom(from);
    if (!_knows(points)) {
      // Guidance has moved on, and the streets with it. Or they are on their
      // way already.
      if (!listEquals(_readingTrip, points)) _readAndPlan();
      busy = true;
      notifyListeners();
      return;
    }
    try {
      plan = _planTrip(router!, from);
      error = null;
      if (mode == TravelMode.car && _door == null) {
        _findParking(router, to);
        _parkFirst(router, from);
      }
    } on NoRouteException catch (e) {
      plan = null;
      error = e.message;
    }
    if (further && _worthMore) {
      _lookFurther();
      return;
    }
    busy = false;
    notifyListeners();
  }
}

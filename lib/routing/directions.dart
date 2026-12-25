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
import 'router.dart';
import 'routing_graph.dart';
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
    for (final h in hazards) ...[
      if (dangerZoneMeters(h) > 0)
        Avoid(LatLng(h.latitude, h.longitude), dangerZoneMeters(h), source: h.id, core: true),
      // Where smoke, gas, ash or fallout is likely to be by the end.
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
  String get doorLabel => _door == null ? destinationLabel : _doorLabel;

  Router? _router;
  String? _routerRegion;

  /// The saved area the streets are from, when they are, and those of them
  /// that [_router] knows.
  AreaStreets? _area;
  TripStreets? _trip;

  /// Counts what was asked to be read, as only the last one still matters.
  int _asked = 0;
  (LatLng, LatLng)? _readingTrip;

  /// [_trip] has the side roads too: there is no more to be had.
  bool _wide = false;

  LatLng? destination;
  String destinationLabel = '';
  TravelMode mode = TravelMode.walk;

  LatLng? origin;

  /// True when [origin] is the device's position rather than the map centre.
  bool fromMyLocation = false;
  LatLng? _myLocation;

  /// Where the map was centred when directions were asked for. Opening a
  /// place flies the map to it, so "the map centre" afterwards would be the
  /// destination itself; the caller passes the view from before the flight.
  LatLng? _viewCenter;

  RoutePlan? plan;
  String? error;

  /// Something worth knowing that isn't an error, e.g. why the route starts
  /// from the map view instead of the device's position.
  String? notice;
  bool busy = false;

  List<Avoid> _avoid = const [];

  bool get isOpen => destination != null;

  /// Opens directions to [to]. [regionId] keys the cached router, so the
  /// pack is only decoded again after switching maps.
  Future<void> open({
    required LatLng to,
    required String label,
    required String regionId,
    required List<Avoid> avoid,
    LatLng? viewCenter,
    TravelMode? by,
  }) async {
    destination = to;
    _forgetParking();
    if (by != null) mode = by;
    _viewCenter = viewCenter;
    destinationLabel = label;
    _avoid = avoid;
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
    if (destination != to) return;
    if (_router == null && _area == null) {
      busy = false;
      error ??=
          'This map has no streets to find a way on.';
      notifyListeners();
      return;
    }

    // Asked every time: you may have come a long way since the last route.
    _myLocation = await locate();
    if (destination != to) return;
    notice = null;
    final here = _myLocation;
    if (here != null && !_covers(here)) {
      // A real position, but outside this map: starting there can only
      // fail, so start from the map view and say why.
      fromMyLocation = false;
      notice = 'You are outside this map, so the route starts from the map view.';
    } else {
      fromMyLocation = here != null;
    }
    final from = origin = fromMyLocation ? here! : (_viewCenter ?? mapCenter());
    _borders = null;
    final borders = await bordersBetween?.call(from, to);
    if (destination != to) return;
    _borders = borders;
    await _readAndPlan(from, to);
  }

  /// Whether a trip can start at [point]. True when it isn't known.
  bool _covers(LatLng point) => _area?.covers(point) ?? _router?.covers(point) ?? true;

  /// Whether the streets between [from] and [to] are in memory: always, for
  /// a map that has all of them there.
  bool _knows(LatLng? from, LatLng? to) {
    if (_area == null) return true;
    final trip = _trip;
    if (trip == null || from == null || to == null) return false;
    if (mode == TravelMode.train && !trip.changes) return false;
    return trip.hasAllAround(from) && trip.hasAllAround(to);
  }

  /// Reads the streets for a trip from [from] to [to], if they aren't here.
  /// With [ahead] also when they are, as they soon won't be.
  Future<void> _readFor(LatLng from, LatLng to, {bool wide = false, bool ahead = false}) async {
    final area = _area;
    if (area == null || !wide && !ahead && _knows(from, to)) return;
    final mine = ++_asked;
    _readingTrip = (from, to);
    _unreadable = '';
    try {
      final trip = await area.between([
        from,
        if (to != from) to,
      ], limits: wide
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

  /// Plans from [from] to [to] once their streets are here.
  Future<void> _readAndPlan(LatLng from, LatLng to) async {
    await _readFor(from, to);
    if (destination != to || origin != from) return;
    if (_knows(from, to)) return _replan();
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
      (plan == null || plan!.throughHazard);

  Future<void> _lookFurther() async {
    final from = origin, to = destination, by = mode;
    if (from == null || to == null) return;
    busy = true;
    error = null;
    notifyListeners();
    await _readFor(from, to, wide: true);
    if (destination != to || origin != from) return;
    // Another way of travelling was picked meanwhile: that is a new question.
    if (mode != by && !_wide) return;
    _replan();
  }

  /// Guidance has come to [at]. Reads the streets around there before they
  /// are needed: leaving the route has to give a new one at once.
  void follow(LatLng at) {
    final to = destination;
    if (_area == null || to == null || _readingTrip != null) return;
    if (_trip?.hasAllAround(at, spare: 1500) ?? false) return;
    _readFor(at, to, ahead: true);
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
        await _readFor(near, near, ahead: true);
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
    return _covers(here) ? here : null;
  }

  void setMode(TravelMode value) {
    if (mode == value) return;
    mode = value;
    if (value != TravelMode.car) _backToTheDoor();
    _replan();
  }

  /// Leads the drive to [option] instead, or with null to the door again.
  void park(ParkingOption? option) {
    if (!isOpen) return;
    _backToTheDoor();
    if (option != null) {
      _door = destination;
      _doorLabel = destinationLabel;
      parkedAt = option;
      destination = LatLng(option.lot.latitude, option.lot.longitude);
      destinationLabel = 'Parking for $_doorLabel';
    }
    _replan();
  }

  /// The car is parked: from [from] on foot to the place itself. Returns the
  /// plan, or null when there is no way.
  RoutePlan? walkFromParking(LatLng from) {
    mode = TravelMode.walk;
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
    // The place is a parking lot itself.
    if (lots.any((lot) => distance(lot.wayIn, at) < 15)) {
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
        notice = 'This device isn\'t sharing a location, so the route starts from the map view.';
        notifyListeners();
        return;
      }
      if (!_covers(here)) {
        notice = 'You are outside this map, so the route starts from the map view.';
        notifyListeners();
        return;
      }
    }
    fromMyLocation = value;
    final from = origin = value ? _myLocation : (_viewCenter ?? mapCenter()), to = destination;
    if (from != null && to != null && !_knows(from, to)) {
      busy = true;
      notifyListeners();
      return _readAndPlan(from, to);
    }
    _replan();
  }

  /// Guidance left the route: plan again from [from], where the device is
  /// now. Returns the new plan, or null when there is no way from there.
  ///
  /// Null also when the streets there are still being read; the next position
  /// asks again.
  RoutePlan? rerouteFrom(LatLng from) {
    if (!_knows(from, destination)) {
      follow(from);
      return null;
    }
    origin = from;
    _myLocation = from;
    fromMyLocation = true;
    notice = null;
    _replan(further: false);
    if (_worthMore && plan == null) _readFor(from, destination!, wide: true);
    return plan;
  }

  /// New hazard reports arrived: plan again around them.
  void updateAvoid(List<Avoid> avoid) {
    if (!isOpen) return;
    _avoid = avoid;
    _replan();
  }

  void close() {
    destination = null;
    _forgetParking();
    plan = null;
    error = null;
    notice = null;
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
    if (!_knows(from, to)) {
      // Guidance has moved on, and the streets with it. Or they are on their
      // way already.
      if (_readingTrip != (from, to)) _readAndPlan(from, to);
      busy = true;
      notifyListeners();
      return;
    }
    try {
      plan = router!.plan(from, to, mode, avoid: _avoid, borders: _borders, mayCross: mayCross?.call() ?? false);
      error = null;
      if (mode == TravelMode.car && _door == null) _findParking(router, to);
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

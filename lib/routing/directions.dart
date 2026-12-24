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
import 'router.dart';
import 'routing_graph.dart';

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
    required this.mapCenter,
    this.locate = currentLocation,
    this.bordersBetween,
    this.mayCross,
    this.parkingNear,
  });

  /// Loads the routing pack of a region, by the id it was asked for with
  /// (null when it has none).
  final Future<Uint8List?> Function(String regionId) loadPack;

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
    if (_router == null) {
      busy = false;
      error ??=
          'Directions aren\'t available for this map yet. They are built for city maps; '
          'download a city to get them.';
      notifyListeners();
      return;
    }

    // Asked every time: you may have come a long way since the last route.
    _myLocation = await locate();
    if (destination != to) return;
    notice = null;
    final here = _myLocation;
    if (here != null && !_router!.covers(here)) {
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
    _replan();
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
  /// null when it has no directions data.
  Future<RoutingGraph?> streets(String regionId) async {
    try {
      await _ready(regionId);
    } on RoutingFormatException {
      return null; // Said in the panel when a route is asked for.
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
    return _router?.covers(here) == false ? null : here;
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
    final found = <ParkingOption>[];
    for (final lot in parkingNear?.call(at) ?? const <Poi>[]) {
      final from = LatLng(lot.latitude, lot.longitude), straight = distance(from, at);
      // The place is a parking lot itself.
      if (straight < 15) {
        _parking = const [];
        return;
      }
      if (straight > maxParkingWalk || _avoid.any((a) => distance(from, a.center) <= a.radiusMeters)) continue;
      try {
        final walk = router.plan(from, at, TravelMode.walk, borders: _borders);
        final meters = math.max(walk.meters, straight);
        if (meters <= maxParkingWalk && !walk.crossesBorder) found.add((lot: lot, walkMeters: meters));
      } on NoRouteException {
        continue;
      }
    }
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
      if (_router != null && !_router!.covers(here)) {
        notice = 'You are outside this map, so the route starts from the map view.';
        notifyListeners();
        return;
      }
    }
    fromMyLocation = value;
    origin = value ? _myLocation : (_viewCenter ?? mapCenter());
    _replan();
  }

  /// Guidance left the route: plan again from [from], where the device is
  /// now. Returns the new plan, or null when there is no way from there.
  RoutePlan? rerouteFrom(LatLng from) {
    origin = from;
    _myLocation = from;
    fromMyLocation = true;
    notice = null;
    _replan();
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
    notifyListeners();
  }

  void _replan() {
    final router = _router, from = origin, to = destination;
    if (router == null || from == null || to == null) return;
    try {
      plan = router.plan(from, to, mode, avoid: _avoid, borders: _borders, mayCross: mayCross?.call() ?? false);
      error = null;
      if (mode == TravelMode.car && _door == null) _findParking(router, to);
    } on NoRouteException catch (e) {
      plan = null;
      error = e.message;
    }
    busy = false;
    notifyListeners();
  }
}

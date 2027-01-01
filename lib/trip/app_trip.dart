/// The trip, and everything it takes to plan and guide one: the streets, the
/// places, the borders and the hazards to keep out of.
///
/// It belongs to the app, not to the map screen. A car can start a trip while
/// the phone is locked in a pocket and that screen has never been opened, and
/// goes on with it when the screen is closed. The screen shows this trip and
/// steers it, as the car does; what only a screen can say (where its map is
/// looking) it lends through [screen].
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart' show DefaultMaterialLocalizations, TimeOfDay;

import '../borders/border_note.dart' show BorderChoice;
import '../borders/border_watch.dart';
import '../contamination/interpolation.dart';
import '../contamination/sample.dart';
import '../contamination/sample_layer.dart' show sampleAvoidAreas;
import '../favorites/favorites_store.dart';
import '../hazards/hazard.dart';
import '../hazards/hazard_engine.dart' show HazardStatus;
import '../hazards/hazard_filter.dart';
import '../hazards/hazard_details.dart' show Wind;
import '../hazards/hazard_repository.dart';
import '../hazards/report_draft.dart';
import '../hazards/same_event.dart' show metersToNearest, roadDirectionKey;
import '../hazards/wind_service.dart';
import '../location/locator.dart';
import '../map/map_files.dart';
import '../map/open_maps.dart';
import '../map/resilient_tile_provider.dart' show TileArchive;
import '../navigation/closing.dart';
import '../navigation/drive_controller.dart';
import '../navigation/detour.dart';
import '../navigation/other_ways.dart';
import '../navigation/route_track.dart' show HazardAhead, NavState;
import '../net/network_gate.dart';
import '../platform/connection.dart';
import '../parking/parked_car.dart';
import '../placement/address_finder.dart';
import '../placement/business_book.dart' show samePlaceMeters;
import '../placement/search_order.dart';
import '../places/recent_places.dart';
import '../places/saved_places.dart';
import '../pois/nearby.dart';
import '../pois/opening_hours.dart';
import '../pois/poi.dart' show Poi;
import '../pois/poi_index.dart';
import '../regions/region.dart';
import '../regions/region_files.dart' show SidePack;
import '../regions/region_store.dart';
import '../routing/directions.dart';
import '../routing/router.dart';
import '../routing/routing_graph.dart';
import '../routing/trip_stops.dart';
import '../settings/app_settings.dart';
import '../signs/sign_reports.dart';
import '../traffic/road_traffic.dart';
import '../traffic/road_works.dart';
import '../traffic/shared_speeds.dart';
import '../traffic/speed_sharer.dart';
import '../voice/announcer.dart';
import '../weather/weather_service.dart';

/// What the map screen knows and nobody else does, while there is one.
abstract interface class TripScreen {
  /// The middle of its map: where a route starts when the device can't say
  /// where it is.
  LatLng get centre;

  /// The places it has read, also those of maps that aren't on the device.
  List<PlacePack> placesAround(LatLng at);
}

class AppTrip {
  AppTrip({
    required this.regions,
    required this.hazardRepo,
    required this.settings,
    required this.locator,
    this.network,
    this.weather,
    this.saved,
    this.recent,
    this.favorites,
    this.parked,
    this.speeds,
    this.works,
    this.isDrill = false,
  }) {
    drive
      ..hazards = shownHazards
      ..asksAbout = ((hazard) => !hazardRepo.isMine(hazard) && !detours.speaksFor(hazard))
      ..nudgeAtLights = (() => settings.nudgeAtLights)
      ..reroute = _reroute
      ..readTraffic = traffic.on
      ..readSigns = ((track) => track.addSigns(hazardRepo.signs))
      ..onStops = directions.visited
      ..addListener(_onDrive);
    directions.addListener(_onDirections);
    // New or expired reports change what a route should avoid.
    hazardRepo.addListener(_onHazards);
    regions.addListener(_onMaps);
    // Which kinds of report are shown decides what the road is coloured by.
    settings.addListener(traffic.changed);
    // Both follow the drive from its first moment, asked for or not.
    ways;
    detours;
    closings;
    announcer = Announcer(
      drive: drive,
      destination: () => directions.destinationLabel,
      sound: () => settings.driveSound,
    );
  }

  final RegionStore regions;
  final HazardRepository hazardRepo;
  final AppSettings settings;
  final DeviceLocator locator;
  final NetworkGate? network;
  final WeatherAlerts? weather;

  /// Home, work and the like, and starred places: for the car, which can be
  /// running with no screen to ask.
  final SavedPlaces? saved;

  /// Where trips went lately. Those of a drill aren't among them.
  final RecentPlaces? recent;
  final FavoritesStore? favorites;

  /// Made-up trips, of the practice scenarios.
  final bool isDrill;

  /// Where the car was left.
  final ParkedCar? parked;

  /// How fast the roads are, from drivers who share it; null where there is no
  /// sharing, as in a drill.
  final SharedSpeeds? speeds;

  /// Roadworks and closed roads, from the road agencies.
  final RoadWorks? works;

  /// Tells the others of your own drive, if you agreed to that.
  late final SpeedSharer? _sharer = switch (speeds) {
    final speeds? => SpeedSharer(
      drive: drive,
      agreed: () => settings.shareSpeed ?? false,
      tell: (cell, pace) => unawaited(speeds.tell(cell, pace)),
    ),
    null => null,
  };

  /// Whether to ask if you want to share it: once, and only where it works.
  bool get asksToShareSpeed => speeds != null && settings.shareSpeed == null && (network?.online ?? true);

  /// A car is showing the trip.
  bool get inCar => _inCar;
  bool _inCar = false;

  /// The phone was plugged into a car, or taken out of one: where it then
  /// stood is where it is parked. Not when it was moving, as after a loose
  /// cable, nor when that isn't known.
  ///
  /// Done once that is written down: with the phone locked in a pocket, the
  /// app ends together with the car.
  Future<void> carConnected(bool on) async {
    if (on == _inCar) return;
    _inCar = on;
    if (parked == null) return;
    on ? locator.addListener(_onInCar) : locator.removeListener(_onInCar);
    if (on || drive.preview) return;
    final fix = locator.recent(maxAge: const Duration(seconds: 20));
    if (fix == null || fix.approximate || fix.accuracyMeters > 40) return;
    if (fix.speedMps case final speed? when speed < 1.5) await parked?.leftAt(fix.at);
  }

  /// Driven off, also without directions: it isn't where it was left.
  void _onInCar() {
    if (locator.last case final fix? when !fix.approximate && (fix.speedMps ?? 0) > 4) parked?.droveTo(fix.at);
  }

  /// The trip whose parking has been saved.
  int? _parkedTrip;

  /// The last trip followed, and whether it set off from the parked car. One
  /// from anywhere else is in somebody else's.
  int? _followed;
  bool _fromCar = false;

  /// On the road from where it was left, the car isn't there any more. At the
  /// parking that was picked, that is where it is.
  void _followCar({LatLng? at}) {
    if (drive.track?.plan.mode != TravelMode.car) return;
    if (at != null && _followed != drive.trips) {
      _followed = drive.trips;
      _fromCar = parked?.isAt(at) ?? false;
    }
    if (drive.progress?.state != NavState.arrived) {
      if (at != null && _fromCar && (drive.speedMps ?? 0) > 4) parked?.droveTo(at);
      return;
    }
    final spot = directions.parkedAt;
    if (spot == null || _parkedTrip == drive.trips) return;
    _parkedTrip = drive.trips;
    parked?.leftAt(directions.plan?.points.last ?? spot.lot.wayIn);
  }

  /// The map screen, while it is up.
  TripScreen? screen;

  late final DriveController drive = DriveController(locator: locator);

  /// Where the road of the trip is slow.
  late final RoadTraffic traffic = RoadTraffic(hazards: shownHazards, speeds: speeds, works: works);

  /// The other ways there, and the way round what is on this one.
  late final OtherWays ways = OtherWays(drive: drive, find: directions.waysFrom);
  late final DetourWatch detours = DetourWatch(
    drive: drive,
    hazards: () => allHazards().where(isConfirmed),
    everyHazard: allHazards,
    areasOf: (hazard) => avoidAreas([hazard]),
    around: (from, heading, hazard) => directions.around(from, heading, hazard.id),
    take: takeWay,
    onOffer: (offer) => announcer.offer(offer),
  );

  /// Whether what the trip goes to is open by then. Not in a drill: those are
  /// about getting away.
  late final ClosingWatch closings = ClosingWatch(
    drive: drive,
    directions: directions,
    hoursOf: isDrill ? (_, _) async => null : hoursOf,
    trackOf: traffic.planned,
    end: end,
    // One question at a time.
    canAsk: () => detours.offer == null,
    onAsk: (question) => announcer.closed(question.closed, clock),
  );

  /// When the place called [name] at [at] is open, if that is known. Never for
  /// a hospital, a shelter or a hotel: the map may have the hours of its office
  /// or its desk, and "closed" would keep somebody away who needs it.
  Future<OpeningHours?> hoursOf(LatLng at, String name) async {
    final region = mapFor(at);
    if (region == null) return null;
    if (screen == null) await readPlacesOf(region);
    for (final pack in _placesAround(at)) {
      for (final hit in pack.index.nearest(at.latitude, at.longitude, limit: 12, where: (poi) => poi.title == name)) {
        if (hit.meters > 400) break;
        // Its door may be far from its middle.
        final door = hit.poi.wayIn;
        if (hit.meters > samePlaceMeters && const Distance().distance(door, at) > samePlaceMeters) continue;
        if (hit.poi.hasNoHours) return null;
        if (OpeningHours.parse(hit.poi.hours) case final hours?) return hours;
      }
    }
    return OpeningHours.parse(await finder.hoursOf(at, name, map: region));
  }

  /// Says the directions out loud, on the phone or through the car.
  late final Announcer announcer;

  late final Directions directions = _newDirections(
    // At home you have a place for the car.
    parksFirst: (to) => !isDrill && settings.parkFirst && saved?.home?.at != to,
    parkingNear: (at) {
      final lots = {
        for (final pack in _placesAround(at))
          for (final hit in pack.index.parking.near(
            at.latitude,
            at.longitude,
            limit: 8,
            meters: Directions.maxParkingWalk,
          ))
            hit.poi.id: hit,
      };
      return (lots.values.toList()..sort((a, b) => a.meters.compareTo(b.meters))).take(8).map((hit) => hit.poi);
    },
    // Start from the dot on the map when there is a fresh one; otherwise try
    // GPS quietly (no sheet: the panel falls back to the map's middle).
    locate: () async {
      if (locator.recent() case final fix?) return fix.at;
      return switch (await locator.gps()) {
        Located(:final fix) => fix.at,
        LocateFailed() => null,
      };
    },
  );

  Directions _newDirections({
    required Future<LatLng?> Function() locate,
    Iterable<Poi> Function(LatLng at)? parkingNear,
    bool Function(LatLng to)? parksFirst,
  }) =>
      Directions(
        loadPack: (key) async {
          final region = _byKey(key);
          return region == null ? null : regions.sidePack(region, SidePack.routing);
        },
        areaStreets: (key) async {
          final region = _byKey(key);
          return region == null ? null : regions.streetsOf(region);
        },
        mapCenter: () => _somewhere,
        // Far enough to the sides for a road that goes around.
        bordersBetween: (from, to) {
          final away = const Distance().distance(from, to);
          return borders.around(LatLng((from.latitude + to.latitude) / 2, (from.longitude + to.longitude) / 2), away);
        },
        mayCross: () => mayCross,
        locate: locate,
        parkingNear: parkingNear,
        parksFirst: parksFirst,
        keepsOff: () => settings.keepOff,
      );

  void dispose() {
    locator.removeListener(_onInCar);
    hazardRepo.removeListener(_onHazards);
    regions.removeListener(_onMaps);
    settings.removeListener(traffic.changed);
    traffic.dispose();
    ways.dispose();
    detours.dispose();
    closings.dispose();
    announcer.dispose();
    drive.dispose();
    directions.dispose();
  }

  /// A trip that is being set up goes on with the new streets of its map. One
  /// under way keeps those it has: a drive isn't the time to read a city again.
  void _onMaps() {
    if (routeMap case final map? when directions.isOpen && !drive.active) {
      unawaited(directions.readAgain(regions.dataKey(map)));
    }
  }

  Region? _byKey(String key) => regions.everyMap.where((r) => regions.dataKey(r) == key).firstOrNull;

  // ---- Where you are ---------------------------------------------------------

  /// Where you are, when that is known well enough to answer for. A rough
  /// position could be on the wrong side of a cloud's edge.
  LatLng? get me {
    final fix = locator.recent(maxAge: const Duration(minutes: 10));
    return fix == null || fix.accuracyMeters > 1000 ? null : fix.at;
  }

  LatLng get _somewhere =>
      screen?.centre ?? locator.last?.at ?? regions.activeRegion?.center ?? const LatLng(45.42, -75.69);

  /// Where the car's answer is about, and whether that is where you are.
  ({LatLng at, bool here}) get place => switch (me) {
    final at? => (at: at, here: true),
    null => (at: _somewhere, here: false),
  };

  /// Where you are, asked for afresh if the last position is old. Null when
  /// there is none, or it is off [map] (or the active one).
  Future<LatLng?> whereYouAre([Region? map]) async {
    final region = map ?? regions.activeRegion;
    return region == null ? null : directions.whereYouAre(regions.dataKey(region));
  }

  // ---- Maps ------------------------------------------------------------------

  /// Maps on this device whose basemap can be drawn.
  List<Region> get downloaded => [
    for (final r in regions.deviceRegions)
      if (regions.stateOf(r).phase case RegionPhase.ready || RegionPhase.updating) r,
  ];

  /// The smallest downloaded region containing [point]: in Ottawa, inside
  /// Ontario, that's Ottawa. [streets]: only those to find a way on.
  Region? downloadedAt(LatLng point, {bool streets = false}) {
    Region? best;
    for (final r in downloaded) {
      if (streets && !regions.streetsHere(r)) continue;
      if (r.contains(point.latitude, point.longitude) && (best == null || r.approxBytes < best.approxBytes)) best = r;
    }
    return best;
  }

  /// The map on this device to find a way with at [point]: the active one if
  /// it reaches there, or another downloaded one. Roads run on a little past
  /// the edge of a map, and so may you.
  ///
  /// One without streets only when there is no other: a province or a saved
  /// area must not hide the city map below it.
  Region? mapFor(LatLng point) {
    final active = regions.activeRegion;
    final here = active != null && active.contains(point.latitude, point.longitude);
    if (here && regions.streetsHere(active)) return active;
    final close = active != null && metersFrom(active, point) <= 2000;
    return downloadedAt(point, streets: true) ??
        (close && regions.streetsHere(active) ? active : null) ??
        (here ? active : downloadedAt(point)) ??
        (close ? active : null);
  }

  /// The map the last directions were asked for on.
  Region? routeMap;

  /// Whether that map had its streets then. They can come while you look at it.
  bool routeMapHadStreets = false;

  /// The map the car works with: the trip's while there is one, because its
  /// roads are the ones in memory, and otherwise the one you are on.
  Region? get carMap {
    if (directions.isOpen && routeMap != null) return routeMap;
    final here = me;
    return (here == null ? null : mapFor(here)) ?? regions.activeRegion;
  }

  /// The streets of the car's map around you.
  Future<RoutingGraph?> streets() async {
    final region = carMap;
    return region == null ? null : directions.streets(regions.dataKey(region), near: place.at);
  }

  /// The streets around [at], wherever on this device's maps that is. Those of
  /// an open trip stay in memory: another map is read beside them.
  Future<RoutingGraph?> streetsAt(LatLng at) async {
    final region = mapFor(at);
    if (region == null) return null;
    final elsewhere = directions.isOpen && routeMap != null && routeMap != region;
    final reader = elsewhere ? _newDirections(locate: () async => null) : directions;
    final graph = await reader.streets(regions.dataKey(region), near: at);
    if (elsewhere) reader.dispose();
    return graph;
  }

  /// Adds the traffic lights and stop signs that the map lacks.
  late final SignReports signReports = SignReports(repo: hazardRepo, streets: streetsAt);

  MapFiles _files = MapFiles.none;
  String? _filesOf;

  /// The basemaps on this device, listed again only when one has come, gone
  /// or changed.
  Future<MapFiles> _mapFiles() async {
    final key = downloaded.map(regions.dataKey).join(',');
    if (key != _filesOf) {
      final files = await regions.mapFiles();
      _files = files;
      _filesOf = key;
    }
    return _files;
  }

  /// Online, with the setting on and a planet build to stream from.
  bool get _streaming => (network?.online ?? true) && settings.streamWorld && regions.streamUrl != null;

  Future<TileArchive>? _open;
  (MapFiles, String?)? _openOf;

  /// The basemap to read borders from: the downloaded maps, and online the
  /// streamed world where there is none.
  Future<TileArchive?> anyBasemap() async {
    final files = await _mapFiles();
    final planet = _streaming ? regions.streamUrl : null;
    if (files.isEmpty && planet == null) return null;
    if (_openOf != (files, planet)) {
      _openOf = (files, planet);
      _open = openMaps(files, remote: planet);
    }
    return _open;
  }

  Future<TileArchive?>? _carOpen;
  MapFiles? _carOpenOf;

  /// The downloaded basemaps for the car's map, opened when a car first
  /// needs them, and again when they change. Null when one can't be read:
  /// the car's map then has no water.
  Future<TileArchive?> basemapForCar() async {
    final files = await _mapFiles();
    if (files.isEmpty) return null;
    if (!identical(files, _carOpenOf)) {
      _carOpenOf = files;
      _carOpen = openMaps(files).then<TileArchive?>((archive) => archive, onError: (_) => null);
    }
    return _carOpen;
  }

  // ---- Borders (see lib/borders/) ---------------------------------------------

  late final BorderWatch borders = BorderWatch(anyBasemap);

  bool get mayCross => settings.borders == BorderChoice.cross;

  // ---- Places ------------------------------------------------------------------

  /// The places of the maps last asked for, newest first. The store hands the
  /// screen the same ones, so they are in memory once.
  final List<({Region region, String key, PoiIndex index})> _places = [];
  static const _keptPlaces = 3;

  /// The places of [map] if they have been read, or null.
  PoiIndex? placesOf(Region? map) {
    if (map == null) return null;
    final key = regions.dataKey(map);
    return _places.where((p) => p.key == key).firstOrNull?.index;
  }

  Future<PoiIndex> readPlacesOf(Region map) async {
    if (placesOf(map) case final places?) return places;
    final key = regions.dataKey(map), index = await regions.placesOf(map);
    if (index == null) return PoiIndex.empty;
    if (placesOf(map) == null) {
      _places.insert(0, (region: map, key: key, index: index));
      if (_places.length > _keptPlaces) _places.removeLast();
    }
    return index;
  }

  List<PlacePack> _placesAround(LatLng at) => [
    ...?screen?.placesAround(at),
    ...packsNear([for (final p in _places) (region: p.region, index: p.index)], at),
  ];

  // ---- Hazards -----------------------------------------------------------------

  /// Every live hazard, whatever categories the map is filtered to: a filter
  /// tidies the map, and must never make anything say "all clear".
  List<Hazard> allHazards() {
    final showUnverified = settings.showUnverifiedHazards;
    return [
      for (final h in hazardRepo.hazards)
        if (hazardRepo.shows(h, showUnverified: showUnverified)) h,
    ];
  }

  /// Those the filter leaves in.
  List<Hazard> shownHazards() => [
    for (final h in allHazards())
      if (passesFilter(h, settings.hazardCategories, mine: hazardRepo.isMine(h))) h,
  ];

  bool isConfirmed(Hazard h) => h.official || hazardRepo.assess(h).status == HazardStatus.verified;

  /// Those hazards, as areas a route should avoid.
  List<Avoid> avoidNow() {
    final samples = hazardRepo.liveSamples;
    return [
      ...avoidAreas(allHazards()),
      // Very high and dangerous ground from soil readings, too.
      ...sampleAvoidAreas(samples, zonesFor(samples)),
    ];
  }

  /// Estimated zones, recomputed only when the readings change: the grid
  /// is cheap, but not cheap enough for every frame of a pan.
  List<EstimatedZone> zonesFor(List<Sample> samples) {
    final key = [for (final s in samples) '${s.id}:${s.value}'].join('|');
    if (key != _zonesKey) {
      _zonesKey = key;
      _zones = estimateZones(samples);
    }
    return _zones;
  }

  String? _zonesKey;
  List<EstimatedZone> _zones = const [];

  void _onHazards() {
    traffic.changed();
    drive.signsChanged();
    if (!drive.active) return directions.updateAvoid(avoidNow());
    // While guiding, the road isn't swapped under you: a way round what is on
    // it is offered, and the next plan knows of it.
    directions.learn(avoidNow());
    detours.look();
  }

  /// Reports [type] at [at], where you are or just were. A cloud goes with
  /// the wind if that can be had quickly: without it, it says half as much.
  Future<Hazard?> reportHere(HazardType type, LatLng at) async {
    Wind? wind;
    if (type.spreadsWithWind && settings.fetchWind && (network?.online ?? true)) {
      wind = await windFor(network, at, null).timeout(const Duration(seconds: 3), onTimeout: () => null);
    }
    final draft = ReportDraft(at: at, type: type, wind: wind);
    final reported = await draft.submit(hazardRepo, from: at, road: roadAt(type, at));
    draft.dispose();
    return reported;
  }

  /// What goes with a report of [type] at [at] about the road there: which
  /// way it leads, if you are driving on a one-way road, as each half of a
  /// divided highway is. It tells apart what is on the one from what is on the
  /// other. A jam has a side on any road.
  Map<String, Object?> roadAt(HazardType type, LatLng at) {
    final track = drive.track, progress = drive.progress;
    if (!type.isTraffic && type != HazardType.police && type != HazardType.roadBlocked) return const {};
    if (!drive.active || drive.preview || track == null || progress?.state != NavState.guiding) return const {};
    // Where it was seen, and by now you are some way past it.
    final back = const Distance().distance(at, progress!.at);
    if (back > 1000) return const {};
    final there = math.max(0.0, progress.alongMeters - back);
    final way = type == HazardType.trafficJam ? track.bearingAt(there) : track.oneWayAt(there);
    return {if (way != null) roadDirectionKey: (way / 10).round() * 10 % 360};
  }

  // ---- Ways nobody takes yet -----------------------------------------------------

  /// Works out ways beside the trip that is open, and leaves that alone.
  WayFinder wayFinder() => WayFinder._(this);

  // ---- The trip ------------------------------------------------------------------

  /// How many times directions were asked for.
  int _asked = 0;

  /// Whether there is internet; for tests to say.
  Future<bool> Function() hasInternet = Connection.hasInternet;

  /// Plans the way to [to]. False when no map on this device reaches there.
  /// Without [by] it is the way of the settings.
  Future<bool> openDirections(LatLng to, String label, {LatLng? viewCenter, TravelMode? by}) async {
    final region = mapFor(to);
    if (region == null) return false;
    final asked = ++_asked;
    String? why;
    // A drill goes on as you chose in it.
    if (isDrill) by ??= directions.mode;
    if (by == null) {
      final usual = settings.usualWay;
      final online = usual.mode != null || (network?.online ?? !settings.offlineMode) && await hasInternet();
      // Another place was picked while the device looked at its connection.
      if (asked != _asked) return true;
      by = usual.when(online: online);
      if (!online) why = 'There is no internet, so this starts on foot. Settings can change that.';
    }
    // A screen has read the places around already; without one, parking near
    // the destination is only known once they are.
    if (screen == null) await readPlacesOf(region);
    routeMap = region;
    routeMapHadStreets = regions.streetsHere(region);
    await directions.open(
      to: to,
      label: label,
      // The data key, not the id: after an update the new routing pack loads.
      regionId: regions.dataKey(region),
      avoid: avoidNow(),
      viewCenter: viewCenter,
      by: by,
      why: why,
    );
    return true;
  }

  /// Finds streets and addresses, for the phone and the car.
  late final AddressFinder finder = AddressFinder(
    regions: regions,
    network: network,
    borders: borders,
    ownCountryFirst: () => settings.searchOrder == SearchOrder.myCountry,
  );

  /// Where you are on a trip that is under way, for real.
  LatLng? get _onTheRoad => drive.active && !drive.preview ? drive.progress?.at ?? me : null;

  /// The trip was changed on the road: guidance takes the new one as soon as
  /// it has been worked out.
  bool _changing = false;

  /// Also calls at [stop]. With no trip yet, goes there. False when there is
  /// no way to it on this map; the trip is then as it was.
  Future<bool> addStop(TripStop stop) async {
    if (!directions.isOpen) return openDirections(stop.at, stop.label);
    if (!directions.covers(stop.at)) return false;
    return _change(() => directions.addStop(stop, from: _onTheRoad));
  }

  /// Goes to [places], in that order.
  Future<bool> setPlaces(List<TripStop> places) =>
      _change(() => directions.setPlaces(places, from: _onTheRoad));

  /// The next stop isn't needed after all.
  Future<bool> skipStop() => setPlaces(directions.places.sublist(1));

  Future<bool> findQuickestOrder({bool keepLast = true}) =>
      _change(() => directions.findQuickestOrder(keepLast: keepLast, here: _onTheRoad));

  Future<bool> _change(Future<void> Function() change) async {
    final before = directions.places;
    _changing = _onTheRoad != null;
    await change();
    final asked = directions.question;
    await _worked();
    // Somewhere else was asked for in the meantime.
    if (asked != directions.question) return true;
    _changing = false;
    if (directions.plan != null || !directions.isOpen) return true;
    // Nobody is left without a route for having asked for one stop more.
    if (before.isNotEmpty) await directions.setPlaces(before, from: _onTheRoad);
    return false;
  }

  /// Once the directions have come to an answer, looking further included.
  Future<void> _worked() {
    if (!directions.busy) return Future.value();
    final done = Completer<void>();
    void look() {
      if (directions.busy) return;
      directions.removeListener(look);
      done.complete();
    }

    directions.addListener(look);
    return done.future;
  }

  /// How much faster than planned a preview plays: a walk would be dull in
  /// real time, a drive dizzying at ten times.
  static double _previewSpeedUp(TravelMode mode) => switch (mode) {
    TravelMode.walk => 10,
    TravelMode.bike => 6,
    TravelMode.car => 4,
    TravelMode.train => 6,
  };

  /// Go (live, from the device) or Preview (played back along the route). Asks
  /// first when the place will be closed, unless [toDoor]: that is the last
  /// bit on foot of a trip that has been asked about.
  void start(DriveSource source, {bool toDoor = false}) {
    void go() {
      final plan = directions.plan;
      if (source == DriveSource.device) directions.settleParking();
      if (plan == null) return;
      // The last bit on foot goes to a place that is in the list already.
      if (source == DriveSource.device && !toDoor) _remember();
      drive.start(plan, source: source, speedUp: _previewSpeedUp(plan.mode));
    }

    source == DriveSource.preview || toDoor ? go() : closings.setOff(go);
  }

  void _remember() {
    if (!isDrill) recent?.remember(directions.placesMeant);
  }

  /// Goes over to [plan], a way from the road you are on to the same places.
  void takeWay(RoutePlan plan) {
    if (!drive.active) return;
    directions.take(plan);
    drive.change(plan);
  }

  /// Off the route. Whoever turned into one of the other ways has chosen it.
  RoutePlan? _reroute(LatLng at) {
    final way = ways.under(at);
    if (way == null) return directions.rerouteFrom(at);
    directions.take(way.plan);
    return way.plan;
  }

  void end() {
    if (!drive.active) return;
    final here = _onTheRoad, plan = directions.plan, arrived = drive.progress?.state == NavState.arrived;
    drive.stop();
    // Some of it is behind you: the way shown from here on is the rest.
    if (here != null && !arrived && plan != null && plan.stops.length != directions.stops.length) {
      directions.rerouteFrom(here);
    }
  }

  /// "Still there?" answered: a vote like any other, from where you are.
  void answer(HazardAhead alert, VoteKind? kind) {
    drive.answered(alert.hazard);
    if (kind == null) return;
    final here = drive.progress?.at, hazard = alert.hazard;
    hazardRepo.vote(
      hazard.id,
      kind,
      distanceMeters: here == null
          ? null
          : metersToNearest(hazard, here.latitude, here.longitude),
    );
  }

  void _onDirections() {
    // Directions closed under a running trip: the trip ends too.
    if (!directions.isOpen && drive.active) end();
    // Its map may have been updated while the way was being worked out.
    _onMaps();
    if (_changing && !directions.busy) {
      if (directions.plan case final plan?) {
        _changing = false;
        _remember();
        drive.change(plan);
      }
    }
  }

  void _onDrive() {
    _sharer?.update();
    // A preview goes along the route, and never off it.
    if (!drive.active || drive.preview) return;
    if (drive.progress?.at case final at?) directions.follow(at);
    _followCar(at: drive.progress?.at);
  }

  /// "3:45 PM", or "15:45" on a device set to that. For the car, which can
  /// ask when there is no screen to take it from.
  static String clock(DateTime time) => const DefaultMaterialLocalizations().formatTimeOfDay(
    TimeOfDay.fromDateTime(time.toLocal()),
    alwaysUse24HourFormat: PlatformDispatcher.instance.alwaysUse24HourFormat,
  );
}

/// Works out ways that nobody has asked to take: how long it is to an
/// appointment, say. It keeps the streets it has read until it is closed.
class WayFinder {
  WayFinder._(this._trip);

  final AppTrip _trip;
  LatLng? _from;
  late final Directions _directions = _trip._newDirections(locate: () async => _from);
  bool _used = false;

  /// The way from [from] to [to] around the hazards there are now, or null
  /// when there is none, or no map here has both ends.
  Future<RoutePlan?> way(LatLng from, LatLng to, TravelMode by) async {
    bool has(Region map, LatLng at) => map.contains(at.latitude, at.longitude);
    final maps = [
      for (final map in _trip.downloaded)
        if (_trip.regions.streetsHere(map) && has(map, from) && has(map, to)) map,
    ]..sort((a, b) => a.approxBytes.compareTo(b.approxBytes));
    if (maps.isEmpty) return null;
    _from = from;
    _used = true;
    await _directions.open(
      to: to,
      label: '',
      regionId: _trip.regions.dataKey(maps.first),
      avoid: _trip.avoidNow(),
      by: by,
    );
    // Around a hazard it may have to read more streets first.
    if (_directions.busy) {
      final done = Completer<void>();
      void check() {
        if (!_directions.busy && !done.isCompleted) done.complete();
      }

      _directions.addListener(check);
      await done.future;
      _directions.removeListener(check);
    }
    return _directions.fromMyLocation ? _directions.plan : null;
  }

  void close() {
    if (_used) _directions.dispose();
  }
}

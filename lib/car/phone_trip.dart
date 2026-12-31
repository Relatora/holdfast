/// The phone's own trip, as the car sees and steers it.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../hazards/hazard.dart';
import '../borders/border_watch.dart';
import '../borders/border_side.dart';
import '../location/locator.dart';
import '../map/resilient_tile_provider.dart' show TileArchive;
import '../home/home_deck.dart' show compassTo, reachableFirst, wayOutFrom;
import '../navigation/closing.dart';
import '../navigation/detour.dart';
import '../navigation/drive_answer.dart';
import '../navigation/drive_controller.dart';
import '../navigation/other_ways.dart';
import '../navigation/route_track.dart';
import '../outlook/outlook.dart';
import '../outlook/outlook_text.dart' show Statement;
import '../pois/poi.dart';
import '../places/saved_places.dart' show PlaceKind;
import '../pois/poi_index.dart';
import '../routing/directions.dart';
import '../routing/router.dart';
import '../routing/routing_graph.dart';
import '../routing/trip_stops.dart';
import '../signs/sign_reports.dart';
import '../theme/app_theme_mode.dart';
import '../traffic/road_traffic.dart';
import '../vehicle/vehicle.dart';
import '../voice/cues.dart' show DriveSound;
import '../trip/app_trip.dart';
import '../weather/weather_alert.dart';
import 'car_frame.dart';
import 'car_link.dart';
import 'car_places.dart';
import 'car_reports.dart';
import 'car_text.dart';
import 'car_theme.dart';
import 'car_voice.dart';
import 'standing.dart';

/// Answers the car from the map screen's trip. What is pressed in the car
/// goes through the same functions as the phone's own buttons, handed in
/// here, so a trip started in one is the trip in the other.
class PhoneTrip implements CarHost {
  PhoneTrip({
    required this.drive,
    required this.directions,
    required Listenable hazardChanges,
    required this.hazards,
    required this.isConfirmed,
    required this.pois,
    required this.place,
    required this.locate,
    required this.clock,
    required this.nightVision,
    required this.loadStreets,
    required this.loadBasemap,
    required this.borders,
    required this.mayCross,
    required this.openDirections,
    required this.addTo,
    required this.setPlaces,
    required this.findQuickestOrder,
    CarPlaces? list,
    required this.startDrive,
    required this.endDrive,
    required this.vote,
    this.weather = _noWeather,
    this.hasMap = _always,
    this.look = _usual,
    this.pickLook,
    Listenable? settings,
    this.vehicle = _car,
    this.driveSound = _spoken,
    this.setDriveSound,
    this.onCar,
    this.readPlaces = _nothing,
    void Function(String)? say,
    this.reports,
    this.ways,
    this.detours,
    this.closings,
    this.traffic,
  }) : changes = Listenable.merge([drive, directions, drive.locator, hazardChanges, ways, detours, closings, traffic, settings]),
       list = list ?? CarPlaces(pois: pois),
       _say = say ?? _silent;

  /// The car's view of the app's trip.
  factory PhoneTrip.of(AppTrip trip) => PhoneTrip(
    drive: trip.drive,
    directions: trip.directions,
    hazardChanges: Listenable.merge([trip.hazardRepo, trip.weather, trip.regions, trip.settings]),
    hazards: trip.allHazards,
    weather: (at) {
      // Nobody else asks while the phone's own screen is closed.
      trip.weather?.want(at);
      // So that the fires near the car get their wind first.
      trip.hazardRepo.lookingAt?.call(at);
      return trip.weather?.at(at) ?? const [];
    },
    isConfirmed: trip.isConfirmed,
    pois: () => trip.placesOf(trip.carMap) ?? PoiIndex.empty,
    place: () => trip.place,
    locate: () async {
      final map = trip.carMap;
      if (map != null) await trip.readPlacesOf(map);
      return trip.whereYouAre(map);
    },
    clock: AppTrip.clock,
    nightVision: () => trip.settings.themeMode == AppThemeMode.nightVision,
    loadStreets: trip.streets,
    loadBasemap: trip.basemapForCar,
    borders: trip.borders,
    mayCross: () => trip.mayCross,
    openDirections: (stop) => trip.openDirections(stop.at, stop.label, by: TravelMode.car),
    addTo: trip.addStop,
    setPlaces: trip.setPlaces,
    findQuickestOrder: trip.findQuickestOrder,
    list: CarPlaces(
      pois: () => trip.placesOf(trip.carMap) ?? PoiIndex.empty,
      saved: trip.saved,
      recent: trip.recent,
      favorites: trip.favorites,
      finder: trip.finder,
      map: () => trip.carMap,
    ),
    driveSound: () => trip.settings.driveSound,
    setDriveSound: (how) {
      trip.settings.driveSound = how;
      trip.announcer.sample();
    },
    startDrive: trip.start,
    endDrive: trip.end,
    ways: trip.ways,
    detours: trip.detours,
    closings: trip.closings,
    traffic: trip.traffic,
    vote: trip.answer,
    hasMap: () => trip.carMap != null,
    look: () => (trip.settings.carTheme, trip.settings.carLight),
    pickLook: (theme, light) {
      if (theme != null) trip.settings.carTheme = theme;
      if (light != null) trip.settings.carLight = light;
    },
    // What is picked on the phone shows in the car at once.
    settings: trip.settings,
    vehicle: () => (trip.settings.vehicle, trip.settings.vehicleColor),
    onCar: trip.carConnected,
    reports: CarReports(
      file: trip.reportHere,
      takeBack: trip.hazardRepo.takeBack,
      mine: () => trip.hazardRepo.myLiveReports.where(trip.hazardRepo.canTakeBack),
      order: () => trip.settings.drivingReportOrder,
      signs: trip.signReports,
      road: () => switch ((trip.drive.track, trip.drive.progress)) {
        // Nobody is on the road of a preview.
        (final track?, final progress?) when progress.state == NavState.guiding && !trip.drive.preview => (
          track: track,
          along: progress.alongMeters,
        ),
        _ => null,
      },
    ),
    say: (words) => trip.announcer.speaker.say(words).ignore(),
    readPlaces: () async {
      if (trip.carMap case final map?) await trip.readPlacesOf(map);
    },
  );

  /// Where the road of the trip is slow.
  final RoadTraffic? traffic;

  final DriveController drive;
  final Directions directions;
  final OtherWays? ways;
  final DetourWatch? detours;
  final ClosingWatch? closings;
  final List<Hazard> Function() hazards;

  /// Whether there is a map on the device to work with.
  final bool Function() hasMap;
  static bool _always() => true;
  static DriveSound _spoken() => DriveSound.voice;

  /// The colours of the car's map, as picked here or there.
  final (CarTheme, CarLight) Function() look;
  static (CarTheme, CarLight) _usual() => (CarTheme.sunny, CarLight.car);
  final void Function(CarTheme?, CarLight?)? pickLook;

  /// What you drive, as picked on the phone.
  final (Vehicle, VehicleColor) Function() vehicle;
  static (Vehicle, VehicleColor) _car() => (Vehicle.car, VehicleColor.amber);

  /// A car has come, or gone.
  final Future<void> Function(bool on)? onCar;

  /// Makes sure [pois] has what is on the map: with the phone's screen closed
  /// nobody else may have asked for it.
  final Future<void> Function() readPlaces;
  static Future<void> _nothing() async {}
  final CarReports? reports;

  /// Says something out loud, whether or not directions are.
  final void Function(String) _say;
  static void _silent(String _) {}
  final bool Function(Hazard) isConfirmed;

  /// The official weather alerts at a place.
  final List<WeatherAlert> Function(LatLng) weather;
  static List<WeatherAlert> _noWeather(LatLng _) => const [];
  final PoiIndex Function() pois;

  /// Where the answer is about, and whether that is where you are.
  final ({LatLng at, bool here}) Function() place;

  /// Where you are, asked for afresh if [place] doesn't know; null when it
  /// can't be told, or is off the map.
  final Future<LatLng?> Function() locate;
  final String Function(DateTime) clock;
  final bool Function() nightVision;
  final Future<RoutingGraph?> Function() loadStreets;
  final Future<TileArchive?> Function() loadBasemap;

  /// Which side of a border places are on, and whether Settings says that
  /// it doesn't matter. A car's screen is no place to be asked: what is
  /// across comes last in the list, and says so.
  final BorderWatch borders;
  final bool Function() mayCross;

  /// Works out the way to a place; false when none of the maps reaches it.
  final Future<bool> Function(TripStop) openDirections;

  /// Changes to a trip; false when there is no way, and the trip as it was.
  final Future<bool> Function(TripStop) addTo;
  final Future<bool> Function(List<TripStop>) setPlaces;
  final Future<bool> Function() findQuickestOrder;

  /// What the car's lists are filled from.
  final CarPlaces list;

  final DriveSound Function() driveSound;
  final void Function(DriveSound)? setDriveSound;
  final void Function(DriveSource) startDrive;
  final void Function() endDrive;
  final void Function(HazardAhead, VoteKind?) vote;

  @override
  final Listenable changes;

  /// Follows you for as long as a car is connected. The phone is often
  /// locked by the time you press Go in the car, and Android won't let an
  /// app start following you from there; one that already does may go on.
  StreamSubscription<Fix>? _watch;
  final _standing = Standing();

  @override
  Future<void> connected(bool on) async {
    _connected = on;
    final kept = onCar?.call(on);
    if (on) {
      _follow();
    } else {
      // It may still be finding out that it is not allowed to.
      _watch?.cancel().ignore();
      _watch = null;
    }
    await kept;
  }

  bool _connected = false;
  DateTime? _tried;

  /// Allowed only now, or switched on only now: tries again every so often.
  void _keepFollowing() {
    if (!_connected || _watch != null) return;
    if (_tried case final last? when DateTime.now().difference(last) < const Duration(seconds: 10)) return;
    _follow();
  }

  void _follow() {
    _tried = DateTime.now();
    _watch ??= drive.locator
        .follow(ask: false)
        .listen(_standing.saw, onError: (_) => _watch = null, onDone: () => _watch = null, cancelOnError: true);
  }

  DateTime? _tripFrom;

  /// Guiding, but no position has come for a while: a still picture would
  /// look like a car standing still.
  bool _lost(DateTime now) {
    if (!drive.active) _tripFrom = null;
    if (!drive.active || drive.preview) return false;
    if (drive.problem != null) return true;
    final from = _tripFrom ??= now, last = drive.locator.last?.time;
    return now.difference(last != null && last.isAfter(from) ? last : from) > const Duration(seconds: 15);
  }

  RoadCheck? _road;
  String? _roadKey;

  /// Checking a road against every cloud takes a moment: once a minute, or
  /// when either changes.
  RoadCheck _roadFor(RouteTrack track, List<Hazard> hazards, DateTime now) {
    final key = [for (final h in hazards) h.id, now.millisecondsSinceEpoch ~/ Duration.millisecondsPerMinute].join('|');
    if (_road == null || !identical(_road!.track, track) || key != _roadKey) {
      _road = RoadCheck(track, hazards, now: now);
      _roadKey = key;
    }
    return _road!;
  }

  @override
  CarScene scene() {
    _keepFollowing();
    final all = hazards();
    final (:at, :here) = place();
    final track = drive.track, progress = drive.progress, now = drive.now;
    final planned = track == null ? _planned() : null;
    if (!drive.preview) traffic?.on(track);
    final Statement says;
    if (_lost(now)) {
      says = lostForCar;
    } else if (track != null && progress != null) {
      final preview = this.drive.preview;
      final road = _roadFor(track, all, now), arrived = progress.state == NavState.arrived;
      final drive = describeDrive(
        road,
        along: progress.alongMeters,
        now: now,
        destination: directions.destinationLabel,
        arrived: arrived,
        clock: clock,
        distance: formatDistance,
        traffic: preview ? null : trafficAhead(track.traffic, progress.alongMeters),
      );
      says = arrived
          ? arrivedForCar(directions.destinationLabel, clearOf: clearAtTheEnd(road), state: drive.state)
          // On the road only what says to take shelter takes its place.
          : preview
          ? drive
          : withWeatherForCar(drive, here ? shelterNow(weather(at), now) : null, now: now, clock: clock);
    } else if (here) {
      says = withWeatherForCar(
        describeForCar(outlookFor(at, all, now: now, confirmed: isConfirmed), clock: clock),
        leadingAlert(weather(at), now),
        now: now,
        clock: clock,
      );
    } else {
      says = hasMap() ? findingForCar : noMapForCar;
    }
    final (chosen, paint) = vehicle();
    return CarScene(
      at: at,
      known: here,
      says: says,
      hazards: all,
      now: now,
      unconfirmed: {
        for (final h in all)
          if (!isConfirmed(h)) h.id,
      },
      mine: {for (final h in reports?.mine() ?? const <Hazard>[]) h.id},
      stopped: (track == null || progress?.state == NavState.arrived) && _standing.still(now),
      track: track,
      planned: planned,
      progress: progress,
      speedMps: drive.speedMps,
      over: drive.overLimit,
      sign: drive.signAhead,
      // A preview passes hazards nobody is near: no votes from it.
      alert: drive.preview ? null : drive.alert,
      detour: detours?.offer,
      closing: closings?.question,
      clock: clock,
      // One thing at a time.
      ways: detours?.offer == null ? ways?.ways ?? const [] : [detours!.offer!.way],
      destination: directions.destinationLabel,
      preview: drive.preview,
      nightVision: nightVision(),
      theme: look().$1,
      light: look().$2,
      vehicle: Vehicle.on(track?.kindAt(progress?.alongMeters ?? 0) ?? LegKind.car, chosen),
      paint: paint,
      trip: _trip(track, progress, now),
    );
  }

  RouteTrack? _plan;

  /// The way that has been worked out, as a line for the car's map.
  RouteTrack? _planned() {
    final plan = directions.plan;
    if (plan == null) return _plan = null;
    final track = traffic?.planned(plan) ?? (identical(_plan?.plan, plan) ? _plan! : _plan = RouteTrack(plan));
    drive.readSigns?.call(track);
    return track;
  }

  Map<String, Object?>? _trip(RouteTrack? driven, NavProgress? progress, DateTime now) {
    final track = driven ?? _planned();
    if (track == null || track.points.isEmpty || progress?.state == NavState.arrived) return null;
    return carTrip(
      track,
      destination: directions.destinationLabel,
      along: progress?.alongMeters ?? 0,
      now: now,
      clock: clock,
      sound: driveSound(),
      parking: driven == null ? carParking(directions) : null,
    );
  }

  @override
  Future<RoutingGraph?> streets() => loadStreets();

  @override
  Future<TileArchive?> basemap() => loadBasemap();

  /// How many places a car's list has room for while driving.
  static const _most = 6;

  static const _whereAreYou = 'Holdfast can\'t tell where you are. When you have stopped, open it on your phone.';

  @override
  Future<({List<CarPlace> places, String? problem})> places() async {
    final from = await locate();
    if (from == null) return (places: const <CarPlace>[], problem: _whereAreYou);
    final places = pois();
    final sides = await bothSides(
      borders,
      from,
      (where) => places.nearestPerCategory(from.latitude, from.longitude, where: where),
      (hits) => hits.map((hit) => hit.poi),
    );
    final hits = mayCross()
        ? sides.anywhere
        : [...sides.here, ...sides.anywhere.where((hit) => sides.isAcross(hit.poi))];
    int rank(({PoiHit hit, DateTime? arrives}) place) =>
        (!mayCross() && sides.isAcross(place.hit.poi) ? 4 : 0) +
        // The list is short: a hotel leaves room for water, a clinic and fuel.
        (place.hit.poi.category == PoiCategory.lodging ? 2 : 0) +
        (place.arrives == null ? 0 : 1);
    final reachable = reachableFirst(hits, hazards(), now: DateTime.now())..sort((a, b) => rank(a).compareTo(rank(b)));
    final nearest = [
      for (final (:hit, :arrives) in reachable.take(_most))
        list.offer(
          hit.poi.id,
          TripStop(hit.poi.wayIn, hit.poi.title),
          icon: hit.poi.category.id,
          detail:
              '${hit.poi.shortKind}, ${formatDistance(hit.meters)} '
              '${compassTo(from, LatLng(hit.poi.latitude, hit.poi.longitude))}, '
              '${sides.isAcross(hit.poi) ? 'across the border, ' : ''}'
              '${arrives == null ? 'stays clear' : 'clear until ${clock(arrives)}'}',
        ),
    ];
    return (places: nearest, problem: null);
  }

  @override
  Future<String?> go(String placeId) async => await plan(placeId) ?? await _startAtOnce();

  /// Distances are from where you are, or else from home, or else from the
  /// middle of the map. A search asks at every letter, so it doesn't wait for
  /// a position to come.
  Future<LatLng> _near() async {
    await readPlaces();
    final (:at, :here) = place();
    return here ? at : list.saved?.home?.at ?? at;
  }

  @override
  Future<({List<CarPlace> places, String? problem})> shortcuts() async =>
      (places: list.shortcuts(await _near()), problem: null);

  @override
  Future<({List<CarPlace> places, String? problem})> search(
    String query, {
    required bool finished,
    LatLng? near,
  }) async {
    final you = await _near();
    // The car's search page asks again with the same words, and nothing else.
    if (near != null) _asked = (words: query, near: near);
    final where = _asked?.words == query ? _asked!.near : you;
    final found = await list.search(query, near: where, from: you, finished: finished);
    return (
      places: found ?? const <CarPlace>[],
      problem: found == null ? 'Addresses could not be looked up. Check your connection.' : null,
    );
  }

  /// What was asked for by voice, and where.
  ({String words, LatLng near})? _asked;

  static const _gone = 'That place is no longer on your map.';

  @override
  Future<List<CarPlace>> recent() async => list.lately(await _near());

  @override
  Future<String?> forget(String? placeId) async {
    list.forget(placeId);
    return null;
  }

  @override
  Future<String?> saveAs(String kind, String placeId) async {
    final as = PlaceKind.values.asNameMap()[kind];
    return as != null && list.saveAs(as, placeId) ? null : _gone;
  }

  @override
  Future<String?> plan(String placeId) async {
    final stop = list.find(placeId);
    return stop == null ? _gone : _planTo(stop);
  }

  @override
  Future<String?> start() async {
    if (directions.plan == null) return 'No way there was found.';
    // Its ends were swapped on the phone: a look at the way back, until you
    // are where that starts.
    if (directions.start case final from?) {
      if (!directions.startsAt(await directions.locate())) return 'This trip starts at ${from.label}. You aren\'t there yet.';
      await directions.useMyLocation(true);
      if (!directions.fromMyLocation || directions.plan == null) return _whereAreYou;
    }
    if (_paused) {
      // You have driven on since: the rest of the way is from here.
      if (await locate() case final from?) directions.rerouteFrom(from);
      if (directions.plan == null) return directions.error ?? 'No way there was found from here.';
    }
    _paused = false;
    startDrive(DriveSource.device);
    return null;
  }

  @override
  Future<String?> addStop(String placeId) async {
    final stop = list.find(placeId);
    if (stop == null) return _gone;
    if (!directions.isOpen) return go(placeId);
    if (directions.isFull) return 'This trip has ${Directions.maxPlaces} places, and more don\'t fit.';
    return await addTo(stop) ? null : 'There is no way there. Your trip is as it was.';
  }

  @override
  Future<String?> goFirstTo(int place) => _change((places) => places.insert(0, places.removeAt(place)));

  @override
  Future<String?> dropPlace(int place) => _change((places) => places.removeAt(place));

  @override
  Future<String?> park(int choice) async {
    // 0 is the door, as [carParking] lists them.
    final options = directions.parking;
    if (drive.active || choice > options.length) return null;
    directions.park(choice == 0 ? null : options[choice - 1]);
    return directions.plan == null ? directions.error ?? 'There is no way there.' : null;
  }

  Future<String?> _change(void Function(List<TripStop>) change) async {
    final places = [...directions.places];
    try {
      change(places);
    } on RangeError {
      return null; // You have been there since the list was shown.
    }
    if (places.isEmpty) return end();
    return await setPlaces(places) ? null : 'There is no way like that. Your trip is as it was.';
  }

  @override
  Future<String?> quickestOrder() async {
    final before = directions.places;
    if (!await findQuickestOrder()) return 'No quicker order was found.';
    return listEquals(before, directions.places) ? 'This is the quickest order.' : null;
  }

  static const _nowhere = "Holdfast can't tell where you are, so it can't be put on the map.";

  /// A report is worth nothing in the wrong place, so only a position that is
  /// yours will do.
  Future<LatLng?> _here() async {
    final (:at, :here) = place();
    return here ? at : await locate();
  }

  @override
  Future<({List<CarPlace> places, String? problem})> reportKinds() async {
    final here = await _here();
    return (places: here == null ? const <CarPlace>[] : reports?.kinds(here) ?? const <CarPlace>[], problem: here == null ? _nowhere : null);
  }

  @override
  Future<String?> report(String kind) async {
    final here = await _here();
    if (here == null) return _nowhere;
    return await reports?.report(kind, here: here) ?? false ? null : 'That could not be reported.';
  }

  @override
  Future<List<CarPlace>> missingSigns() async => reports?.missingSigns() ?? const [];

  @override
  Future<SignAnswer> addSign(String kind) async =>
      await reports?.addSign(kind, here: await _here()) ?? const SignAnswer('That could not be added.');

  @override
  Future<SignAnswer> addSignAt(int which) async =>
      await reports?.addSignAt(which) ?? const SignAnswer('That could not be added.');

  @override
  Future<String?> takeBack([String? id]) async {
    if (id == null) {
      await reports?.undo();
      return null;
    }
    return await reports?.takeBackLater(id) ?? false ? null : 'That one can no longer be taken back.';
  }

  @override
  Future<List<CarPlace>> yourReports() async {
    final (:at, :here) = place();
    return reports?.yours(here ? at : null, now: DateTime.now()) ?? const [];
  }

  @override
  Future<String?> sound([DriveSound? how]) async {
    setDriveSound?.call(how ?? driveSound().next);
    return null;
  }

  @override
  Future<String?> setLook({CarTheme? theme, CarLight? light}) async {
    pickLook?.call(theme, light);
    return null;
  }

  @override
  Future<String?> wayOut() async {
    // Not from [place]: until the first position comes that is the middle of
    // the phone's map, and the nearest safe place to there can be a town away.
    final from = await locate();
    if (from == null) return _whereAreYou;
    final places = pois().pois, dangers = hazards(), now = DateTime.now();
    final sides = await bothSides<Poi?>(
      borders,
      from,
      (where) => wayOutFrom(from, places, dangers, now: now, where: where),
      (poi) => [?poi],
    );
    final poi = mayCross() ? sides.anywhere : sides.here;
    if (poi == null && sides.anywhere != null) {
      return 'Only places across the border stay clear. If you can cross, pick one under Nearest.';
    }
    return poi == null ? 'Nowhere on this map stays clear for six hours. Get indoors.' : _driveTo(TripStop(poi.wayIn, poi.title));
  }

  Future<String?> _driveTo(TripStop stop) async => await _planTo(stop) ?? await _startAtOnce();

  /// Sets off without the trip having been shown: to the place itself. Parking
  /// that was picked first is something to see, and agree with, before.
  Future<String?> _startAtOnce() {
    if (directions.parkedAt != null) directions.park(null);
    return start();
  }

  Future<String?> _planTo(TripStop stop) async {
    _paused = false;
    _follow();
    if (drive.active) endDrive();
    final reaches = await openDirections(stop);
    final problem = !reaches
        ? 'None of the maps on your phone reaches there.'
        : directions.plan == null
        ? directions.error ?? 'No way there was found.'
        : directions.fromMyLocation
        ? null
        // A road from the middle of the phone's map is no use to a driver.
        : _whereAreYou;
    if (problem != null) {
      directions.close();
      return problem;
    }
    return null;
  }

  late final _voice = CarVoice(
    this,
    offer: (at, name) => list.offer(
      'at:${at.latitude},${at.longitude}',
      TripStop(at, name),
      detail: '',
      icon: 'address',
    ).id,
    clock: clock,
    say: _say,
  );

  @override
  Future<CarHeard> hear(String link, {bool search = false}) {
    _asked = null;
    return _voice.hear(link, search: search);
  }

  @override
  Future<String?> detour({required bool go}) async {
    go ? await detours?.accept() : detours?.decline();
    return null;
  }

  @override
  Future<String?> closing({required bool go}) async {
    if (go) {
      closings?.accept();
      return null;
    }
    closings?.decline();
    // The car's page about the trip was left when Go was pressed.
    if (!drive.active) directions.close();
    return null;
  }

  @override
  Future<String?> takeWay(int way) async {
    if (detours?.offer != null) {
      await detours!.accept();
    } else if (ways?.ways.elementAtOrNull(way) case final chosen?) {
      directions.take(chosen.plan);
      drive.change(chosen.plan);
    }
    return null;
  }

  @override
  Future<String?> preview() async {
    if (directions.plan == null) return 'Start a trip first.';
    startDrive(DriveSource.preview);
    return null;
  }

  @override
  Future<String?> end() async {
    _paused = false;
    endDrive();
    directions.close();
    return null;
  }

  /// Another app guided for a while, on the trip that is open.
  bool _paused = false;

  @override
  Future<String?> pause() async {
    _paused = drive.active;
    endDrive();
    return null;
  }

  @override
  Future<String?> answer(String hazardId, {required bool? there}) async {
    final alert = drive.alert;
    if (alert == null || alert.hazard.id != hazardId || drive.preview) return null;
    vote(alert, switch (there) {
      true => VoteKind.confirm,
      false => VoteKind.clear,
      null => null,
    });
    return null;
  }
}

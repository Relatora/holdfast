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
import '../navigation/drive_answer.dart';
import '../navigation/drive_controller.dart';
import '../navigation/route_track.dart';
import '../outlook/outlook.dart';
import '../outlook/outlook_text.dart' show Statement;
import '../pois/poi.dart';
import '../pois/poi_index.dart';
import '../routing/directions.dart';
import '../routing/router.dart' show TravelMode;
import '../routing/routing_graph.dart';
import '../theme/app_theme_mode.dart';
import '../trip/app_trip.dart';
import '../weather/weather_alert.dart';
import 'car_frame.dart';
import 'car_link.dart';
import 'car_text.dart';
import 'car_theme.dart';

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
    required this.startDrive,
    required this.endDrive,
    required this.vote,
    this.weather = _noWeather,
    this.hasMap = _always,
    this.theme = _usual,
    this.onCar,
  }) : changes = Listenable.merge([drive, directions, drive.locator, hazardChanges]);

  /// The car's view of the app's trip.
  factory PhoneTrip.of(AppTrip trip) => PhoneTrip(
    drive: trip.drive,
    directions: trip.directions,
    hazardChanges: Listenable.merge([trip.hazardRepo, trip.weather, trip.regions, trip.settings]),
    hazards: trip.allHazards,
    weather: (at) {
      // Nobody else asks while the phone's own screen is closed.
      trip.weather?.want(at);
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
    openDirections: (poi) => trip.openDirections(poi.wayIn, poi.title, by: TravelMode.car),
    startDrive: trip.start,
    endDrive: trip.end,
    vote: trip.answer,
    hasMap: () => trip.carMap != null,
    theme: () => trip.settings.carTheme,
    onCar: (on) => trip.inCar = on,
  );

  final DriveController drive;
  final Directions directions;
  final List<Hazard> Function() hazards;

  /// Whether there is a map on the device to work with.
  final bool Function() hasMap;
  static bool _always() => true;

  final CarTheme Function() theme;
  static CarTheme _usual() => CarTheme.graphite;

  /// A car has come, or gone.
  final void Function(bool on)? onCar;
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
  final Future<void> Function(Poi) openDirections;
  final void Function(DriveSource) startDrive;
  final void Function() endDrive;
  final void Function(HazardAhead, VoteKind?) vote;

  @override
  final Listenable changes;

  /// Follows you for as long as a car is connected. The phone is often
  /// locked by the time you press Go in the car, and Android won't let an
  /// app start following you from there; one that already does may go on.
  StreamSubscription<Fix>? _watch;

  @override
  void connected(bool on) {
    _connected = on;
    onCar?.call(on);
    if (on) {
      _follow();
    } else {
      // It may still be finding out that it is not allowed to.
      _watch?.cancel().ignore();
      _watch = null;
    }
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
        .listen((_) {}, onError: (_) => _watch = null, onDone: () => _watch = null, cancelOnError: true);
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
      track: track,
      progress: progress,
      speedMps: drive.speedMps,
      // A preview passes hazards nobody is near: no votes from it.
      alert: drive.preview ? null : drive.alert,
      destination: directions.destinationLabel,
      preview: drive.preview,
      nightVision: nightVision(),
      theme: theme(),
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
        (!mayCross() && sides.isAcross(place.hit.poi) ? 2 : 0) + (place.arrives == null ? 0 : 1);
    final reachable = reachableFirst(hits, hazards(), now: DateTime.now())..sort((a, b) => rank(a).compareTo(rank(b)));
    final nearest = [
      for (final (:hit, :arrives) in reachable.take(_most))
        (
          id: hit.poi.id,
          title: hit.poi.title,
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
  Future<String?> go(String placeId) async {
    final poi = pois().pois.where((p) => p.id == placeId).firstOrNull;
    return poi == null ? 'That place is no longer on your map.' : _driveTo(poi);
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
    return poi == null ? 'Nowhere on this map stays clear for six hours. Get indoors.' : _driveTo(poi);
  }

  Future<String?> _driveTo(Poi poi) async {
    _follow();
    if (drive.active) endDrive();
    await openDirections(poi);
    final problem = directions.plan == null
        ? directions.error ?? 'No way there was found.'
        : directions.fromMyLocation
        ? null
        // A road from the middle of the phone's map is no use to a driver.
        : _whereAreYou;
    if (problem != null) {
      directions.close();
      return problem;
    }
    startDrive(DriveSource.device);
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
    endDrive();
    directions.close();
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

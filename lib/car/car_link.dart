/// The line to the car's screen (Android Auto, Apple CarPlay).
///
/// The car's screens are native: both systems only let an app fill in their
/// templates and draw a map behind them. This side sends what to show and
/// carries out what is pressed; the native side (CarLink.kt,
/// CarPlayLink.swift) keeps the last of everything, for a car that connects
/// later. Nothing is sent while no car is connected.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

import '../hazards/effects/distant.dart';
import '../map/resilient_tile_provider.dart' show TileArchive;
import '../navigation/other_ways.dart';
import '../navigation/route_track.dart';
import '../pois/poi.dart' show distanceMeters;
import '../routing/routing_graph.dart';
import '../signs/sign_reports.dart';
import '../traffic/road_traffic.dart';
import '../vehicle/vehicle.dart';
import '../voice/cues.dart' show DriveSound;
import 'car_frame.dart';
import 'car_places.dart';
import 'car_theme.dart';
import 'car_vehicle.dart';
import 'car_voice.dart';
import 'car_water.dart';

/// What the car asks of the phone's trip. Requests return null once done,
/// or in a few words why not: the car shows them, as nobody is looking at
/// the phone.
abstract interface class CarHost {
  /// Fires when [scene] would come out differently.
  Listenable get changes;
  CarScene scene();

  /// The streets of the map in use, once they are read.
  Future<RoutingGraph?> streets();

  /// The downloaded basemaps, for the water in them; null when there are none.
  Future<TileArchive?> basemap();

  /// The nearest places worth driving to, best first, or why there is no
  /// telling.
  Future<({List<CarPlace> places, String? problem})> places();

  /// Home, work, saved places and favourites, and what a search finds; or
  /// why there is no telling. [finished]: the words are all there. [near] is
  /// where to look, when that isn't where you are.
  Future<({List<CarPlace> places, String? problem})> shortcuts();
  Future<({List<CarPlace> places, String? problem})> search(String query, {required bool finished, LatLng? near});

  /// Where you navigated to lately. [forget] takes one of them off that list,
  /// or without an id all of them.
  Future<List<CarPlace>> recent();
  Future<String?> forget(String? placeId);

  /// Makes a place out of a list your home or work.
  Future<String?> saveAs(String kind, String placeId);

  /// Works out the way to a place out of a list, to be looked at first;
  /// [start] then sets off, and [go] does both at once.
  Future<String?> plan(String placeId);
  Future<String?> start();
  Future<String?> go(String placeId);

  /// Changes to the trip, on the road or before it. Places are counted from
  /// the next one.
  Future<String?> addStop(String placeId);
  Future<String?> goFirstTo(int place);
  Future<String?> dropPlace(int place);
  Future<String?> quickestOrder();

  /// Ends the drive at that parking in the trip's list, the first being the
  /// door itself.
  Future<String?> park(int choice);

  /// Tells the directions that way from now on; without [how], the next one
  /// round.
  Future<String?> sound([DriveSound? how]);

  /// Gives the car's map those colours, or has it light or dark, from now on.
  Future<String?> setLook({CarTheme? theme, CarLight? light});

  /// What can be reported, for something seen here and now, and one of them
  /// reported there.
  Future<({List<CarPlace> places, String? problem})> reportKinds();
  Future<String?> report(String kind);

  /// The road signs that can be added there, and one of them added: what came
  /// of it, and whether it can be taken back. It may ask which junction: then
  /// [addSignAt] is told.
  Future<List<CarPlace>> missingSigns();
  Future<SignAnswer> addSign(String kind);
  Future<SignAnswer> addSignAt(int which);

  /// Takes back the report made just now, or [id], one of [yourReports].
  Future<String?> takeBack([String? id]);
  Future<List<CarPlace>> yourReports();
  Future<String?> wayOut();

  /// Does what was asked by voice: [link] is how the assistant puts it.
  /// As a [search], it is only looked for.
  Future<CarHeard> hear(String link, {bool search});

  /// Plays the trip instead of following the device: how a car app is
  /// tested without driving.
  Future<String?> preview();
  Future<String?> end();

  /// Another app guides in the car now. Guidance stops, and the trip stays as
  /// it is, for [start] to go on with.
  Future<String?> pause();

  /// "Still there?": yes, no, or null when it was waved away.
  Future<String?> answer(String hazardId, {required bool? there});

  /// Goes round what is in the way, or stays on the road.
  Future<String?> detour({required bool go});

  /// Goes to a place that will be closed, or doesn't.
  Future<String?> closing({required bool go});

  /// Takes one of the other ways, by its place in the list of them.
  Future<String?> takeWay(int way);

  /// A car's screen came on, or went.
  ///
  /// Done once what has to outlive the app is written down.
  Future<void> connected(bool on);
}

class CarLink {
  CarLink({@visibleForTesting this.channel = const MethodChannel('holdfast/car')}) {
    channel.setMethodCallHandler(_onCall);
  }

  /// Whether this platform has cars to connect to.
  static bool get supported =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  final MethodChannel channel;

  /// Positions come ten times a second in a preview; the car eases between
  /// fewer.
  static const every = Duration(milliseconds: 300);

  CarHost? _host;
  bool _connected = false;
  Timer? _soon, _minute;

  // What the car already has.
  RouteTrack? _track;
  List<TrackSign>? _signs;
  List<TrafficStretch>? _traffic;
  List<OtherWay>? _ways;
  String? _hazards;
  String? _trip;
  (Vehicle, VehicleColor)? _vehicle;
  LatLng? _streetsAt;
  RoutingGraph? _streetsOf;
  bool _readingStreets = false;
  WaterTiles? _waterAt;
  TileArchive? _waterOf;
  bool _readingWater = false;

  bool get connected => _connected;

  /// The app has started, and [host] speaks for it.
  Future<void> attach(CarHost host) async {
    _host?.changes.removeListener(_changed);
    _host = host;
    host.changes.addListener(_changed);
    // The car may have started the app, and be waiting for it.
    await _connect(await _send('attached') == true);
  }

  void detach(CarHost host) {
    if (!identical(_host, host)) return;
    host.changes.removeListener(_changed);
    unawaited(_connect(false));
    _host = null;
    _send('detached');
  }

  Future<void> _connect(bool on) async {
    final was = _connected;
    _connected = on && _host != null;
    final told = _connected == was ? null : _host?.connected(_connected);
    _soon?.cancel();
    _soon = null;
    _minute?.cancel();
    _minute = null;
    if (!_connected) return told;
    // A car that has just connected has nothing yet.
    _track = null;
    _hazards = null;
    _trip = null;
    _streetsAt = null;
    _streetsOf = null;
    _waterAt = null;
    _waterOf = null;
    _push(first: true);
    // "In 12 min" counts down while you stand still.
    _minute = Timer.periodic(const Duration(seconds: 20), (_) => _changed());
  }

  void _changed() {
    if (!_connected) return;
    _soon ??= Timer(every, () {
      _soon = null;
      _push();
    });
  }

  void _push({bool first = false}) {
    final host = _host;
    if (host == null || !_connected) return;
    final scene = host.scene();
    // Somebody can add a sign to the road that you are on.
    final newRoad = first || !identical(scene.road, _track) || !identical(scene.road?.signs, _signs);
    if (newRoad) {
      _track = scene.road;
      _signs = scene.road?.signs;
      _send('route', carRoute(scene.road));
    }
    // The car forgets it with the road that it was on.
    final traffic = scene.road?.traffic ?? const [];
    if (newRoad || !listEquals(traffic, _traffic)) {
      _traffic = traffic;
      _send('traffic', carTraffic(traffic));
    }
    if (first || !listEquals(scene.ways, _ways)) {
      _ways = scene.ways;
      _send('ways', carWays(scene.ways));
    }
    // Times of arrival change by the minute, not by the metre.
    final trip = jsonEncode(scene.trip);
    if (first || trip != _trip) {
      _trip = trip;
      _send('trip', scene.trip);
    }
    final vehicle = (scene.vehicle, scene.paint);
    if (first || vehicle != _vehicle) {
      _vehicle = vehicle;
      _send('vehicle', carVehicle(scene.vehicle, scene.paint.color));
    }
    // The feeds cover a continent, and the car's map a few kilometres.
    final center = scene.progress?.at ?? scene.at;
    final near = [
      for (final h in scene.hazards)
        if (!isDistant(h, center.latitude, center.longitude)) h,
    ];
    // Clouds grow by the minute, not by the metre.
    final hazards = [
      for (final h in near) '${h.id}@${h.latitude},${h.longitude},${h.details},${scene.unconfirmed.contains(h.id)},${scene.mine.contains(h.id)}',
      scene.now.millisecondsSinceEpoch ~/ Duration.millisecondsPerMinute,
    ].join('|');
    if (hazards != _hazards) {
      _hazards = hazards;
      _send('hazards', carHazards(near, now: scene.now, unconfirmed: scene.unconfirmed, mine: scene.mine));
    }
    _send('now', carNow(scene));
    unawaited(_pushStreets(center));
    unawaited(_pushWater(center));
  }

  Future<void> _pushStreets(LatLng at) async {
    if (_readingStreets) return;
    _readingStreets = true;
    try {
      final graph = await _host?.streets();
      if (graph == null || !_connected) return;
      final last = _streetsAt;
      if (identical(graph, _streetsOf) &&
          last != null &&
          distanceMeters(last.latitude, last.longitude, at.latitude, at.longitude) < carStreetsEvery) {
        return;
      }
      _streetsOf = graph;
      _streetsAt = at;
      await _send('streets', carStreets(graph, at));
    } finally {
      _readingStreets = false;
    }
  }

  /// Apart from the streets: a basemap that can't be read leaves a map
  /// without water, not one without streets.
  Future<void> _pushWater(LatLng at) async {
    if (_readingWater) return;
    _readingWater = true;
    try {
      final basemap = await _host?.basemap();
      if (basemap == null || !_connected) return;
      final area = waterTilesAround(at);
      if (identical(basemap, _waterOf) && area == _waterAt) return;
      // Before reading: a damaged map is not read again at every position.
      _waterOf = basemap;
      _waterAt = area;
      final water = await carWater(basemap, area);
      if (_connected) await _send('water', water);
    } catch (e) {
      debugPrint('Car: no water: $e');
    } finally {
      _readingWater = false;
    }
  }

  Future<Object?> _onCall(MethodCall call) async {
    if (call.method == 'connected') {
      // When the car goes, the app may end as soon as this is answered.
      await _connect(call.arguments == true);
      return null;
    }
    final host = _host;
    if (host == null) return 'Holdfast is still starting. Try again.';
    return switch (call.method) {
      'places' => _list(await host.places()),
      'shortcuts' => _list(await host.shortcuts()),
      'search' => _list(
        await host.search(
          (call.arguments as Map)['words'] as String,
          finished: (call.arguments as Map)['finished'] as bool,
        ),
      ),
      'recent' => _list((places: await host.recent(), problem: null)),
      'theme' => host.setLook(theme: CarTheme.values.asNameMap()[call.arguments]),
      'light' => host.setLook(light: CarLight.values.asNameMap()[call.arguments]),
      'forget' => host.forget(call.arguments as String?),
      'saveAs' => host.saveAs((call.arguments as Map)['kind'] as String, (call.arguments as Map)['id'] as String),
      'plan' => host.plan(call.arguments as String),
      'start' => host.start(),
      'go' => host.go(call.arguments as String),
      'detour' => host.detour(go: call.arguments as bool),
      'closing' => host.closing(go: call.arguments as bool),
      'takeWay' => host.takeWay(call.arguments as int),
      'addStop' => host.addStop(call.arguments as String),
      'goFirstTo' => host.goFirstTo(call.arguments as int),
      'dropPlace' => host.dropPlace(call.arguments as int),
      'quickestOrder' => host.quickestOrder(),
      'park' => host.park(call.arguments as int),
      'sound' => host.sound(),
      'reportKinds' => _list(await host.reportKinds()),
      'report' => host.report(call.arguments as String),
      'missingSigns' => _list((places: await host.missingSigns(), problem: null)),
      'addSign' => _sign(await host.addSign(call.arguments as String)),
      'addSignAt' => _sign(await host.addSignAt(int.parse(call.arguments as String))),
      'takeBack' => host.takeBack(call.arguments as String?),
      'yourReports' => _list((places: await host.yourReports(), problem: null)),
      'wayOut' => host.wayOut(),
      'hear' => (await host.hear(
        (call.arguments as Map)['link'] as String,
        search: (call.arguments as Map)['search'] as bool,
      )).values,
      'preview' => host.preview(),
      'end' => host.end(),
      'pause' => host.pause(),
      'answer' => host.answer(
        (call.arguments as Map)['id'] as String,
        there: (call.arguments as Map)['there'] as bool?,
      ),
      _ => throw MissingPluginException(call.method),
    };
  }

  static Object _sign(SignAnswer answer) => switch (answer) {
    SignAnswer(:final what, :final whoSees, done: true) => {'what': what, 'whoSees': ?whoSees},
    SignAnswer(:final which) when which.isNotEmpty => {
      'which': _list((
        places: [
          for (final (i, choice) in which.indexed)
            (id: '$i', title: choice.junction.title, detail: choice.where, icon: 'address'),
        ],
        problem: null,
      )),
    },
    SignAnswer(:final says) => says,
  };

  static Object _list(({List<CarPlace> places, String? problem}) found) =>
      found.problem ??
      [
        for (final (:id, :title, :detail, :icon) in found.places)
          {'id': id, 'title': title, 'detail': detail, 'icon': icon},
      ];

  Future<Object?> _send(String method, [Object? arguments]) async {
    try {
      return await channel.invokeMethod<Object?>(method, arguments);
    } on MissingPluginException {
      return null; // No car on this platform.
    } on PlatformException catch (e) {
      debugPrint('Car: $method failed: ${e.message}');
      return null;
    }
  }
}

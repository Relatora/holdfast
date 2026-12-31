import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/places/saved_places.dart';
import 'package:holdfast/car/car_places.dart';
import 'package:holdfast/borders/border_watch.dart';
import 'package:holdfast/car/car_frame.dart';
import 'package:holdfast/car/car_link.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/car/car_theme.dart';
import 'package:holdfast/car/car_vehicle.dart';
import 'package:holdfast/car/car_reports.dart';
import 'package:holdfast/car/phone_trip.dart';
import 'package:holdfast/hazards/effects/danger_zone.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/navigation/drive_controller.dart';
import 'package:holdfast/navigation/other_ways.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/pois/poi_index.dart';
import 'package:holdfast/routing/directions.dart';
import 'package:holdfast/routing/road_signs.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/traffic/road_traffic.dart';
import 'package:holdfast/vehicle/vehicle.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:latlong2/latlong.dart';

import '../borders/border_tiles.dart';
import '../navigation/bypass.dart' as bypass;
import '../routing/router_test.dart' show ne, nw, routerFor, sw, town;
import 'car_water_test.dart' show WaterTile;

/// The other end of the channel: a car that remembers what it was sent.
class _Car {
  _Car({this.connected = true}) {
    _messenger.setMockMethodCallHandler(channel, (call) async {
      got.add(call);
      return call.method == 'attached' ? connected : null;
    });
  }

  static final _messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final channel = const MethodChannel('holdfast/car');
  final got = <MethodCall>[];
  bool connected;

  Iterable<Object?> sent(String method) => got.where((c) => c.method == method).map((c) => c.arguments);
  Map<Object?, Object?> get now => sent('now').last! as Map;

  /// Presses something in the car.
  Future<Object?> press(String method, [Object? arguments]) async {
    final reply = Completer<Object?>();
    await _messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(method, arguments)),
      (data) => reply.complete(channel.codec.decodeEnvelope(data!)),
    );
    return reply.future;
  }

  void dispose() => _messenger.setMockMethodCallHandler(channel, null);
}

Hazard _fire(LatLng at, {String id = 'fire', Wind? wind, DateTime? since}) => Hazard(
  id: id,
  type: HazardType.fire,
  severity: HazardSeverity.high,
  latitude: at.latitude,
  longitude: at.longitude,
  reportedBy: 'a',
  reportedAt: (since ?? DateTime.now()).toUtc(),
  details: hazardDetails(wind: wind),
);

Poi _poi(String id, PoiCategory category, LatLng at) =>
    Poi(id: id, name: id, category: category, latitude: at.latitude, longitude: at.longitude);

/// Long enough for what changed to reach the car.
Future<void> _tick() => Future<void>.delayed(CarLink.every + const Duration(milliseconds: 80));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DriveController drive;
  late Directions directions;
  late ValueNotifier<int> hazardChanges;
  late List<Hazard> hazards;
  late List<(String, VoteKind?)> votes;
  WaterTile? basemap;
  BorderTiles? borderMap;
  late bool mayCross;
  late LatLng? here;
  late ({LatLng at, bool here}) place;
  late List<Poi> pois;
  late List<(HazardType, LatLng)> reported;
  late List<String> takenBack;
  late List<Hazard> mine;
  late SavedPlaces saved;
  late PhoneTrip trip;
  late RoadTraffic traffic;
  late _Road road;
  late CarLink link;
  late (Vehicle, VehicleColor) vehicle;
  late AppSettings settings;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await AppSettings.load();
    saved = SavedPlaces.from(await SharedPreferences.getInstance());
    hazards = [];
    votes = [];
    reported = [];
    takenBack = [];
    mine = [];
    basemap = null;
    borderMap = null;
    mayCross = false;
    vehicle = (Vehicle.pickup, VehicleColor.red);
    here = sw;
    place = (at: sw, here: true);
    pois = [_poi('Clinic', PoiCategory.medical, ne)];
    hazardChanges = ValueNotifier(0);
    drive = DriveController(locator: road = _Road())..hazards = (() => hazards);
    directions = Directions(loadPack: (_) async => town().build(), mapCenter: () => sw, locate: () async => here);
    traffic = RoadTraffic(hazards: () => hazards);
    trip = PhoneTrip(
      traffic: traffic,
      drive: drive,
      directions: directions,
      hazardChanges: hazardChanges,
      hazards: () => hazards,
      isConfirmed: (_) => true,
      pois: () => PoiIndex(pois),
      place: () => place,
      list: CarPlaces(pois: () => PoiIndex(pois), saved: saved),
      locate: () async => here,
      clock: (t) => '${t.hour}:${t.minute}',
      nightVision: () => false,
      vehicle: () => vehicle,
      look: () => (settings.carTheme, settings.carLight),
      pickLook: (theme, light) {
        if (theme != null) settings.carTheme = theme;
        if (light != null) settings.carLight = light;
      },
      settings: settings,
      loadStreets: () => directions.streets('town'),
      loadBasemap: () async => basemap,
      borders: BorderWatch(() async => borderMap),
      mayCross: () => mayCross,
      openDirections: (stop) async {
        await directions.open(to: stop.at, label: stop.label, regionId: 'town', avoid: const [], by: TravelMode.car);
        return true;
      },
      addTo: (stop) async {
        await directions.addStop(stop);
        return directions.plan != null;
      },
      setPlaces: (places) async {
        await directions.setPlaces(places);
        return directions.plan != null;
      },
      findQuickestOrder: () async {
        await directions.findQuickestOrder();
        return directions.plan != null;
      },
      // A test has no GPS to follow: the preview stands in for the road.
      startDrive: (_) => drive.start(directions.plan!, source: DriveSource.preview),
      endDrive: drive.stop,
      vote: (alert, kind) => votes.add((alert.hazard.id, kind)),
      reports: CarReports(
        file: (type, at) async {
          reported.add((type, at));
          return _fire(at, id: type.name);
        },
        takeBack: (id, {doubles = false}) async => takenBack.add(doubles ? '$id and its doubles' : id),
        mine: () => mine,
      ),
    );
    link = CarLink();
  });

  tearDown(() {
    link.detach(trip);
    traffic.dispose();
    drive.dispose();
    directions.dispose();
  });

  test('a trip whose ends were swapped starts where it starts, and not here', () async {
    await directions.open(to: ne, label: 'The mill', regionId: 'town', avoid: const [], by: TravelMode.car);
    await directions.swapEnds();
    expect(await trip.start(), 'This trip starts at The mill. You aren\'t there yet.');
    expect(drive.active, isFalse);
    here = ne;
    expect(await trip.start(), isNull);
    expect(drive.active, isTrue);
    expect(drive.track!.points.last.latitude, closeTo(sw.latitude, 1e-5));
    drive.stop();
  });

  test('without a position, distances are from home', () async {
    saved.save(SavedPlace(kind: PlaceKind.home, name: 'Home', at: ne));
    expect((await trip.search('clinic', finished: false)).places.single.detail, isNot(endsWith(', 0 m')));
    place = (at: sw, here: false);
    expect((await trip.search('clinic', finished: false)).places.single.detail, endsWith(', 0 m'));
  });

  test('nothing is sent until a car is there', () async {
    final car = _Car(connected: false);
    addTearDown(car.dispose);
    await link.attach(trip);
    hazardChanges.value++;
    await _tick();
    expect(car.got.map((c) => c.method), ['attached']);

    await car.press('connected', true);
    expect(car.now['mode'], 'looking');
    expect(car.now['headline'], isNotEmpty);
    await car.press('connected', false);
  });

  test('signs may move once the car has stood a while, and not on a trip', () async {
    final car = _Car();
    addTearDown(car.dispose);
    await link.attach(trip);
    final now = DateTime.now();
    Future<bool> stopped({required double speed}) async {
      for (var s = 11; s >= 0; s--) {
        road.fixes.add(
          Fix(
            at: sw,
            accuracyMeters: 5,
            source: FixSource.gps,
            time: now.subtract(Duration(seconds: s)),
            speedMps: s == 0 ? speed : null,
          ),
        );
      }
      drive.locator.notifyListeners();
      await _tick();
      // What the car was really sent.
      return car.now['stopped']! as bool;
    }

    expect(car.now['stopped'], isFalse);
    expect(await stopped(speed: 0), isTrue);
    expect(await stopped(speed: 9), isFalse);

    expect(await stopped(speed: 0), isTrue);
    await directions.open(to: ne, label: 'Clinic', regionId: 'town', avoid: const [], by: TravelMode.car);
    drive.start(directions.plan!, source: DriveSource.device);
    await _tick();
    expect(car.now['stopped'], isFalse);
  });

  test('a place asked for near somewhere is still looked for there on the search page', () async {
    final car = _Car();
    addTearDown(car.dispose);
    pois
      ..clear()
      ..addAll([
        Poi(id: 'here', name: 'Shell', category: PoiCategory.fuel, latitude: sw.latitude, longitude: sw.longitude),
        Poi(id: 'there', name: 'Shell', category: PoiCategory.fuel, latitude: ne.latitude, longitude: ne.longitude),
      ]);
    await link.attach(trip);
    Future<List<Object?>> found() async => [
      for (final place in await car.press('search', {'words': 'Shell', 'finished': true}) as List) (place as Map)['id'],
    ];
    expect(await found(), ['here', 'there']);
    final heard = await car.press('hear', {'link': 'geo:${ne.latitude},${ne.longitude}?q=Shell', 'search': false});
    expect(heard, {'page': 'search', 'words': 'Shell'}, reason: 'two of that name');
    expect(await found(), ['there', 'here']);
  });

  test('a trip started in the car is the phone\'s trip', () async {
    final car = _Car();
    addTearDown(car.dispose);
    await link.attach(trip);
    final places = await car.press('places') as List;
    expect((places.single as Map)['title'], 'Clinic');
    expect(await car.press('go', (places.single as Map)['id']), isNull);
    expect(drive.active, isTrue);
    expect(directions.mode, TravelMode.car);
    await _tick();

    final line = (car.sent('route').last! as Map)['line'] as Float64List;
    expect(line.length, drive.track!.points.length * 2);
    expect(car.now['mode'], 'guiding');
    expect(car.now['destination'], 'Clinic');
    expect((car.now['next']! as Map)['text'], isNotEmpty);
    expect(car.now['leftSeconds'], greaterThan(0));

    // The road is sent once, however far you get along it.
    final roads = car.sent('route').length;
    await _tick();
    expect(car.sent('route').length, roads);

    // Again when somebody adds a sign to it: the car draws and warns of it.
    final repo = HazardRepository.sandbox(deviceId: 'me');
    addTearDown(repo.dispose);
    drive.readSigns = (track) => track.addSigns(repo.signs);
    final corner = drive.track!.points[drive.track!.points.length ~/ 2];
    await repo.addSign(RoadSign.light, corner);
    drive.signsChanged();
    await _tick();
    expect(car.sent('route').length, roads + 1);
    expect((car.sent('route').last! as Map)['light'], hasLength(1));

    expect(await car.press('end'), isNull);
    expect(drive.active, isFalse);
    expect(directions.isOpen, isFalse);
    await _tick();
    expect(car.sent('route').last, isNull);
    expect(car.now['mode'], 'looking');
    await car.press('connected', false);
  });

  test('slow stretches go to the car with the road, and again when they change', () async {
    final car = _Car();
    addTearDown(car.dispose);
    await link.attach(trip);
    await directions.open(to: ne, label: 'Clinic', regionId: 'town', avoid: const [], by: TravelMode.car);
    await _tick();
    expect(car.sent('traffic').last, isEmpty);
    final jam = traffic.planned(directions.plan!).pointAt(400);
    hazards.add(
      Hazard(
        id: 'jam',
        type: HazardType.trafficJam,
        severity: HazardSeverity.high,
        latitude: jam.latitude,
        longitude: jam.longitude,
        reportedBy: 'a',
        reportedAt: DateTime.now().toUtc(),
      ),
    );
    traffic.changed();
    await _tick();
    final sent = car.got.where((c) => c.method == 'traffic').length;
    final [from, to, kind, ...] = car.sent('traffic').last! as Float64List;
    expect(from, lessThan(400));
    expect(to, greaterThan(from));
    expect(kind, Traffic.standing.index);
    await _tick();
    expect(car.got.where((c) => c.method == 'traffic').length, sent, reason: 'nothing new');
  });

  test('the other ways and a way round are the phone\'s, and so is the answer', () async {
    final streets = routerFor(bypass.town());
    final along = streets.plan(bypass.start, bypass.end, TravelMode.car);
    final track = RouteTrack(along);
    final side = streets.ways(bypass.start, bypass.end, TravelMode.car).last;
    final way = OtherWay.beside(track, side, along: 0)!;
    final [sent] = carWays([way]);
    expect((sent['line']! as Float64List).length, way.line.length * 2);
    expect(sent['fork'], way.forkMeters);
    expect(sent['label'], way.label);
    // The channel takes it.
    expect(() => const StandardMessageCodec().encodeMessage([sent]), returnsNormally);

    final car = _Car();
    addTearDown(car.dispose);
    await link.attach(trip);
    expect(car.sent('ways'), [isEmpty]);
    // Pressed too late, when there are none any more: nothing happens.
    expect(await car.press('takeWay', 0), isNull);
    expect(await car.press('detour', true), isNull);
    expect(drive.active, isFalse);
  });

  test('without your location it says so instead of guiding you', () async {
    final car = _Car();
    addTearDown(car.dispose);
    here = null;
    await link.attach(trip);
    expect(await car.press('go', 'Clinic'), contains('where you are'));
    expect(await car.press('go', 'Nowhere'), contains('no longer on your map'));
    await car.press('connected', false);
    expect(drive.active, isFalse);
    expect(directions.isOpen, isFalse);
  });

  test('the way out is the nearest to you, not to the middle of the map', () async {
    final car = _Car();
    addTearDown(car.dispose);
    pois = [_poi('Near you', PoiCategory.medical, sw), _poi('Near the map', PoiCategory.medical, ne)];
    // Just started: the phone still answers for the middle of its map.
    place = (at: ne, here: false);
    await link.attach(trip);
    await _tick();
    expect(car.now['headline'], 'Finding where you are');
    expect(await car.press('wayOut'), isNull);
    expect(directions.destinationLabel, 'Near you');
    await car.press('end');

    // No position at all: say so, rather than send anybody anywhere.
    here = null;
    expect(await car.press('wayOut'), contains('where you are'));
    expect(await car.press('places'), contains('where you are'));
    expect(directions.isOpen, isFalse);
    await car.press('connected', false);
  });

  test('another app takes over: guidance stops, the trip waits, and goes on when asked', () async {
    final car = _Car();
    addTearDown(car.dispose);
    await link.attach(trip);
    expect(await car.press('wayOut'), isNull);
    expect(drive.active, isTrue);

    expect(await car.press('pause'), isNull);
    expect(drive.active, isFalse);
    expect(directions.destinationLabel, 'Clinic');
    await _tick();
    expect(car.now['mode'], 'looking');
    expect(car.sent('trip').last, isNotNull);

    // The other app took you somewhere else in the meantime.
    here = nw;
    expect(await car.press('start'), isNull);
    expect(drive.active, isTrue);
    expect(directions.origin, nw);
    final first = drive.track!.points.first;
    expect(distanceMeters(first.latitude, first.longitude, nw.latitude, nw.longitude), lessThan(50));
    await _tick();
    expect(car.now['mode'], 'guiding');
    await car.press('end');
    expect(directions.isOpen, isFalse);
  });

  test('a hotel next door leaves what people live on at the top', () async {
    final car = _Car();
    addTearDown(car.dispose);
    pois = [_poi('Inn', PoiCategory.lodging, sw), _poi('Clinic', PoiCategory.medical, ne), _poi('Pump', PoiCategory.fuel, nw)];
    await link.attach(trip);
    final places = (await car.press('places') as List).cast<Map>();
    expect(places, hasLength(3));
    expect(places.last['title'], 'Inn');
    expect(places.last['icon'], 'lodging');
  });

  test('what is across a border comes last in the car, and is no way out unasked', () async {
    final car = _Car();
    addTearDown(car.dispose);
    borderMap = BorderTiles(-74.993);
    pois = [
      _poi('Across', PoiCategory.medical, LatLng(sw.latitude, -74.99)),
      _poi('Here', PoiCategory.medical, const LatLng(45.05, -75.05)),
    ];
    await link.attach(trip);
    final places = (await car.press('places') as List).cast<Map>();
    expect(places.map((p) => p['title']), ['Here', 'Across']);
    expect(places.last['detail'], contains('across the border'));

    pois = [pois.first];
    expect(await car.press('wayOut'), contains('across the border'));
    expect(directions.isOpen, isFalse);
    mayCross = true;
    expect(await car.press('wayOut'), isNull);
    await car.press('end');
  });

  test('the car has your vehicle, and gets another when you pick one', () async {
    final car = _Car();
    addTearDown(car.dispose);
    await link.attach(trip);
    expect(car.sent('vehicle').single, carVehicle(Vehicle.pickup, VehicleColor.red.color));
    hazardChanges.value++;
    await _tick();
    expect(car.sent('vehicle'), hasLength(1), reason: 'not with every position');
    vehicle = (Vehicle.camper, VehicleColor.red);
    hazardChanges.value++;
    await _tick();
    expect(car.sent('vehicle').last, carVehicle(Vehicle.camper, VehicleColor.red.color));
  });

  test('colours picked in the car are the phone\'s, and the other way round, while nothing else moves', () async {
    final car = _Car();
    addTearDown(car.dispose);
    await link.attach(trip);
    expect((car.now['theme'], car.now['light']), ('sunny', 'car'));
    await car.press('theme', 'forest');
    await car.press('light', 'dark');
    await _tick();
    expect((car.now['theme'], car.now['light']), ('forest', 'dark'));
    final kept = await AppSettings.load();
    expect((kept.carTheme, kept.carLight), (CarTheme.forest, CarLight.dark));

    settings.carLight = CarLight.light;
    await _tick();
    expect((car.now['theme'], car.now['light']), ('forest', 'light'));

    await car.press('theme', 'one of a newer version');
    await car.press('light', null);
    await _tick();
    expect((car.now['theme'], car.now['light']), ('forest', 'light'), reason: 'left as it was');
  });

  group('a trip put together in the car', () {
    List<String> titles(_Car car) => [
      for (final p in (car.sent('trip').last! as Map)['places'] as List) (p as Map)['title'] as String,
    ];

    test('is shown first, takes a stop, and then starts', () async {
      final car = _Car();
      addTearDown(car.dispose);
      pois.add(_poi('Market', PoiCategory.grocery, nw));
      await link.attach(trip);
      expect(await car.press('plan', 'Clinic'), isNull);
      await _tick();
      expect(drive.active, isFalse);
      expect(car.now['mode'], 'looking');
      expect(titles(car), ['Clinic']);
      expect((car.sent('route').last! as Map)['stops'], isEmpty);

      expect(await car.press('addStop', 'Market'), isNull);
      await _tick();
      expect(titles(car), ['Market', 'Clinic'], reason: 'a stop comes before the end');
      final route = car.sent('route').last! as Map;
      expect(route['stops'], hasLength(1));
      expect(route['places'], hasLength(4), reason: 'the stop and the end');

      expect(await car.press('goFirstTo', 1), isNull);
      await _tick();
      expect(titles(car), ['Clinic', 'Market']);
      expect(await car.press('dropPlace', 1), isNull);
      expect(directions.places.map((p) => p.label), ['Clinic']);
      expect(await car.press('dropPlace', 5), isNull, reason: 'it was reached since the list was shown');

      expect(await car.press('start'), isNull);
      await _tick();
      expect(car.now['mode'], 'guiding');
      await car.press('end');
      await _tick();
      expect(car.sent('trip').last, isNull);
    });

    test('is not sent again for every metre', () async {
      final car = _Car();
      addTearDown(car.dispose);
      await link.attach(trip);
      await car.press('go', 'Clinic');
      await _tick();
      final sent = car.sent('trip').length;
      hazardChanges.value++;
      await _tick();
      // The clock may have reached the next minute meanwhile.
      expect(car.sent('trip').length, lessThanOrEqualTo(sent + 1));
      await car.press('end');
    });

    test('ends when its last place is left out', () async {
      final car = _Car();
      addTearDown(car.dispose);
      await link.attach(trip);
      await car.press('plan', 'Clinic');
      expect(await car.press('dropPlace', 0), isNull);
      expect(directions.isOpen, isFalse);
    });
  });

  test('a report goes where you were when you opened the page, or where you are', () async {
    final car = _Car();
    addTearDown(car.dispose);
    await link.attach(trip);
    final kinds = (await car.press('reportKinds') as List).cast<Map>();
    expect(kinds.first['id'], 'trafficJam', reason: 'what drivers meet comes first');
    expect(kinds.map((k) => k['id']), isNot(contains('nuclearDetonation')));
    place = (at: ne, here: true); // A few seconds on.
    expect(await car.press('report', 'crash'), isNull);
    expect(reported.single, (HazardType.crash, sw));
    // Asked for with no page: here and now.
    expect(await car.press('report', 'police'), isNull);
    expect(reported.last, (HazardType.police, ne));

    await car.press('takeBack');
    await car.press('takeBack');
    expect(takenBack, ['police'], reason: 'the last one, once');
    expect(await car.press('report', 'nuclearDetonation'), isNotNull, reason: 'that needs a map and a moment');
    expect(reported, hasLength(2));
  });

  test('a report of yours can be taken back later, from its mark or a list', () async {
    final car = _Car();
    addTearDown(car.dispose);
    await link.attach(trip);
    expect(await car.press('yourReports'), isEmpty);

    final now = DateTime.now();
    final late = _fire(ne, id: 'late', since: now.subtract(const Duration(minutes: 5, seconds: 2)));
    final theirs = _fire(sw, id: 'theirs');
    mine = [late];
    hazards = [late, theirs];
    final listed = (await car.press('yourReports') as List).cast<Map>().single;
    expect(listed['id'], 'late');
    expect(listed['title'], late.kindLabel);
    expect(listed['detail'], matches(r'^5 min ago, .* (N|NE|E)$'));

    final marks = {for (final m in carHazards(hazards, now: now, mine: trip.scene().mine)) m['id']: m};
    expect(marks['late'], containsPair('mine', late.kindLabel));
    expect(marks['late'], containsPair('label', '${late.kindLabel}, yours'));
    expect(marks['theirs'], isNot(contains('mine')));

    expect(await car.press('takeBack', 'theirs'), contains('no longer'), reason: 'not yours');
    expect(takenBack, isEmpty);
    expect(await car.press('takeBack', 'late'), isNull);
    expect(takenBack, ['late and its doubles']);
    mine = [];
    expect(await car.press('takeBack', 'late'), contains('no longer'), reason: 'gone already');
    expect(takenBack, hasLength(1));
  });

  test('nothing is reported from nowhere', () async {
    final car = _Car();
    addTearDown(car.dispose);
    await link.attach(trip);
    place = (at: sw, here: false);
    here = null;
    expect(await car.press('reportKinds'), contains('where you are'));
    expect(await car.press('report', 'crash'), contains('where you are'));
    expect(reported, isEmpty);
    // An earlier one can still be taken back; how far off it is, nobody knows.
    mine = [_fire(ne, since: DateTime.now().subtract(const Duration(hours: 2, seconds: 2)))];
    expect((await car.press('yourReports') as List).single, containsPair('detail', '2 h ago'));
  });

  test('a car that asks before the app is ready is told so', () async {
    final car = _Car();
    addTearDown(car.dispose);
    expect(await car.press('go', 'Clinic'), 'Holdfast is still starting. Try again.');
  });

  test('a preview asks nobody whether a hazard is still there', () async {
    final plan = routerFor(town()).plan(sw, ne, TravelMode.car);
    hazards = [_fire(plan.legs.first.points[plan.legs.first.points.length ~/ 2])];
    drive.start(plan, source: DriveSource.preview);
    expect(drive.alert, isNotNull);
    expect(carNow(trip.scene())['alert'], isNull);
    await trip.answer('fire', there: true);
    expect(votes, isEmpty);
  });

  test('clouds are the ones the phone draws', () {
    final now = DateTime.now();
    final fire = _fire(sw, wind: const Wind(fromDegrees: 270, speedKmh: 20));
    final shape = carHazards([fire], now: now.add(const Duration(minutes: 30))).single;
    expect(shape['radius'], dangerZoneMeters(fire));
    double east(Object? points) {
      final p = points! as Float64List;
      return [for (var i = 1; i < p.length; i += 2) p[i]].reduce((a, b) => a > b ? a : b);
    }

    expect(east(shape['cloud']), greaterThan(sw.longitude));
    expect(east(shape['soon']), greaterThan(east(shape['cloud'])), reason: 'an hour on it is further');
    // No wind, no cloud: only its own ground.
    expect(carHazards([_fire(sw)], now: now).single['cloud'], isEmpty);
  });

  test('the car is told which reports nobody has confirmed', () {
    final now = DateTime.now();
    final shapes = carHazards([_fire(sw), _fire(ne, id: 'other')], now: now, unconfirmed: {'fire'});
    expect([for (final s in shapes) (s['label'], s['confirmed'])], [('Fire, not confirmed', false), ('Fire', true)]);
  });

  test('your own report is not asked about, as your vote on it would not count', () {
    final plan = routerFor(town()).plan(sw, ne, TravelMode.car);
    hazards = [_fire(plan.legs.first.points[plan.legs.first.points.length ~/ 2])];
    drive.asksAbout = (hazard) => hazard.reportedBy != 'a';
    drive.start(plan, source: DriveSource.preview);
    expect(drive.progress!.hazards, isNotEmpty, reason: 'it still counts as a hazard on the road');
    expect(drive.alert, isNull);
  });

  group('water', () {
    /// The water is worked out off the main thread, which takes as long as the
    /// computer needs.
    Future<void> water(_Car car, int times) async {
      for (var i = 0; i < 200 && car.sent('water').length < times; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await _tick();
    }

    test('is sent once, and again only for new ground or new maps', () async {
      final car = _Car();
      addTearDown(car.dispose);
      basemap = WaterTile();
      await link.attach(trip);
      await water(car, 1);
      expect(car.sent('water'), hasLength(1));

      place = (at: LatLng(sw.latitude + 0.0005, sw.longitude), here: true);
      hazardChanges.value++;
      await water(car, 1);
      expect(car.sent('water'), hasLength(1), reason: 'a few steps on, the same tiles');

      place = (at: LatLng(sw.latitude + 0.3, sw.longitude), here: true);
      hazardChanges.value++;
      await water(car, 2);
      expect(car.sent('water'), hasLength(2), reason: 'another town');

      basemap = WaterTile();
      hazardChanges.value++;
      await water(car, 3);
      expect(car.sent('water'), hasLength(3), reason: 'a map was added');
    });

    test('is sent to a car that connects later', () async {
      final car = _Car();
      addTearDown(car.dispose);
      basemap = WaterTile();
      await link.attach(trip);
      await _tick();
      await car.press('connected', false);
      await car.press('connected', true);
      await water(car, 2);
      expect(car.sent('water'), hasLength(2));
    });

    test('a map that cannot be read costs the car only the water', () async {
      final car = _Car();
      addTearDown(car.dispose);
      final damaged = basemap = WaterTile(damaged: true);
      await link.attach(trip);
      await _tick();
      hazardChanges.value++;
      await _tick();
      expect(car.sent('water'), isEmpty);
      expect(car.sent('streets'), hasLength(1));
      expect(damaged.reads, 1, reason: 'it is not tried again at every position');
    });
  });

  test('streets come as lines that end where they say', () async {
    final graph = (await directions.streets('town'))!;
    final streets = carStreets(graph, sw);
    var points = 0;
    for (final level in ['street', 'road', 'highway']) {
      final lines = streets[level]! as Map;
      final ends = lines['ends'] as Int32List, all = lines['points'] as Float64List;
      if (ends.isEmpty) continue;
      expect(ends.last * 2, all.length);
      points += all.length;
    }
    expect(points, greaterThan(0));
    // Far away there is nothing to draw.
    final far = carStreets(graph, const LatLng(10, 10));
    expect(
      [
        for (final l in ['street', 'road', 'highway']) ((far[l]! as Map)['ends'] as Int32List).length,
      ],
      [0, 0, 0],
    );
  });
}

/// Positions as the test sends them.
class _Road extends DeviceLocator {
  final fixes = StreamController<Fix>.broadcast();

  @override
  Stream<Fix> follow({Duration interval = const Duration(seconds: 1), bool ask = true}) => fixes.stream;
}

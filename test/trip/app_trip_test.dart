import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/car_frame.dart' show carNow;
import 'package:holdfast/car/phone_trip.dart';
import 'package:holdfast/favorites/favorites_store.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/navigation/drive_controller.dart';
import 'package:holdfast/places/saved_places.dart';
import 'package:holdfast/platform/somebody_looking.dart';
import 'package:holdfast/regions/region_files.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/routing/router.dart' show TravelMode;
import 'package:holdfast/routing/trip_stops.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/navigation/drive_view.dart' show DrivePuck, OtherWaySign;
import 'package:holdfast/navigation/report_cheer.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/trip/app_trip.dart';
import 'package:holdfast/voice/cues.dart' show DriveSound;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../areas/area_fakes.dart';
import '../hazards/confirmed.dart';
import '../photo.dart';
import '../routing/pack_builder.dart';

void main() {
  late AppSettings settings;
  late HazardRepository hazards;
  late RegionStore regions;
  late AppTrip trip;

  /// The app as a car starts it: a saved area with one road, or with a way
  /// round the middle of it, and no screen.
  Future<void> start(WidgetTester tester, {bool saved = true, bool bypass = false, DeviceLocator? locator}) async {
    final folder = Directory.systemTemp.createTempSync('holdfast');
    addTearDown(() => folder.deleteSync(recursive: true));
    final pack = PackBuilder()..shared = {};
    if (bypass) {
      final [s, f, j, e] = [for (final lat in [35.60, 35.624, 35.654, 35.76]) pack.vertex(lat, 139.69)];
      pack
        ..edge(s, f, name: 'Long Road')
        ..edge(f, j, name: 'Long Road')
        ..edge(j, e, name: 'Long Road')
        ..edge(f, j, name: 'Side Road', shape: const [LatLng(35.6245, 139.696), LatLng(35.6535, 139.696)]);
    } else {
      pack.edge(pack.vertex(35.60, 139.69), pack.vertex(35.76, 139.69), name: 'Long Road');
    }
    final streets = File('${folder.path}/streets')..writeAsBytesSync(pack.build());
    SharedPreferences.setMockInitialValues({
      'onboardingDismissed': true,
      'sawVehicleHint': true,
      if (saved) ...{
        'savedAreas':
            '{"areas": [{"id": "area-1", "name": "Tokyo", "lat": 35.68, "lon": 139.69, "km": 50, '
            '"squares": ["9-454-201"], "wanted": false, "bytes": 1010}], '
            '"squares": {"9-454-201": "2026-12-24T00:00:00.000Z"}, "parts": {}, "overview": true}',
        'activeRegion': 'area-1',
      },
    });
    settings = await AppSettings.load();
    hazards = HazardRepository.sandbox(deviceId: 'me');
    final files = FakeFiles()..streetsIn = streets.path;
    if (saved) {
      await files.download(
        regionId: '9-454-201',
        basemap: Uri(),
        pois: Uri(),
        packs: {SidePack.routing: Uri()},
        onProgress: (_, _) {},
        cancel: DownloadCancel(),
      );
    }
    regions = RegionStore(files: files, client: MockClient((_) async => http.Response('', 503)));
    await tester.runAsync(regions.load);
    trip = AppTrip(regions: regions, hazardRepo: hazards, settings: settings, locator: locator ?? DeviceLocator());
    addTearDown(() {
      trip.dispose();
      hazards.dispose();
      regions.dispose();
    });
  }

  /// The phone, with the app on it.
  Future<void> screen(WidgetTester tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(412, 860);
    addTearDown(tester.view.reset);
    await ownLetters(tester);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<HazardRepository>.value(value: hazards),
          ChangeNotifierProvider<RegionStore>.value(value: regions),
          Provider<AppTrip?>.value(value: trip),
        ],
        child: MaterialApp(theme: AppTheme.dark(), home: const HomeScreen()),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> work(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('a report from the car is yours, and you can take it back', (tester) async {
    await start(tester);
    final hazard = (await trip.reportHere(HazardType.crash, const LatLng(35.7, 139.69)))!;
    expect(hazards.isMine(hazard), isTrue);
    expect(trip.allHazards().map((h) => h.id), contains(hazard.id));
    await hazards.takeBack(hazard.id);
    expect(trip.allHazards(), isEmpty);
  });

  testWidgets('later the car still lists it, until it is taken back or somebody has seen it', (tester) async {
    await start(tester);
    final car = PhoneTrip.of(trip);
    const spot = LatLng(35.7, 139.69);
    Future<List<String>> listed() async => [for (final report in await car.yourReports()) report.id];

    final first = (await trip.reportHere(HazardType.crash, spot))!;
    final again = (await trip.reportHere(HazardType.crash, spot))!;
    final police = (await trip.reportHere(HazardType.police, spot))!;
    expect(await listed(), unorderedEquals([first.id, again.id, police.id]));
    expect(car.scene().mine, {first.id, again.id, police.id});

    expect(await car.takeBack(again.id), isNull);
    expect(await listed(), [police.id], reason: 'the same crash, reported twice, is gone altogether');
    expect(car.scene().hazards.map((h) => h.id), [police.id]);
    expect(await car.takeBack(again.id), contains('no longer'));

    final seen = HazardVote(deviceId: 'anna', kind: VoteKind.confirm, at: DateTime.now().toUtc(), distanceMeters: 100);
    hazards.receive([HazardEvent.vote('anna-saw', police.id, seen)]);
    expect(await listed(), isEmpty);
    expect(car.scene().mine, isEmpty);
    expect(await car.takeBack(police.id), contains('no longer'));
    expect(car.scene().hazards.map((h) => h.id), [police.id], reason: 'it is no longer yours alone');
  });

  testWidgets('a trip needs no screen, shows on one that opens, and outlives it', (tester) async {
    await start(tester);
    // The pretend maps have no file to read pictures from.
    final report = FlutterError.onError;
    FlutterError.onError = (e) => e.library == 'image resource service' ? null : report?.call(e);
    const to = LatLng(35.75, 139.69);
    expect(await tester.runAsync(() => trip.openDirections(to, 'The end of the road')), isTrue);
    expect(trip.directions.plan, isNotNull, reason: '${trip.directions.error} ${trip.directions.busy} ${trip.routeMap?.hasStreets}');
    trip.start(DriveSource.preview);
    await tester.pump(const Duration(seconds: 2));
    expect(trip.drive.progress!.alongMeters, greaterThan(0));

    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(412, 860);
    addTearDown(tester.view.reset);
    Widget phone(Widget screen) => MultiProvider(
      providers: [
        ChangeNotifierProvider<AppSettings>.value(value: settings),
        ChangeNotifierProvider<HazardRepository>.value(value: hazards),
        ChangeNotifierProvider<RegionStore>.value(value: regions),
        Provider<AppTrip?>.value(value: trip),
      ],
      child: MaterialApp(theme: AppTheme.dark(), home: screen),
    );
    await tester.pumpWidget(phone(const HomeScreen()));
    await work(tester);
    expect(trip.screen, isNotNull);
    expect(find.text('End'), findsOneWidget, reason: 'the phone shows the trip that is under way');

    // Closed on the phone: the car's trip goes on.
    final along = trip.drive.progress!.alongMeters;
    await tester.pumpWidget(phone(const SizedBox()));
    await tester.pump(const Duration(seconds: 1));
    expect(trip.screen, isNull);
    expect(trip.drive.active, isTrue);
    expect(trip.drive.progress!.alongMeters, greaterThan(along));

    // Back, while the car shows the trip too, only puts the phone away.
    await tester.pumpWidget(phone(const HomeScreen()));
    await work(tester);
    final car = PhoneTrip.of(trip)..connected(true);
    var left = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') left = true;
      return null;
    });
    await tester.binding.handlePopRoute();
    await work(tester);
    expect(left, isTrue);
    expect(trip.drive.active, isTrue);

    // Ended in the car with the screen up: the phone goes back to its map.
    await car.end();
    await work(tester);
    expect(find.text('End'), findsNothing);
    expect(trip.directions.isOpen, isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4)); // The map library's own timer.
    FlutterError.onError = report;
  });

  testWidgets('a stop is added, skipped and reached on the road', (tester) async {
    final road = _Road();
    await start(tester, locator: road);
    LatLng at(double lat) => LatLng(lat, 139.69);
    const label = 'The end of the road';
    Future<void> drive(double lat) async {
      road.go(at(lat));
      await tester.pump();
    }

    Future<void> doing(Future<bool> Function() change, {bool can = true}) async {
      expect(await tester.runAsync(change), can);
      await tester.pump();
    }

    road.here = at(35.61);
    await doing(() => trip.openDirections(at(35.75), label));
    trip.start(DriveSource.device);
    await drive(35.62);
    await doing(() => trip.addStop(TripStop(at(35.70), 'Shop')));
    expect(trip.drive.track!.stops.single.label, 'Shop', reason: 'guidance has the new way');
    expect(trip.drive.track!.plan.points.first.latitude, closeTo(35.62, 1e-3), reason: 'from where you are now');
    await doing(() => trip.addStop(TripStop(at(35.65), 'Fuel')));
    expect(trip.directions.places.map((p) => p.label), ['Fuel', 'Shop', label]);

    // One there is no way to leaves the trip as it was, still under way.
    await doing(() => trip.addStop(const TripStop(LatLng(35.65, 140.69), 'Far out')), can: false);
    expect(trip.directions.places.map((p) => p.label), ['Fuel', 'Shop', label]);
    expect(trip.drive.track!.stops, hasLength(2));

    await doing(trip.skipStop);
    expect(trip.drive.track!.stops.single.label, 'Shop');
    for (var lat = 35.63; lat < 35.7005; lat += 0.001) {
      await drive(lat);
    }
    expect(trip.drive.progress!.stopsDone, 1);
    expect(trip.directions.stops, isEmpty, reason: 'it is behind you');

    // Ended there, the way that is shown is the rest of it.
    trip.end();
    await tester.pump();
    expect(trip.directions.plan!.stops, isEmpty);
    expect(trip.directions.plan!.points.first.latitude, closeTo(35.70, 2e-3));
  });

  testWidgets('another way is on the map while you drive, and is taken by pressing it or turning into it', (tester) async {
    final report = FlutterError.onError;
    FlutterError.onError = (e) => e.library == 'image resource service' ? null : report?.call(e);
    final road = _Road()..here = const LatLng(35.615, 139.69);
    await start(tester, bypass: true, locator: road);
    await screen(tester);
    trip.directions.mode = TravelMode.car;
    Future<void> drive() async {
      await tester.runAsync(() => trip.openDirections(const LatLng(35.75, 139.69), 'The end of the road'));
      trip.start(DriveSource.device);
      road.go(const LatLng(35.6215, 139.69));
      await work(tester);
      await work(tester);
    }

    await drive();
    final sign = find.byType(OtherWaySign);
    expect(trip.ways.ways.single.label, startsWith('+'));
    expect(sign, findsOneWidget);
    expect(tester.getRect(sign).overlaps(tester.getRect(find.byType(DrivePuck)).deflate(12)), isFalse);
    await photo(tester, 'other-way');
    await tester.tap(sign);
    await work(tester);
    expect(trip.drive.track!.points, contains(const LatLng(35.6245, 139.696)));
    expect(trip.directions.plan, same(trip.drive.track!.plan), reason: 'the panel is about the same road');
    trip.end();
    await work(tester);

    // Turning into it says as much, without waiting to be told that it is off
    // the route.
    await drive();
    final plan = trip.ways.ways.single.plan;
    for (final lon in [139.6915, 139.6925, 139.6935, 139.695]) {
      road.go(LatLng(35.624 + (lon - 139.69) / 12, lon));
      await work(tester);
    }
    expect(trip.drive.track!.plan, same(plan));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
    FlutterError.onError = report;
  });

  testWidgets('a road that is reported blocked on the way is gone round, unless you say no', (tester) async {
    final report = FlutterError.onError;
    FlutterError.onError = (e) => e.library == 'image resource service' ? null : report?.call(e);
    final road = _Road()..here = const LatLng(35.605, 139.69);
    await start(tester, bypass: true, locator: road);
    final heard = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('holdfast/voice'), (call) async {
      if (call.method == 'say') heard.add(call.arguments as String);
      return true;
    });
    await screen(tester);
    await tester.runAsync(() => trip.openDirections(const LatLng(35.75, 139.69), 'The end of the road'));
    trip.start(DriveSource.device);
    road.go(const LatLng(35.6105, 139.69));
    await work(tester);
    heard.clear();

    // One person's word is shown, and nobody is sent round it.
    final tree = confirmed(HazardType.roadBlocked, const LatLng(35.64, 139.69));
    hazards.receive(tree.take(1));
    await work(tester);
    expect(trip.detours.offer, isNull);
    hazards.receive(tree.skip(1));
    await work(tester);
    expect(trip.detours.offer, isNotNull);
    expect(heard, [matches(r'^Road blocked in .* Going around takes \d+ minutes? longer\.$')]);
    expect(find.text('Road blocked ahead'), findsOneWidget);
    expect(find.textContaining('Going around takes'), findsOneWidget);
    expect(find.text('Go around'), findsOneWidget);
    expect(find.byType(OtherWaySign), findsNothing, reason: 'one thing at a time');
    await photo(tester, 'detour');

    // The car offers the same, and its answer counts for both.
    final car = PhoneTrip.of(trip);
    final scene = carNow(car.scene())['detour']! as Map;
    expect(scene['title'], 'Road blocked ahead');
    expect(scene['left'], inInclusiveRange(1000, 10000));
    await car.detour(go: false);
    await work(tester);
    expect(find.text('Go around'), findsNothing);
    await tester.pump(const Duration(seconds: 12));
    expect(trip.drive.track!.points, isNot(contains(const LatLng(35.6245, 139.696))));
    trip.end();
    await work(tester);

    // The next trip keeps out of it from the start.
    await tester.runAsync(() => trip.openDirections(const LatLng(35.75, 139.69), 'The end of the road'));
    expect(trip.directions.plan!.points, contains(const LatLng(35.6245, 139.696)));
    trip.directions.close();

    // With something on the other road too, nobody is sent there unasked.
    hazards.receive(gone());
    await tester.runAsync(() => trip.openDirections(const LatLng(35.75, 139.69), 'The end of the road'));
    trip.start(DriveSource.device);
    road.go(const LatLng(35.6105, 139.69));
    await work(tester);
    hazards.receive(confirmed(HazardType.flood, const LatLng(35.64, 139.696), id: 'rumour').take(1));
    hazards.receive(confirmed(HazardType.roadBlocked, const LatLng(35.63, 139.69), id: 'rocks'));
    await work(tester);
    expect(trip.detours.offer!.cost, endsWith('past another hazard: flood.'));
    expect(trip.detours.offer!.thinking, isNull);
    trip.end();
    hazards.receive([...gone(id: 'rumour'), ...gone(id: 'rocks')]);
    expect(trip.allHazards(), isEmpty);

    // Nobody says no.
    expect(trip.allHazards(), isEmpty);
    await work(tester);
    await tester.runAsync(() => trip.openDirections(const LatLng(35.75, 139.69), 'The end of the road'));
    trip.start(DriveSource.device);
    road.go(const LatLng(35.6105, 139.69));
    await work(tester);
    hazards.receive(confirmed(HazardType.powerLines, const LatLng(35.64, 139.69), id: 'wires'));
    await work(tester);
    expect(find.text('Go around'), findsOneWidget);
    await tester.pump(const Duration(seconds: 11));
    await work(tester);
    expect(trip.detours.offer, isNull);
    expect(trip.drive.track!.points, contains(const LatLng(35.6245, 139.696)));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
    FlutterError.onError = report;
  });

  testWidgets('home is set once, and is then two taps away', (tester) async {
    final report = FlutterError.onError;
    FlutterError.onError = (e) => e.library == 'image resource service' ? null : report?.call(e);
    final road = _Road()..here = const LatLng(35.61, 139.69);
    await start(tester, locator: road);
    final places = SavedPlaces.from(await SharedPreferences.getInstance());
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(412, 860);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<HazardRepository>.value(value: hazards),
          ChangeNotifierProvider<RegionStore>.value(value: regions),
          ChangeNotifierProvider<FavoritesStore>.value(value: await FavoritesStore.load()),
          ChangeNotifierProvider<SavedPlaces?>.value(value: places),
          Provider<AppTrip?>.value(value: trip),
        ],
        child: MaterialApp(theme: AppTheme.dark(), home: const HomeScreen()),
      ),
    );
    await work(tester);

    await tester.tap(find.byType(SearchBar));
    await work(tester);
    await tester.tap(find.text('Tap to set').first);
    await work(tester);
    expect(find.text('Where is home?'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'long r');
    await work(tester);
    await tester.tap(find.text('Long Road'));
    await work(tester);
    expect(places.home!.address, 'Long Road');
    expect(find.text('Home is Long Road.'), findsOneWidget);

    await tester.tap(find.byType(SearchBar));
    await work(tester);
    await tester.tap(find.text('Home'));
    await work(tester);
    expect(trip.directions.destinationLabel, 'Home');
    expect(trip.directions.plan, isNotNull);

    await tester.tap(find.text('Add a stop'));
    await work(tester);
    expect(find.text('Home'), findsWidgets, reason: 'saved places are offered as a stop too');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
    FlutterError.onError = report;
  });

  testWidgets('on the road a report goes at once, with thanks, and can be taken back', (tester) async {
    final report = FlutterError.onError;
    FlutterError.onError = (e) => e.library == 'image resource service' ? null : report?.call(e);
    final road = _Road()..here = const LatLng(35.61, 139.69);
    await start(tester, locator: road);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(412, 860);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<HazardRepository>.value(value: hazards),
          ChangeNotifierProvider<RegionStore>.value(value: regions),
          Provider<AppTrip?>.value(value: trip),
        ],
        child: MaterialApp(theme: AppTheme.dark(), home: const HomeScreen()),
      ),
    );
    await work(tester);
    await tester.runAsync(() => trip.openDirections(const LatLng(35.75, 139.69), 'The end of the road'));
    // How it is told is up to you.
    final heard = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('holdfast/voice'), (call) async {
      heard.add(call.method);
      return true;
    });
    settings.driveSound = DriveSound.tones;
    trip.start(DriveSource.device);
    road.go(const LatLng(35.62, 139.69));
    await work(tester);
    expect(heard, ['play']);

    await tester.tap(find.text('Report'));
    await work(tester);
    await tester.tap(find.text('Police'));
    // No countdown: the few milliseconds it takes to be kept.
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(tester.widget<ReportCheer>(find.byType(ReportCheer)).type, HazardType.police);
    expect(trip.allHazards().single.latitude, closeTo(35.62, 1e-3));
    await work(tester);
    await tester.tap(find.text('Take it back'));
    await work(tester);
    expect(trip.allHazards(), isEmpty);
    expect(find.byType(ReportCheer), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
    FlutterError.onError = report;
  });

  testWidgets('with no map on the phone the car says so', (tester) async {
    await start(tester, saved: false);
    final scene = PhoneTrip.of(trip).scene();
    expect(scene.says.headline, 'No map here yet');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the screens wait for somebody to look at them', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = Size.zero;
    addTearDown(tester.view.reset);
    var looking = false;
    somebodyLooking().then((_) => looking = true);
    await tester.pump();
    expect(looking, isFalse, reason: 'started by a car, with the phone in a pocket');
    tester.view.physicalSize = const Size(412, 860);
    await tester.pump();
    expect(looking, isTrue);
    debugDefaultTargetPlatformOverride = null;
  });
}

/// A device that is wherever the test puts it.
class _Road extends DeviceLocator {
  final _fixes = StreamController<Fix>.broadcast();
  LatLng here = const LatLng(0, 0);
  Fix get _fix => Fix(at: here, accuracyMeters: 5, source: FixSource.gps, time: DateTime.now());

  void go(LatLng to) {
    here = to;
    _fixes.add(_fix);
  }

  @override
  Stream<Fix> follow({Duration interval = const Duration(seconds: 1), bool ask = true}) => _fixes.stream;

  @override
  Future<LocateResult> gps() async => Located(_fix);
}

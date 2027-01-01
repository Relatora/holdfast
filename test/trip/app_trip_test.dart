import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/car_frame.dart' show carNow;
import 'package:holdfast/car/car_link.dart';
import 'package:holdfast/car/phone_trip.dart';
import 'package:holdfast/favorites/favorites_store.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/hazards/same_event.dart' show isYourSide;
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/navigation/closing.dart';
import 'package:holdfast/navigation/drive_controller.dart';
import 'package:holdfast/navigation/drive_deck.dart';
import 'package:holdfast/navigation/route_track.dart' show NavState, RouteTrack;
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/parking/parked_car.dart';
import 'package:holdfast/places/recent_places.dart';
import 'package:holdfast/places/saved_places.dart';
import 'package:holdfast/platform/somebody_looking.dart';
import 'package:holdfast/pois/opening_hours.dart';
import 'package:holdfast/regions/region_files.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/routing/directions_panel.dart';
import 'package:holdfast/routing/old_map.dart';
import 'package:holdfast/routing/router.dart' show Avoid, TravelMode;
import 'package:holdfast/routing/trip_stops.dart';
import 'package:holdfast/routing/usual_way.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/navigation/drive_view.dart' show DrivePuck, OtherWaySign;
import 'package:holdfast/navigation/report_cheer.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/traffic/road_cells.dart';
import 'package:holdfast/traffic/shared_speeds.dart';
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
  late ParkedCar parked;
  late File streets;

  /// The app as a car starts it: a saved area with one road, or with a way
  /// round the middle of it, and no screen.
  late SavedPlaces savedPlaces;
  late RecentPlaces recent;

  Future<void> start(
    WidgetTester tester, {
    bool saved = true,
    bool bypass = false,
    DeviceLocator? locator,
    List<Object?>? parking,
    List<Object>? pois,
    SharedSpeeds? speeds,
    FakeAreaServer? server,
    String made = '2026-12-24',
  }) async {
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
    streets = File('${folder.path}/streets')..writeAsBytesSync(pack.build());
    SharedPreferences.setMockInitialValues({
      'onboardingDismissed': true,
      'sawVehicleHint': true,
      if (saved) ...{
        'savedAreas':
            '{"areas": [{"id": "area-1", "name": "Tokyo", "lat": 35.68, "lon": 139.69, "km": 50, '
            '"squares": ["9-454-201"], "wanted": false, "bytes": 1010}], '
            '"squares": {"9-454-201": "${made}T00:00:00.000Z"}, "parts": {}, "overview": true}',
        'activeRegion': 'area-1',
      },
    });
    settings = await AppSettings.load();
    hazards = HazardRepository.sandbox(deviceId: 'me');
    final files = FakeFiles()
      ..streetsIn = streets.path
      ..sizeOf = (id) => id == 'overview' ? 45 : 1000;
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
    if (parking != null || pois != null) {
      files.saved['9-454-201'] = jsonEncode({'pois': pois ?? <Object>[], 'parking': ?parking});
    }
    regions = RegionStore(files: files, client: MockClient((r) async => await server?.handle(r) ?? http.Response('', 503)));
    await tester.runAsync(regions.load);
    parked = ParkedCar.from(await SharedPreferences.getInstance());
    trip = AppTrip(
      regions: regions,
      hazardRepo: hazards,
      settings: settings,
      locator: locator ?? DeviceLocator(),
      parked: parked,
      saved: savedPlaces = SavedPlaces.from(await SharedPreferences.getInstance()),
      recent: recent = RecentPlaces.from(await SharedPreferences.getInstance()),
      speeds: speeds,
    );
    addTearDown(() {
      trip.dispose();
      speeds?.dispose();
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

  testWidgets('where the phone leaves the car is where the car is, unless it was still moving', (tester) async {
    final road = _Road();
    await start(tester, locator: road);
    const lot = LatLng(35.65, 139.69), shop = LatLng(35.70, 139.69);
    // By way of the channel the car uses: it ends the app once it is answered.
    // The car's end of it says nothing back.
    const channel = MethodChannel('holdfast/car');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    final link = CarLink();
    await link.attach(PhoneTrip.of(trip));
    Future<void> plug(bool on) => tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall('connected', on)),
      (_) {},
    );
    Future<void> unplugAt(LatLng at, double speed) async {
      await plug(true);
      road.go(at, speed: speed);
      await plug(false);
    }

    await unplugAt(lot, 14);
    expect(parked.spot, isNull, reason: 'a loose cable on the highway');
    await unplugAt(lot, 0);
    expect(parked.spot!.at, lot);
    final prefs = await SharedPreferences.getInstance();
    expect(ParkedCar.from(prefs).spot!.at, lot, reason: 'written down by the time the car is answered');

    await plug(true);
    road.go(lot, speed: 0);
    expect(parked.spot, isNotNull, reason: 'plugged in, and not gone yet');
    road.go(shop, speed: 14);
    expect(parked.spot, isNull, reason: 'driven off, with no directions asked for');
    await plug(false);

    // Without a cable: only what you say yourself counts, and a bus ride
    // doesn't move the car.
    parked.park(lot);
    road.go(shop, speed: 14);
    expect(parked.spot!.at, lot);
    // Nor does a ride in somebody else's, from somewhere else.
    road.go(shop, speed: 0);
    await tester.runAsync(() => trip.openDirections(const LatLng(35.66, 139.7), 'Home', by: TravelMode.car));
    trip.start(DriveSource.device);
    road.go(shop, speed: 14);
    await tester.pump();
    trip.end();
    expect(parked.spot!.at, lot);
    // Directions by car from there do.
    road.go(lot, speed: 0);
    await tester.runAsync(() => trip.openDirections(shop, 'The shop', by: TravelMode.car));
    trip.start(DriveSource.device);
    for (var lat = 35.65; lat < 35.66; lat += 0.001) {
      road.go(LatLng(lat, 139.69), speed: 14);
      await tester.pump();
    }
    expect(parked.spot, isNull);
    trip.end();
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('the parking that was picked is where the car is, once you are there', (tester) async {
    final road = _Road()..here = const LatLng(35.62, 139.69);
    const shop = LatLng(35.70, 139.69), lot = LatLng(35.698, 139.69);
    await start(tester, locator: road, parking: [
      [lot.latitude, lot.longitude, 2, 40],
      [35.703, 139.69],
      [35.65, 139.69], // Too far to walk from.
    ]);
    final car = PhoneTrip.of(trip);
    await tester.runAsync(() => trip.openDirections(shop, 'The shop', by: TravelMode.car));
    await work(tester);
    List<Object?> choices() => (car.scene().trip!['parking']! as Map)['choices'] as List;
    expect([for (final c in choices()) (c! as Map)['title']], ['At the door', 'Parking lot', 'Parking lot']);
    expect(await tester.runAsync(() => car.park(1)), isNull);
    await work(tester);
    expect(trip.directions.parkedAt!.lot.wayIn, lot);
    expect(choices().map((c) => (c! as Map)['picked']), [false, true, false]);
    expect((choices()[1]! as Map)['detail'], endsWith('on foot, paid, 40 spaces'));
    expect(await tester.runAsync(() => car.park(9)), isNull, reason: 'a list from before the trip changed');

    trip.start(DriveSource.device);
    expect(car.scene().trip!['parking'], isNull, reason: 'on the road it is settled');
    expect(recent.all, [const TripStop(shop, 'The shop')], reason: 'not the parking for it');
    for (var lat = 35.62; lat < 35.698; lat += 0.002) {
      road.go(LatLng(lat, 139.69), speed: 14);
      await tester.pump();
    }
    expect(parked.spot, isNull);
    road.go(lot, speed: 0);
    await tester.pump();
    expect(trip.drive.progress!.state, NavState.arrived);
    expect(parked.spot!.at.latitude, closeTo(lot.latitude, 1e-4));
    // On foot from there, the car stays behind.
    parked.note('Level 3');
    road.go(shop, speed: 1);
    await tester.pump();
    expect(parked.spot!.note, 'Level 3');
    trip.end();
  });

  group('a place that will be closed', () {
    const from = LatLng(35.62, 139.69), shop = LatLng(35.70, 139.69), clinic = LatLng(35.65, 139.69);
    Map<String, Object> place(String name, LatLng at, String hours, {String cat = 'hardware', String? amenity}) => {
      'id': 'n${name.length}', 'cat': cat, 'name': name, 'lat': at.latitude, 'lon': at.longitude, //
      'tags': {'opening_hours': hours, 'amenity': ?amenity},
    };
    late _Road road;

    /// Until the hours of every place have been looked up, on another thread.
    Future<void> read(WidgetTester tester) async {
      do {
        await work(tester);
      } while (trip.closings.isReading);
    }

    /// The way to [to] is open, and its hours have been looked up.
    Future<void> open(WidgetTester tester, List<Object> pois, {LatLng to = shop, String name = 'The shop'}) async {
      road = _Road()..here = from;
      await start(tester, locator: road, pois: pois);
      await tester.runAsync(() => trip.openDirections(to, name, by: TravelMode.car));
      await read(tester);
      expect(trip.directions.plan, isNotNull);
    }

    testWidgets('is asked about, and gone to when nobody says no', (tester) async {
      await open(tester, [place('The shop', shop, 'off')]);
      trip.start(DriveSource.device);
      expect(trip.drive.active, isFalse);
      expect(trip.closings.question!.closed.title, 'The shop will be closed');
      // Pressed again, it is still the same question.
      trip.start(DriveSource.device);
      await tester.pump(const Duration(seconds: 9));
      expect(trip.drive.active, isFalse);
      await tester.pump(const Duration(seconds: 2));
      expect(trip.drive.active, isTrue);
      expect(trip.closings.question, isNull);
      road.go(const LatLng(35.63, 139.69), speed: 14);
      await tester.pump();
      expect(trip.closings.question, isNull, reason: 'that has been answered');
      trip.end();

      // The next trip is another one.
      trip.start(DriveSource.device);
      expect(trip.closings.question, isNotNull);
      trip.closings.decline();
      expect(trip.drive.active, isFalse);
      expect(trip.directions.isOpen, isTrue, reason: 'you may want to leave later, or go somewhere else');
      await tester.pump(const Duration(seconds: 20));
      expect(trip.drive.active, isFalse);
    });

    testWidgets('closing the directions or going elsewhere starts nothing', (tester) async {
      await open(tester, [place('The shop', shop, 'off')]);
      trip.start(DriveSource.device);
      trip.directions.close();
      expect(trip.closings.question, isNull);
      await tester.pump(const Duration(seconds: 20));
      expect(trip.drive.active, isFalse);

      await tester.runAsync(() => trip.openDirections(shop, 'The shop', by: TravelMode.car));
      await read(tester);
      trip.start(DriveSource.device);
      expect(trip.closings.question, isNotNull);
      await tester.runAsync(() => trip.openDirections(clinic, 'Somewhere', by: TravelMode.car));
      await work(tester);
      expect(trip.closings.question, isNull);
      await tester.pump(const Duration(seconds: 20));
      expect(trip.drive.active, isFalse);
    });

    testWidgets('the walk from the parking is not asked about again', (tester) async {
      road = _Road()..here = from;
      const lot = LatLng(35.698, 139.69);
      await start(tester, locator: road, pois: [place('The shop', shop, 'off')], parking: [
        [lot.latitude, lot.longitude, 2, 40],
      ]);
      await tester.runAsync(() => trip.openDirections(shop, 'The shop', by: TravelMode.car));
      await read(tester);
      await tester.runAsync(() => PhoneTrip.of(trip).park(1));
      await read(tester);
      trip.start(DriveSource.device);
      expect(trip.closings.question!.closed.place.label, 'The shop');
      trip.closings.accept();
      for (var lat = 35.62; lat < 35.698; lat += 0.004) {
        road.go(LatLng(lat, 139.69), speed: 14);
        await tester.pump();
      }
      road.go(lot, speed: 0);
      await tester.pump();
      expect(trip.drive.progress!.state, NavState.arrived);

      trip.end();
      expect(trip.directions.walkFromParking(lot), isNotNull);
      trip.start(DriveSource.device, toDoor: true);
      expect(trip.drive.active, isTrue);
      for (final lat in [35.6983, 35.6986, 35.699]) {
        road.go(LatLng(lat, 139.69), speed: 1);
        await tester.pump(const Duration(seconds: 1));
        expect(trip.closings.question, isNull);
      }
      trip.end();
    });

    testWidgets('a report that comes in while it waits changes the way, not the question', (tester) async {
      await open(tester, [place('The shop', shop, 'off')]);
      trip.start(DriveSource.device);
      final asked = trip.closings.question, plan = trip.directions.plan;
      await tester.pump(const Duration(seconds: 4));
      await tester.runAsync(() async => trip.directions.updateAvoid([const Avoid(LatLng(35.66, 139.75), 200)]));
      await work(tester);
      expect(trip.directions.plan, isNot(same(plan)));
      expect(trip.closings.question, same(asked));
      await tester.pump(const Duration(seconds: 7));
      expect(trip.drive.active, isTrue);
      expect(trip.drive.track!.plan, same(trip.directions.plan));
      trip.end();
    });

    testWidgets('a preview that starts while it waits is all that starts', (tester) async {
      await open(tester, [place('The shop', shop, 'off')]);
      trip.start(DriveSource.device);
      trip.start(DriveSource.preview);
      expect(trip.closings.question, isNull);
      await tester.pump(const Duration(seconds: 12));
      expect(trip.drive.preview, isTrue);
      trip.end();
    });

    testWidgets('a preview goes there', (tester) async {
      await open(tester, [place('The shop', shop, 'off')]);
      trip.start(DriveSource.preview);
      expect(trip.drive.active, isTrue);
      expect(trip.closings.question, isNull);
      trip.end();
    });

    for (final (what, hours, name) in [
      ('an open place', '24/7', 'The shop'),
      ('hours that can\'t be read', 'sunrise-sunset', 'The shop'),
      ('the bank next door', 'off', 'The bank'),
    ]) {
      testWidgets('nothing is asked because of $what', (tester) async {
        await open(tester, [place(name, shop, hours)]);
        trip.start(DriveSource.device);
        expect(trip.drive.active, isTrue);
        await tester.pump(const Duration(seconds: 40));
        road.go(const LatLng(35.63, 139.69), speed: 14);
        await tester.pump();
        expect(trip.closings.question, isNull);
        trip.end();
      });
    }

    for (final (cat, amenity, asks) in [
      ('medical', 'hospital', false),
      ('shelter', 'community_centre', false),
      ('medical', 'clinic', true),
      ('medical', 'pharmacy', true),
    ]) {
      testWidgets('a $amenity is ${asks ? 'asked about' : 'never called closed'}', (tester) async {
        await open(tester, [place('The shop', shop, 'off', cat: cat, amenity: amenity)]);
        trip.start(DriveSource.device);
        expect(trip.drive.active, !asks);
        expect(trip.closings.question, asks ? isNotNull : isNull);
        asks ? trip.closings.decline() : trip.end();
        await tester.pump(const Duration(seconds: 1)); // The buzz has two halves.
      });
    }

    testWidgets('a stop on the way counts too, and the car asks the same', (tester) async {
      await open(tester, [place('The shop', shop, 'off'), place('A clinic', clinic, 'off', cat: 'medical')]);
      await tester.runAsync(() => trip.addStop(const TripStop(clinic, 'A clinic')));
      await read(tester);
      final car = PhoneTrip.of(trip);
      expect(await car.start(), isNull);
      final asks = carNow(car.scene())['closing']! as Map;
      expect(asks['title'], 'A clinic will be closed');
      expect(asks['detail'], endsWith('The shop will be closed too.'));
      expect(asks['underWay'], isFalse);
      expect(asks['left'], inInclusiveRange(8000, 10000));
      await car.closing(go: true);
      expect(trip.drive.active, isTrue);
      expect(carNow(car.scene())['closing'], isNull);
      await car.end();

      await tester.runAsync(() => trip.openDirections(shop, 'The shop', by: TravelMode.car));
      await read(tester);
      await car.start();
      await car.closing(go: false);
      expect(trip.drive.active, isFalse);
      expect(trip.directions.isOpen, isFalse, reason: 'the car has left its page about the trip');
      await tester.pump(const Duration(seconds: 20));
    });

    testWidgets('on the road, a delay that makes it too late is said once', (tester) async {
      await open(tester, const []);
      var now = DateTime(2026, 12, 28, 16);
      final told = <String>[];
      final watch = ClosingWatch(
        drive: trip.drive,
        directions: trip.directions,
        hoursOf: (_, _) async => OpeningHours.parse('Mo-Fr 09:00-17:00'),
        trackOf: RouteTrack.new,
        end: trip.end,
        now: () => now,
        onAsk: (question) => told.add(question.closed.title),
      );
      addTearDown(watch.dispose);
      trip.directions.learn(const []);
      await tester.runAsync(() => trip.openDirections(shop, 'The shop', by: TravelMode.car));
      await work(tester);
      var gone = false;
      watch.setOff(() => gone = true);
      expect(gone, isTrue, reason: 'it is open until five');
      trip.start(DriveSource.device);
      road.go(const LatLng(35.63, 139.69), speed: 14);
      await tester.pump();
      expect(watch.question, isNull);

      now = DateTime(2026, 12, 28, 16, 59);
      road.go(const LatLng(35.631, 139.69), speed: 1);
      await tester.pump();
      expect(watch.question!.underWay, isTrue);
      expect(watch.question!.closed.opens, DateTime(2026, 12, 29, 9));
      await tester.pump(const Duration(seconds: 11));
      expect(watch.question, isNull);
      expect(trip.drive.active, isTrue, reason: 'no answer is to drive on');
      now = DateTime(2026, 12, 28, 17, 30);
      road.go(const LatLng(35.632, 139.69), speed: 1);
      await tester.pump();
      expect(told, ['The shop will be closed']);
      trip.end();
    });

    for (final (name, size, letters) in [('phone', const Size(400, 860), 1.0), ('small', const Size(360, 640), 1.3)]) {
      testWidgets('the panel says so before Go, and asks after it ($name)', (tester) async {
        const shopName = 'Riverside Garden Centre';
        await open(tester, [place(shopName, shop, 'off')], name: shopName);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = letters;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await ownLetters(tester);
        await tester.pumpWidget(
          ChangeNotifierProvider<AppSettings>.value(
            value: settings,
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: ListenableBuilder(
                    listenable: trip.closings,
                    builder: (context, _) => DirectionsPanel(
                      directions: trip.directions,
                      closings: trip.closings,
                      onStepTap: (_) {},
                      onGo: () => trip.start(DriveSource.device),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(find.text('$shopName will be closed when you arrive.'), findsOneWidget);

        await tester.tap(find.text('Go'));
        await tester.pump(const Duration(milliseconds: 600));
        expect(trip.drive.active, isFalse);
        expect(find.text('$shopName will be closed'), findsOneWidget);
        expect(find.text('Go'), findsNothing);
        await tester.pump(const Duration(seconds: 4));
        await photo(tester, 'closed-asks-$name');
        await tester.tap(find.text('Cancel'));
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.text('Go'), findsOneWidget);

        await tester.tap(find.text('Go'));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.tap(find.text('Continue'));
        await tester.pump(const Duration(milliseconds: 600));
        expect(trip.drive.active, isTrue);
        trip.end();
        await tester.pumpWidget(const SizedBox());
      });
    }

    test('the clocks of far places may differ', () {
      const sarnia = LatLng(42.97, -82.4);
      expect(ClosingWatch.hoursApart(sarnia, const LatLng(42.98, -81.7)), 0);
      expect(ClosingWatch.hoursApart(sarnia, const LatLng(41.88, -87.63)), 1);
      expect(ClosingWatch.hoursApart(sarnia, const LatLng(49.28, -123.12)), 3);
      expect(ClosingWatch.hoursApart(const LatLng(-17, 179), const LatLng(-17, -179)), 1);
    });

    testWidgets('arriving as it opens is on time', (tester) async {
      await open(tester, const []);
      Future<bool> asks(DateTime now, String hours) async {
        final watch = ClosingWatch(
          drive: trip.drive,
          directions: trip.directions,
          hoursOf: (_, _) async => OpeningHours.parse(hours),
          trackOf: RouteTrack.new,
          end: () {},
          now: () => now,
        );
        await tester.runAsync(() => trip.openDirections(shop, 'The shop', by: TravelMode.car));
        await work(tester);
        watch.setOff(() {});
        final asked = watch.question != null;
        watch.dispose();
        return asked;
      }

      final opens = DateTime(2026, 12, 28, 9), drive = trip.directions.plan!.duration;
      expect(await asks(opens.subtract(drive + const Duration(minutes: 3)), 'Mo-Fr 09:00-17:00'), isFalse);
      expect(await asks(opens.subtract(drive + const Duration(minutes: 30)), 'Mo-Fr 09:00-17:00'), isTrue);
    });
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

  testWidgets('slow roads are on the way before you set off, and count; your own drive is told after a yes', (tester) async {
    final report = FlutterError.onError;
    FlutterError.onError = (e) => e.library == 'image resource service' ? null : report?.call(e);
    final road = _Road()..here = const LatLng(35.605, 139.69);
    var slow = <String, Map<String, double>>{};
    final told = <Object?>[];
    final speeds = SharedSpeeds(
      gate: NetworkGate(),
      server: 'http://test',
      client: MockClient((r) async {
        if (r.method == 'POST') told.add(jsonDecode(r.body));
        return http.Response(r.method == 'POST' ? '' : jsonEncode({'slow': slow}), 200);
      }),
    );
    await start(tester, locator: road, speeds: speeds);
    await screen(tester);
    trip.directions.mode = TravelMode.car;
    const to = LatLng(35.655, 139.69);
    await tester.runAsync(() => trip.openDirections(to, 'The end of the road'));
    final cells = roadCells(RouteTrack(trip.directions.plan!));
    slow = {
      cells.first.square: {
        for (final (i, cell) in cells.indexed)
          if (i > 3 && i < 9) cell.road: i < 6 ? 0.5 : 0.2,
      },
    };
    await work(tester);
    await work(tester);
    expect(find.textContaining('min longer than usual'), findsOneWidget);
    expect(find.text('Warn others of slow roads as you drive?'), findsOneWidget);
    await photo(tester, 'slow-plan');

    // Looking away is no answer, and leaves the question.
    Future<void> ask() async {
      await tester.ensureVisible(find.text('See how'));
      await tester.tap(find.text('See how'));
      await work(tester);
    }

    await ask();
    await photo(tester, 'slow-ask');
    await tester.tapAt(const Offset(5, 5));
    await work(tester);
    expect(settings.shareSpeed, isNull);
    await ask();
    await tester.tap(find.text('Share'));
    await work(tester);
    expect(settings.shareSpeed, isTrue);
    expect(find.text('Warn others of slow roads as you drive?'), findsNothing);

    trip.start(DriveSource.device);
    road.go(const LatLng(35.615, 139.69));
    await work(tester);
    await work(tester);
    expect(find.textContaining('Slow traffic in'), findsOneWidget);
    await photo(tester, 'slow-drive');
    expect(trip.drive.track!.totalSeconds, greaterThan(trip.drive.track!.usualSecondsAt(trip.drive.track!.length) + 120));
    trip.end();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
    FlutterError.onError = report;
  });

  testWidgets('a jam reported on the way is on your side of the road, whatever road it is', (tester) async {
    final road = _Road()..here = const LatLng(35.61, 139.69);
    await start(tester, locator: road);
    trip.directions.mode = TravelMode.car;
    await tester.runAsync(() => trip.openDirections(const LatLng(35.75, 139.69), 'The end of the road'));
    trip.start(DriveSource.device);
    road.go(const LatLng(35.62, 139.69));
    await tester.pump();
    final jam = (await trip.reportHere(HazardType.trafficJam, const LatLng(35.62, 139.69)))!;
    final crash = (await trip.reportHere(HazardType.crash, const LatLng(35.62, 139.69)))!;
    expect(isYourSide(jam, 0), isTrue);
    expect(isYourSide(jam, 180), isFalse);
    expect(isYourSide(crash, 180), isTrue, reason: 'one blocks both, unless the road is divided');
    expect(trip.traffic.on(trip.drive.track), isNotEmpty);
    trip.end();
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

  testWidgets('a trip is remembered once it sets off, and what is added on the road', (tester) async {
    final road = _Road()..here = const LatLng(35.61, 139.69);
    await start(tester, locator: road);
    const shop = TripStop(LatLng(35.75, 139.69), 'The shop'), fuel = TripStop(LatLng(35.70, 139.69), 'Fuel');
    await tester.runAsync(() => trip.openDirections(shop.at, shop.label));
    await work(tester);
    expect(recent.all, isEmpty, reason: 'looking at the way is not going');
    trip.start(DriveSource.preview);
    trip.end();
    expect(recent.all, isEmpty, reason: 'nor is a preview');
    trip.start(DriveSource.device, toDoor: true);
    trip.end();
    expect(recent.all, isEmpty, reason: 'nor the last steps from the parking');
    trip.start(DriveSource.device);
    expect(recent.all, [shop]);
    road.go(const LatLng(35.62, 139.69));
    await tester.pump();
    await tester.runAsync(() => trip.addStop(fuel));
    await tester.pump();
    expect(recent.all, [shop, fuel]);
    trip.end();

    // The car has them too, and can take one off.
    final car = PhoneTrip.of(trip);
    final [first, _] = (await tester.runAsync(car.recent))!;
    expect(first.title, 'The shop');
    await car.forget(first.id);
    expect(recent.all, [fuel]);
  });

  for (final (name, size, letters, theme) in [
    ('phone', const Size(400, 860), 1.0, AppTheme.light()),
    ('small', const Size(360, 640), 1.3, AppTheme.dark()),
    ('wide', const Size(1280, 760), 1.0, AppTheme.dark()),
  ]) {
    testWidgets('going again is two taps from the map ($name)', (tester) async {
      final report = FlutterError.onError;
      FlutterError.onError = (e) => e.library == 'image resource service' ? null : report?.call(e);
      await start(tester, locator: _Road()..here = const LatLng(35.61, 139.69));
      recent.remember(const [
        TripStop(LatLng(35.66, 139.69), 'Garden'),
        TripStop(LatLng(35.68, 139.69), 'The hardware store on the corner of Long Road and Side Road'),
        TripStop(LatLng(35.70, 139.69), 'Library'),
        TripStop(LatLng(35.75, 139.69), 'The shop'),
      ]);
      savedPlaces.save(const SavedPlace(kind: PlaceKind.home, name: 'Home', at: LatLng(35.64, 139.69), address: 'Long Road'));
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = letters;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await ownLetters(tester);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppSettings>.value(value: settings),
            ChangeNotifierProvider<HazardRepository>.value(value: hazards),
            ChangeNotifierProvider<RegionStore>.value(value: regions),
            ChangeNotifierProvider<FavoritesStore>.value(value: await FavoritesStore.load()),
            ChangeNotifierProvider<SavedPlaces?>.value(value: savedPlaces),
            ChangeNotifierProvider<RecentPlaces?>.value(value: recent),
            Provider<AppTrip?>.value(value: trip),
          ],
          child: MaterialApp(theme: theme, home: const HomeScreen()),
        ),
      );
      await work(tester);
      await tester.tap(find.byType(SearchBar));
      await work(tester);
      await photo(tester, 'recent-$name');
      expect(find.text('Recent trips'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove Library'));
      await work(tester);
      await photo(tester, 'recent-$name-sure');
      await tester.tap(find.text('Keep'));
      await work(tester);
      await tester.enterText(find.byType(TextField).last, 'lib');
      await work(tester);
      await photo(tester, 'recent-$name-typed');
      await tester.tap(find.text('Library'));
      await work(tester);
      expect(trip.directions.destinationLabel, 'Library');
      expect(trip.directions.plan, isNotNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
      FlutterError.onError = report;
    });
  }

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

  for (final (size, letters) in const [(Size(412, 860), 1.0), (Size(360, 640), 1.3)]) {
    testWidgets('on the road the places still ahead are dragged into another order (${size.width})', (tester) async {
      final road = _Road()..here = const LatLng(35.61, 139.69);
      await start(tester, locator: road);
      await ownLetters(tester);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      addTearDown(tester.view.reset);
      const shop = TripStop(LatLng(35.66, 139.69), 'Shop'), sam = TripStop(LatLng(35.70, 139.69), "Sam's house");
      const end = TripStop(LatLng(35.75, 139.69), 'The end of the road');
      await tester.runAsync(() => trip.openDirections(end.at, end.label));
      await tester.runAsync(() => trip.setPlaces(const [sam, shop, end]));
      await work(tester);
      trip.start(DriveSource.device);
      road.go(const LatLng(35.62, 139.69));
      await work(tester);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppSettings>.value(
          value: settings,
          child: MaterialApp(
            theme: AppTheme.dark(),
            builder: (context, child) => MediaQuery.withClampedTextScaling(minScaleFactor: letters, child: child!),
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: ListenableBuilder(
                  listenable: trip.directions,
                  builder: (context, _) => DriveDeck(
                    drive: trip.drive,
                    destination: trip.directions.destinationLabel,
                    hazards: const [],
                    onEnd: () {},
                    onAnswer: (_, _) {},
                    onReport: () {},
                    onAddStop: () {},
                    onSkipStop: trip.skipStop,
                    places: trip.directions.places,
                    onPlaces: trip.setPlaces,
                    onBestOrder: trip.findQuickestOrder,
                    sooner: trip.directions.saved,
                    working: trip.directions.busy,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await work(tester);

      await tester.tap(find.text('Steps'));
      await work(tester);
      await tester.ensureVisible(find.text('Change the order'));
      await tester.tap(find.text('Change the order'));
      await work(tester);
      await photo(tester, 'order-road-${size.width.round()}');
      expect(find.bySemanticsLabel('Starts at'), findsNothing, reason: 'you are on your way');
      Future<void> settle() async {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await work(tester);
      }

      await tester.timedDrag(
        find.byIcon(Icons.drag_handle_rounded).first,
        const Offset(0, 60),
        const Duration(milliseconds: 500),
      );
      await settle();
      expect(trip.directions.places, [shop, sam, end]);
      expect(trip.drive.track!.stops.map((s) => s.label), ['Shop', "Sam's house"]);
      expect(trip.drive.active, isTrue, reason: 'the trip goes on');

      await tester.runAsync(() => trip.setPlaces(const [sam, shop, end]));
      await settle();
      await tester.tap(find.text('Best order'));
      await settle();
      expect(trip.directions.places, [shop, sam, end]);
      expect(find.textContaining('The quickest order,'), findsOneWidget);

      await tester.tap(find.byTooltip("Take out Sam's house"));
      await settle();
      expect(trip.directions.places, [shop, end]);
      await tester.tap(find.byTooltip('Take out Shop'));
      await settle();
      expect(find.byIcon(Icons.drag_handle_rounded), findsNothing, reason: 'one place has no order');
      expect(find.text('End'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });
  }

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

  for (final (made, old) in [('2026-12-24', true), ('2026-12-27', false)]) {
    testWidgets('a map of $made without a traffic light ${old ? 'is too old for them' : 'is of a place without'}', (
      tester,
    ) async {
      await start(tester, made: made);
      await tester.runAsync(() => trip.openDirections(const LatLng(35.75, 139.69), 'Home', by: TravelMode.walk));
      await screen(tester);
      expect(find.byType(DirectionsPanel), findsOneWidget);
      expect(find.byType(OldMapNote), findsNothing, reason: 'on foot it does not matter');
      trip.directions.setMode(TravelMode.car);
      await work(tester);
      expect(find.byType(OldMapNote), old ? findsOneWidget : findsNothing);
      // The pretend server never answers.
      expect(find.textContaining('The map server can\'t be reached'), old ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 40));
    });
  }

  testWidgets('a trip starts the way the settings say, whatever the one before was', (tester) async {
    const home = LatLng(35.61, 139.69), shop = LatLng(35.70, 139.69), lot = LatLng(35.698, 139.69);
    final road = _Road()..here = home;
    await start(tester, locator: road, parking: [
      [lot.latitude, lot.longitude, 1],
    ]);
    var internet = true;
    trip.hasInternet = () async => internet;
    Future<TravelMode> open(LatLng to, {TravelMode? by}) async {
      await tester.runAsync(() => trip.openDirections(to, 'There', by: by));
      expect(trip.directions.plan!.mode, trip.directions.mode);
      return trip.directions.mode;
    }

    // There, on foot from the parking to the door, and home: that is a drive.
    expect(await open(shop), TravelMode.car);
    expect(trip.directions.parkedAt, isNull);
    trip.directions.park(trip.directions.parking.single);
    trip.start(DriveSource.device);
    road.go(lot, speed: 0);
    await tester.pump();
    trip.end();
    expect(trip.directions.walkFromParking(lot)!.mode, TravelMode.walk);
    trip.directions.close();
    expect(await open(home), TravelMode.car);
    expect(trip.directions.why, isNull);

    internet = false;
    expect(await open(shop), TravelMode.walk);
    expect(trip.directions.why, contains('no internet'));
    expect(await open(shop, by: TravelMode.car), TravelMode.car);
    expect(trip.directions.why, isNull);
    settings.usualWay = UsualWay.car;
    expect(await open(shop), TravelMode.car);
    expect(trip.directions.why, isNull);
    internet = true;
    settings.usualWay = UsualWay.bike;
    expect(await open(shop), TravelMode.bike);

    // A slow look at the connection doesn't overtake the next tap.
    settings.usualWay = UsualWay.automatic;
    await tester.runAsync(() async {
      final slow = Completer<bool>();
      trip.hasInternet = () => slow.future;
      final first = trip.openDirections(home, 'First');
      await trip.openDirections(shop, 'Second', by: TravelMode.walk);
      slow.complete(true);
      await first;
    });
    expect((trip.directions.destinationLabel, trip.directions.mode), ('Second', TravelMode.walk));
    trip.hasInternet = () async => internet;

    settings
      ..usualWay = UsualWay.automatic
      ..parkFirst = true;
    await open(shop);
    expect(trip.directions.parkedAt!.lot.wayIn, lot);
    expect(trip.drive.active, isFalse, reason: 'picked, not set off');
    // In the car it is picked just so, and the door is there to choose.
    final car = PhoneTrip.of(trip);
    List<Object?> picked() => [
      for (final c in (car.scene().trip!['parking']! as Map)['choices'] as List) (c as Map)['picked'],
    ];
    final id = car.list.offer('shop', const TripStop(shop, 'The shop'), detail: '', icon: 'address').id;
    expect(await tester.runAsync(() => car.plan(id)), isNull);
    expect(picked(), [false, true]);
    expect(trip.drive.active, isFalse);
    expect(await tester.runAsync(() => car.park(0)), isNull);
    expect(picked(), [true, false]);
    // Asked for out loud it starts at once: to the shop, as nobody saw a choice.
    expect(await tester.runAsync(() => car.go(id)), isNull);
    expect((trip.drive.active, trip.directions.destination, trip.directions.parkedAt), (true, shop, null));
    trip.end();
    // At home there is a place for the car.
    savedPlaces.save(const SavedPlace(kind: PlaceKind.home, name: 'Home', at: shop));
    await open(shop);
    expect(trip.directions.parkedAt, isNull);
    final again = await tester.runAsync(AppSettings.load);
    expect((again!.usualWay, again.parkFirst), (UsualWay.automatic, true));
  });

  testWidgets('an updated map is used by the trip being set up, and not by the one under way', (tester) async {
    final server = FakeAreaServer()
      ..squares['35.6800'] = ['9-454-201']
      ..state['9-454-201'] = 'ready';
    await start(tester, server: server);
    await tester.runAsync(() => trip.openDirections(const LatLng(35.75, 139.69), 'Home', by: TravelMode.car));
    final before = trip.directions.plan!.duration;

    /// The road is the same one, with another speed limit.
    Future<void> update(int day, int limit) async {
      final pack = PackBuilder()..shared = {};
      pack.edge(pack.vertex(35.60, 139.69), pack.vertex(35.76, 139.69), name: 'Long Road', maxSpeed: limit);
      streets.writeAsBytesSync(pack.build());
      server.builtAt['9-454-201'] = DateTime.utc(2026, 12, day);
      unawaited(regions.refreshHosted());
      await work(tester);
      expect(regions.updateAvailable(regions.activeRegion!), isTrue);
      unawaited(regions.update(regions.activeRegion!));
      await work(tester);
      expect(regions.updateAvailable(regions.activeRegion!), isFalse);
    }

    await update(26, 10);
    final slow = trip.directions.plan!.duration;
    expect(slow, greaterThan(before * 2));
    expect(trip.directions.destinationLabel, 'Home');
    expect(trip.directions.busy, isFalse);

    trip.start(DriveSource.preview);
    await update(27, 100);
    expect(trip.directions.plan!.duration, slow);
    trip.end();
  });
}

/// A device that is wherever the test puts it.
class _Road extends DeviceLocator {
  final _fixes = StreamController<Fix>.broadcast();
  LatLng here = const LatLng(0, 0);
  double? _speed;
  Fix get _fix => Fix(at: here, accuracyMeters: 5, source: FixSource.gps, time: DateTime.now(), speedMps: _speed);

  void go(LatLng to, {double? speed}) {
    here = to;
    _speed = speed;
    _fixes.add(_fix);
    notifyListeners();
  }

  @override
  Fix? get last => _fix;

  @override
  Fix? recent({Duration maxAge = const Duration(minutes: 2)}) => _fix;

  @override
  Stream<Fix> follow({Duration interval = const Duration(seconds: 1), bool ask = true}) => _fixes.stream;

  @override
  Future<LocateResult> gps() async => Located(_fix);
}

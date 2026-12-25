import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/phone_trip.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/navigation/drive_controller.dart';
import 'package:holdfast/platform/somebody_looking.dart';
import 'package:holdfast/regions/region_files.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/trip/app_trip.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../areas/area_fakes.dart';
import '../routing/pack_builder.dart';

void main() {
  late AppSettings settings;
  late HazardRepository hazards;
  late RegionStore regions;
  late AppTrip trip;

  /// The app as a car starts it: a saved area with one road, and no screen.
  Future<void> start(WidgetTester tester, {bool saved = true}) async {
    final folder = Directory.systemTemp.createTempSync('holdfast');
    addTearDown(() => folder.deleteSync(recursive: true));
    final pack = PackBuilder()..shared = {};
    pack.edge(pack.vertex(35.60, 139.69), pack.vertex(35.76, 139.69), name: 'Long Road');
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
    trip = AppTrip(regions: regions, hazardRepo: hazards, settings: settings, locator: DeviceLocator());
    addTearDown(() {
      trip.dispose();
      hazards.dispose();
      regions.dispose();
    });
  }

  Future<void> work(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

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

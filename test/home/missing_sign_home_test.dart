import 'dart:async';
import 'dart:io';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/navigation/road_sign_view.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/reputation/my_reporting_screen.dart';
import 'package:holdfast/routing/road_signs.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/trip/app_trip.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart' hide Router;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../areas/area_fakes.dart';
import '../photo.dart';
import '../routing/pack_builder.dart';

const _corner = LatLng(35.68, 139.69);
LatLng _off(double east, [double north = 0]) =>
    const Distance().offset(const Distance().offset(_corner, east, 90), north, 0);

/// Two streets that cross in the middle of the saved area.
PackBuilder _streets() {
  final b = PackBuilder()..shared = {};
  int v(double east, [double north = 0]) => b.vertex(_off(east, north).latitude, _off(east, north).longitude);
  final mid = v(0);
  b
    ..edge(v(-900), mid, name: 'Chuo-dori', cls: RoadClass.secondary)
    ..edge(mid, v(900), name: 'Chuo-dori', cls: RoadClass.secondary)
    ..edge(v(0, 900), mid, name: 'Edo-dori')
    ..edge(mid, v(0, -900), name: 'Edo-dori');
  return b;
}

/// A phone that is where the test says.
class _Road extends DeviceLocator {
  final fixes = StreamController<Fix>.broadcast(sync: true);

  @override
  Stream<Fix> follow({Duration interval = const Duration(seconds: 1), bool ask = true}) => fixes.stream;
}

/// Adding a light or a stop sign that the map lacks, on the whole map screen:
/// from the road with one tap, and by pressing on the map.
void main() {
  for (final (look, size, theme, letters) in [
    ('phone', const Size(400, 860), AppTheme.dark(), 1.0),
    ('small', const Size(360, 640), AppTheme.light(), 1.3),
    ('night', const Size(400, 860), AppTheme.nightVision(), 1.0),
    ('windows', const Size(1280, 760), AppTheme.light(), 1.0),
  ]) {
    testWidgets('a missing sign is added and taken back ($look)', (tester) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await ownLetters(tester);
      final folder = Directory.systemTemp.createTempSync('holdfast');
      addTearDown(() => folder.deleteSync(recursive: true));
      final pack = _streets().build();
      final streets = File('${folder.path}/streets')..writeAsBytesSync(pack);
      const square = '9-454-201';
      SharedPreferences.setMockInitialValues({
        'onboardingDismissed': true,
        'batterySaver': true,
        'shareSpeedAsked': true,
        'savedAreas':
            '{"areas": [{"id": "area-1", "name": "Tokyo", "lat": 35.68, "lon": 139.69, "km": 25, '
            '"squares": ["$square"], "wanted": false, "bytes": 1010}], '
            '"squares": {"$square": "2026-12-28T00:00:00.000Z"}, "parts": {}, "overview": true}',
        'activeRegion': 'area-1',
      });
      final settings = await AppSettings.load();
      settings.sawVehicleHint = true;
      final locator = _Road(), hazards = HazardRepository.sandbox(deviceId: 'me');
      final files = FakeFiles()
        ..saved[square] = '{"pois": []}'
        ..streets.add(square)
        ..streetsIn = streets.path;
      final regions = RegionStore(files: files, client: MockClient((_) async => http.Response('', 503)));
      await tester.runAsync(regions.load);
      final trip = AppTrip(regions: regions, hazardRepo: hazards, settings: settings, locator: locator);
      // The pretend map has no file to read pictures from.
      final report = FlutterError.onError;
      FlutterError.onError = (e) => e.library == 'image resource service' ? null : report?.call(e);
      Widget app(Widget screen) => MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<HazardRepository>.value(value: hazards),
          ChangeNotifierProvider<RegionStore>.value(value: regions),
          ChangeNotifierProvider<DeviceLocator>.value(value: locator),
          Provider<AppTrip?>.value(value: trip),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme,
          home: MediaQuery.withClampedTextScaling(minScaleFactor: letters, child: screen),
        ),
      );
      await tester.pumpWidget(app(const HomeScreen()));
      Future<void> settle() async {
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await settle();

      // On the road, just past the crossing.
      trip.drive.start(Router(RoutingGraph.decode(pack)).plan(_off(-800), _off(800), TravelMode.car));
      for (final along in [-200.0, -30.0, 25.0]) {
        locator.fixes.add(
          Fix(at: _off(along), accuracyMeters: 5, source: FixSource.gps, time: DateTime.now(), speedMps: 12),
        );
        await settle();
      }
      await tester.tap(find.text('Report').last);
      await settle();
      await photo(tester, 'sign-tiles-$look');
      await tester.ensureVisible(find.text('Traffic light'));
      await tester.tap(find.text('Traffic light'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 700));
      await photo(tester, 'sign-added-$look');
      expect(find.textContaining('Traffic light added at Chuo-dori and Edo-dori.'), findsOneWidget);
      expect(hazards.signs.single.at.latitude, closeTo(_corner.latitude, 0.00001));
      expect(trip.drive.track!.signs.single.sign, RoadSign.light, reason: 'the trip has it at once');
      await settle();
      await photo(tester, 'sign-said-$look');
      await tester.tap(find.text('Undo'));
      await settle();
      expect(hazards.signs, isEmpty);
      expect(trip.drive.track!.signs, isEmpty);
      trip.drive.stop();
      await settle();
      await tester.pump(const Duration(seconds: 1));

      // On the map: a stop sign, for who goes north there.
      final controller = tester.widget<FlutterMap>(find.byType(FlutterMap)).mapController!;
      // Where the panel doesn't cover it.
      controller.move(_corner, 17, offset: Offset(0, size.width < 600 ? -140 : 0));
      await settle();
      Offset spot(LatLng at) => controller.camera.latLngToScreenOffset(at);
      await tester.longPressAt(spot(_corner));
      await settle();
      await photo(tester, 'sign-menu-$look');
      await tester.ensureVisible(find.text('Add a missing sign'));
      await tester.tap(find.text('Add a missing sign'));
      await settle();
      await photo(tester, 'sign-which-$look');
      await tester.tap(find.text('Stop sign'));
      await settle();
      expect(find.text('Going north'), findsOneWidget);
      await tester.ensureVisible(find.text('Going north'));
      await tester.tap(find.text('Going north'));
      await settle();
      await photo(tester, 'sign-who-$look');
      await tester.ensureVisible(find.text('Add the stop sign'));
      await tester.tap(find.text('Add the stop sign'));
      await settle();
      expect(hazards.signs.single.way, anyOf(0, 359, 1));
      await photo(tester, 'sign-map-$look');

      await tester.tap(find.byType(RoadSignMarker));
      await settle();
      await photo(tester, 'sign-page-$look');
      expect(find.text('For traffic going north'), findsOneWidget);
      expect(find.text('You added it. Others get it once a second person adds it.'), findsOneWidget);
      await tester.tap(find.text('Take it back'));
      await settle();
      expect(find.byType(RoadSignMarker), findsNothing);
      await tester.tap(find.text('Undo'));
      await settle();
      expect(find.byType(RoadSignMarker), findsOneWidget);

      await tester.pumpWidget(app(const MyReportingScreen()));
      await settle();
      await tester.scrollUntilVisible(find.text('Stop sign added'), 200, scrollable: find.byType(Scrollable).first);
      await settle();
      expect(find.text('Only you, until a second person adds it'), findsOneWidget);
      await photo(tester, 'sign-mine-$look');
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 40));
      FlutterError.onError = report;
      trip.dispose();
      for (final made in [hazards, regions, locator]) {
        made.dispose();
      }
    });
  }
}

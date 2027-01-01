import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/deck/answer_deck.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/map/map_files.dart';
import 'package:holdfast/regions/region_store.dart';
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

  LatLng at = _off(0, -600);

  @override
  Future<LocateResult> gps() async {
    _last = Fix(at: at, accuracyMeters: 5, source: FixSource.gps, time: DateTime.now());
    notifyListeners();
    return Located(_last!);
  }

  Fix? _last;

  @override
  Fix? get last => _last;

  @override
  Fix? recent({Duration maxAge = const Duration(minutes: 2)}) => _last;

  @override
  Stream<Fix> follow({Duration interval = const Duration(seconds: 1), bool ask = true}) => fixes.stream;
}

/// Streets to find a way on, and no picture of them: the pretend map has no
/// file for one.
class _NoPictures extends RegionStore {
  _NoPictures({super.files, super.client});

  @override
  Future<MapFiles> mapFiles() async => MapFiles.none;
}

/// Swapping where a trip starts and ends, on the whole map screen.
void main() {
  for (final (look, size, theme, letters) in [
    ('phone', const Size(400, 860), AppTheme.dark(), 1.0),
    ('small', const Size(360, 640), AppTheme.light(), 1.3),
    ('night', const Size(400, 860), AppTheme.nightVision(), 1.0),
    ('windows', const Size(1280, 760), AppTheme.light(), 1.0),
  ]) {
    testWidgets('start and destination swap, and Go waits until you are there ($look)', (tester) async {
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
      final regions = _NoPictures(files: files, client: MockClient((_) async => http.Response('', 503)));
      await tester.runAsync(regions.load);
      final trip = AppTrip(regions: regions, hazardRepo: hazards, settings: settings, locator: locator);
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

      // Up Edo-dori and along Chuo-dori, by way of the crossing.
      final shop = _off(700, 5), home = _off(0, -600);
      Finder swap(String says) => find.byTooltip(says);
      DeckButton go() => tester.widget<DeckButton>(find.widgetWithText(DeckButton, 'Go'));
      unawaited(trip.openDirections(shop, 'Hinode Hardware and Garden', by: TravelMode.car));
      await settle();
      await photo(tester, 'swap-before-$look');
      expect(find.text('From my location'), findsOneWidget);
      expect(go().onPressed, isNotNull);

      await tester.ensureVisible(swap('Swap start and destination'));
      await tester.tap(swap('Swap start and destination'));
      await settle();
      await tester.ensureVisible(swap('Swap them back'));
      await settle();
      await photo(tester, 'swap-after-$look');
      expect(find.text('From Hinode Hardware and Garden'), findsOneWidget);
      expect(find.textContaining('My location, '), findsOneWidget);
      expect(go().main, isFalse, reason: 'from here it can only say why not');
      final back = trip.directions.plan!;
      expect(const Distance().distance(back.points.first, shop), lessThan(20));
      expect(const Distance().distance(back.points.last, home), lessThan(20));

      await tester.ensureVisible(swap('Swap them back'));
      await tester.tap(swap('Swap them back'));
      await settle();
      expect(find.text('From my location'), findsOneWidget);
      await tester.ensureVisible(swap('Swap start and destination'));
      await tester.tap(swap('Swap start and destination'));
      await settle();

      // From the map's middle: the longest words there are beside the button.
      await tester.ensureVisible(swap('Swap them back'));
      await tester.tap(swap('Swap them back'));
      await settle();
      await tester.ensureVisible(find.text('Use map centre'));
      await tester.tap(find.text('Use map centre'));
      await settle();
      await tester.ensureVisible(swap('Swap start and destination'));
      await settle();
      await photo(tester, 'swap-centre-$look');
      await tester.tap(find.text('Use my location'));
      await settle();
      await tester.ensureVisible(swap('Swap start and destination'));
      await tester.tap(swap('Swap start and destination'));
      await settle();

      // There, some time later.
      locator.at = _off(690, 20);
      await locator.gps();
      await settle();
      expect(find.text('From Hinode Hardware and Garden'), findsOneWidget);
      expect(go().onPressed, isNotNull);
      await tester.ensureVisible(find.text('Go'));
      await tester.tap(find.text('Go'));
      await settle();
      expect(trip.drive.active, isTrue);
      expect(const Distance().distance(trip.drive.track!.points.last, home), lessThan(20));
      expect(trip.directions.destinationLabel, 'Where you set out');
      await photo(tester, 'swap-driving-$look');
      trip.drive.stop();
      await settle();
      await tester.pump(const Duration(seconds: 5));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 40));
      trip.dispose();
      for (final made in [hazards, regions, locator]) {
        made.dispose();
      }
    });
  }
}

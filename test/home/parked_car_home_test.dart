import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/favorites/favorites_store.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/parking/parked_car.dart';
import 'package:holdfast/places/saved_places.dart';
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
import '../photo.dart';

/// Where you stand, for as long as the test runs.
class _Here extends DeviceLocator {
  @override
  Fix? get last => Fix(at: const LatLng(35.64, 139.74), accuracyMeters: 5, source: FixSource.gps, time: DateTime.now());

  @override
  Fix? recent({Duration maxAge = const Duration(minutes: 2)}) => last;
}

/// The parked car on the map screen: saved from the search or from the map,
/// opened from its pin, and removed.
void main() {
  for (final (look, theme) in [('dark', AppTheme.dark()), ('night', AppTheme.nightVision())]) {
    testWidgets('the car is saved, found and forgotten ($look)', (tester) async {
      tester.view
        ..physicalSize = const Size(400, 860)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await ownLetters(tester);
      const square = '9-454-201';
      SharedPreferences.setMockInitialValues({
        'onboardingDismissed': true,
        'savedAreas':
            '{"areas": [{"id": "area-1", "name": "Tokyo", "lat": 35.64, "lon": 139.74, "km": 25, '
            '"squares": ["$square"], "wanted": false, "bytes": 1010}], '
            '"squares": {"$square": "2026-12-24T00:00:00.000Z"}, "parts": {}, "overview": true}',
        'activeRegion': 'area-1',
      });
      final prefs = await SharedPreferences.getInstance();
      final settings = await AppSettings.load();
      final favorites = await FavoritesStore.load();
      final places = SavedPlaces.from(prefs), car = ParkedCar.from(prefs), locator = _Here();
      final hazards = HazardRepository.sandbox(deviceId: 'me');
      final files = FakeFiles()..saved[square] = '{"pois": []}';
      final regions = RegionStore(files: files, client: MockClient((_) async => http.Response('', 503)));
      await tester.runAsync(regions.load);
      final trip = AppTrip(regions: regions, hazardRepo: hazards, settings: settings, locator: locator, parked: car);
      // The pretend map has no file to read pictures from.
      final report = FlutterError.onError;
      FlutterError.onError = (e) => e.library == 'image resource service' ? null : report?.call(e);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppSettings>.value(value: settings),
            ChangeNotifierProvider<FavoritesStore>.value(value: favorites),
            ChangeNotifierProvider<HazardRepository>.value(value: hazards),
            ChangeNotifierProvider<RegionStore>.value(value: regions),
            ChangeNotifierProvider<SavedPlaces?>.value(value: places),
            ChangeNotifierProvider<DeviceLocator>.value(value: locator),
            Provider<AppTrip?>.value(value: trip),
          ],
          child: MaterialApp(debugShowCheckedModeBanner: false, theme: theme, home: const HomeScreen()),
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await settle();
      final pin = find.bySemanticsLabel(RegExp('^Your car, parked'));
      expect(pin, findsNothing);
      await tester.tap(find.byType(SearchBar).first);
      await settle();
      await tester.tap(find.text('Save where I parked'));
      await settle();
      expect(car.spot!.at, const LatLng(35.64, 139.74));
      expect(find.text('Your parking spot is saved on the map.'), findsOneWidget);
      expect(pin, findsOneWidget);
      await photo(tester, 'parked-$look');

      await tester.tap(pin);
      await settle();
      expect(find.text('Walk to my car'), findsOneWidget);
      await tester.tap(find.text('Remove this spot'));
      await settle();
      expect(car.spot, isNull);
      expect(pin, findsNothing);

      // On the map itself, for where you no longer are.
      await tester.longPressAt(const Offset(200, 250));
      await settle();
      await tester.tap(find.text('I parked here'));
      await settle();
      expect(car.spot, isNotNull);
      expect(car.spot!.at, isNot(const LatLng(35.64, 139.74)));
      expect(pin, findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
      FlutterError.onError = report;
      trip.dispose();
      for (final made in [hazards, regions, places, car, locator]) {
        made.dispose();
      }
    });
  }
}

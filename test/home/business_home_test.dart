import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/favorites/favorites_store.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/places/saved_places.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../areas/area_fakes.dart';
import '../photo.dart';

/// The search on the map itself: a shop is found and opened without a
/// connection, on every size of screen.
void main() {
  for (final (name, size, letters) in [
    ('phone', const Size(400, 860), 1.0),
    ('small', const Size(360, 640), 1.3),
    ('wide', const Size(1280, 760), 1.0),
  ]) {
    testWidgets('a business from the search on the map ($name)', (tester) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = letters;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await ownLetters(tester);
      const square = '9-139-187';
      SharedPreferences.setMockInitialValues({
        'onboardingDismissed': true,
        'savedAreas':
            '{"areas": [{"id": "area-1", "name": "Elmford", "lat": 43.0, "lon": -82.0, "km": 25, '
            '"squares": ["$square"], "wanted": false, "bytes": 1010}], '
            '"squares": {"$square": "2026-12-24T00:00:00.000Z"}, "parts": {}, "overview": true}',
        'activeRegion': 'area-1',
      });
      final settings = await AppSettings.load();
      final favorites = await FavoritesStore.load();
      final places = SavedPlaces.from(await SharedPreferences.getInstance());
      final hazards = HazardRepository.sandbox(deviceId: 'me');
      final files = FakeFiles()
        ..saved[square] = '{"pois": []}'
        ..businesses.add(square)
        ..businessesIn = 'test/placement/elmford.businesses.bin';
      final regions = RegionStore(files: files, client: MockClient((_) async => http.Response('', 503)));
      for (final made in [hazards, regions, places]) {
        addTearDown(made.dispose);
      }
      await tester.runAsync(regions.load);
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
          ],
          child: MaterialApp(debugShowCheckedModeBanner: false, theme: AppTheme.dark(), home: const HomeScreen()),
        ),
      );
      // The files are read on another thread, in real time.
      Future<void> settle() async {
        for (var i = 0; i < 12; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await settle();
      await tester.tap(find.byType(SearchBar).first);
      await settle();
      await tester.enterText(find.byType(TextField).last, 'coffee');
      await settle();
      expect(find.text('Bean There'), findsOneWidget);
      await photo(tester, 'home-business-$name');
      await tester.tap(find.text('Bean There'));
      await settle();
      expect(find.textContaining('10 Oak Street'), findsOneWidget);
      await photo(tester, 'home-business-open-$name');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      FlutterError.onError = report;
    });
  }
}

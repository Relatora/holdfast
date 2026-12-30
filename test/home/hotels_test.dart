import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/home/home_deck.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/home/map_tools.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/map/map_files.dart';
import 'package:holdfast/favorites/favorites_store.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/trip/app_trip.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../areas/area_fakes.dart';
import '../photo.dart';

class _NoPictures extends RegionStore {
  _NoPictures({super.files, super.client});

  @override
  Future<MapFiles> mapFiles() async => MapFiles.none;
}

/// Hotels among the kinds of places: on the pills, the map and Nearest, and
/// what a map from before they were on it has to say.
void main() {
  late AppTrip trip;

  Future<void> wait(WidgetTester tester, [int ms = 1200]) async {
    await tester.pump();
    for (var i = 0; i < ms; i += 50) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  const pump = '{"id":"n9","cat":"fuel","name":"Pump","lat":35.684,"lon":139.695}';
  const old = '{"format":2,"pois":[$pump],"parking":[]}';
  const now =
      '{"format":3,"pois":[$pump,'
      '{"id":"n1","cat":"lodging","name":"Paper Lantern","lat":35.683,"lon":139.688,"tags":{"tourism":"hotel"}},'
      '{"id":"n2","cat":"lodging","name":"Lamplight","lat":35.678,"lon":139.693,"tags":{"tourism":"motel"}},'
      '{"id":"n3","cat":"lodging","name":"","lat":35.686,"lon":139.692,"tags":{"tourism":"guest_house"}}],"parking":[]}';

  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(384, 832),
    double letters = 1,
    ThemeData? theme,
    required String places,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1
      ..padding = const FakeViewPadding(top: 34, bottom: 20)
      ..viewPadding = const FakeViewPadding(top: 34, bottom: 20);
    addTearDown(tester.view.reset);
    await ownLetters(tester);
    const square = '9-454-201';
    SharedPreferences.setMockInitialValues({
      'onboardingDismissed': true,
      'shareSpeedAsked': true,
      'savedAreas':
          '{"areas": [{"id": "area-1", "name": "Tokyo", "lat": 35.68, "lon": 139.69, "km": 25, '
          '"squares": ["$square"], "wanted": false, "bytes": 1010}], '
          '"squares": {"$square": "2026-12-28T00:00:00.000Z"}, "parts": {}, "overview": true}',
      'activeRegion': 'area-1',
    });
    final settings = await AppSettings.load();
    final hazards = HazardRepository.sandbox(deviceId: 'me'), locator = DeviceLocator();
    final favorites = await FavoritesStore.load();
    final files = FakeFiles()..saved[square] = places;
    final regions = _NoPictures(files: files, client: MockClient((_) async => http.Response('', 503)));
    await tester.runAsync(regions.load);
    trip = AppTrip(regions: regions, hazardRepo: hazards, settings: settings, locator: locator);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<HazardRepository>.value(value: hazards),
          ChangeNotifierProvider<RegionStore>.value(value: regions),
          ChangeNotifierProvider<DeviceLocator>.value(value: locator),
          ChangeNotifierProvider<FavoritesStore>.value(value: favorites),
          Provider<AppTrip?>.value(value: trip),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme ?? AppTheme.light(),
          builder: (context, child) => MediaQuery.withClampedTextScaling(minScaleFactor: letters, child: child!),
          home: HomeScreen(onGlobe: (_, {required toolsLeft}) {}),
        ),
      ),
    );
    addTearDown(() {
      trip.dispose();
      for (final made in [hazards, regions, locator]) {
        made.dispose();
      }
    });
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> leave(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 40));
  }

  final pill = find.descendant(of: find.byType(PlaceFilters), matching: find.text('Hotels'));
  Future<void> press(WidgetTester tester) async {
    // A mouse has them in rows, a finger swipes along one.
    await tester.dragUntilVisible(pill, find.byType(PlaceFilters), const Offset(-60, 0));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(pill);
    await wait(tester);
  }

  Future<void> near(WidgetTester tester) async {
    await tester.tap(find.text('Nearest').first);
    await wait(tester, 4000); // The radar turns first.
  }

  for (final (look, size, letters, theme) in [
    ('phone', const Size(384, 832), 1.0, AppTheme.light),
    ('small', const Size(360, 640), 1.3, AppTheme.dark),
    ('night', const Size(384, 832), 1.0, AppTheme.nightVision),
    ('window', const Size(1280, 760), 1.0, AppTheme.light),
  ]) {
    testWidgets('the pill leaves only hotels, and Nearest says what each is ($look)', (tester) async {
      if (look == 'window') debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await show(tester, size: size, letters: letters, theme: theme(), places: now);
      await press(tester);
      expect(find.textContaining('hotel & motel'), findsNothing, reason: 'they are in sight');
      await photo(tester, 'hotels-$look-map');
      await near(tester);
      final deck = find.byType(NearestDeck);
      expect([for (final hit in tester.widget<NearestDeck>(deck).hits) hit.poi.title], ['Lamplight', 'Paper Lantern', 'Guest house']);
      expect(find.textContaining('Motel, '), findsOneWidget);
      await photo(tester, 'hotels-$look-near');
      await leave(tester);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('an older map says that it is too old, on the pill and in Nearest', (tester) async {
    await show(tester, places: old);
    await press(tester);
    expect(find.textContaining('This map is too old to show hotels.'), findsOneWidget);
    await photo(tester, 'hotels-old-map');
    await wait(tester, 9000);
    await near(tester);
    expect(find.descendant(of: find.byType(NearestDeck), matching: find.textContaining('too old to show hotels')), findsOneWidget);
    expect(find.textContaining('No places of this kind'), findsNothing);
    await photo(tester, 'hotels-old-near');
    await leave(tester);
  });
}

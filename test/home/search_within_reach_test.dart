import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/deck/deck_fold.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/home/map_menu.dart';
import 'package:holdfast/home/map_overlays.dart';
import 'package:holdfast/home/map_tools.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/map/map_files.dart';
import 'package:holdfast/favorites/favorites_store.dart';
import 'package:holdfast/pois/poi.dart';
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

class _NoPictures extends RegionStore {
  _NoPictures({super.files, super.client});

  @override
  Future<MapFiles> mapFiles() async => MapFiles.none;
}

/// With the panel folded the search bar is beside its button, where a thumb is.
void main() {
  late AppTrip trip;

  Future<void> wait(WidgetTester tester, [int ms = 1200]) async {
    await tester.pump();
    for (var i = 0; i < ms; i += 50) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(384, 832),
    double letters = 1,
    ThemeData? theme,
    bool still = false,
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
      'batterySaver': still,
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
    final files = FakeFiles()..saved[square] = '{"pois": []}';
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

  Rect bar(WidgetTester tester) => tester.getRect(find.byType(SearchBar).first);
  final handle = find.byIcon(Icons.keyboard_arrow_down_rounded);

  for (final (look, size, letters, theme) in [
    ('phone', const Size(384, 832), 1.0, AppTheme.light),
    ('small', const Size(360, 640), 1.3, AppTheme.dark),
    ('night', const Size(384, 832), 1.0, AppTheme.nightVision),
    ('window', const Size(560, 760), 1.0, AppTheme.light),
  ]) {
    testWidgets('it comes down beside the button, and a tap there opens the search ($look)', (tester) async {
      if (look == 'window') debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await show(tester, size: size, letters: letters, theme: theme());
      final top = bar(tester);
      expect(top.top, 44);
      await tester.tap(handle);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(bar(tester).top, greaterThan(top.top + 40), reason: 'seen on its way');
      await photo(tester, 'reach-$look-way');
      await wait(tester);

      final low = bar(tester);
      final button = Rect.fromLTWH(size.width - foldedRight - foldedSize, size.height - 20 - 16 - foldedSize, 64, 64);
      expect(low.center.dy, closeTo(button.center.dy, 0.6));
      expect(low.right, lessThan(button.left - 8));
      expect(low.left, top.left);
      for (final kind in [MapTools, ZoomButtons, MyLocationButton, PlaceFilters, AttributionChip]) {
        final other = find.byType(kind);
        if (other.evaluate().isEmpty) continue;
        expect(tester.getRect(other).overlaps(low), isFalse, reason: '$kind');
        expect(tester.getRect(other).overlaps(button), isFalse, reason: '$kind');
      }
      expect(tester.getRect(find.byType(PlaceFilters)).top, lessThan(top.top), reason: 'into the room it left');
      await photo(tester, 'reach-$look-down');

      // What came along, and what moved up, can be used where they are now.
      await tester.tap(find.byType(MapMenuButton));
      await wait(tester);
      await photo(tester, 'reach-$look-menu');
      final settings = find.text('Settings');
      final rows = tester.getRect(find.ancestor(of: settings, matching: find.byType(MenuItemButton)));
      expect((Offset.zero & size).expandToInclude(rows), Offset.zero & size, reason: 'all of it in sight');
      expect(rows.bottom, lessThan(low.top), reason: 'it opens upwards');
      await tester.tapAt(const Offset(8, 300));
      await wait(tester);
      expect(settings, findsNothing);
      PlaceFilters kinds() => tester.widget(find.byType(PlaceFilters));
      await tester.tap(find.text('Water'));
      await wait(tester);
      expect(kinds().selected, {PoiCategory.water});
      // It says that there is none here: above the bar, not over it.
      final message = tester.getRect(find.byType(SnackBar));
      final says = tester.getRect(find.descendant(of: find.byType(SnackBar), matching: find.byType(Text)));
      expect(says.bottom, lessThan(low.top), reason: '$message');
      await photo(tester, 'reach-$look-message');
      await tester.tap(find.text('All places'));
      await wait(tester);
      expect(kinds().selected, isEmpty);

      await tester.tapAt(low.centerLeft + const Offset(90, 0));
      await wait(tester);
      final typing = find.byType(TextField).last;
      await tester.enterText(typing, 'bakery');
      await wait(tester);
      expect(find.text('Save this search'), findsOneWidget);
      await photo(tester, 'reach-$look-search');
      if (look == 'window') expect(tester.getSize(find.byType(TextField).last).width, lessThan(size.width - 100));
      await tester.binding.handlePopRoute();
      await wait(tester);
      expect(bar(tester), low, reason: 'it waits where it was');

      expect(find.byType(SnackBar), findsOneWidget, reason: 'the button is not under it');
      await tester.tapAt(button.center);
      await wait(tester);
      expect(bar(tester), top);
      await leave(tester);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('it follows a finger, and goes back with the panel', (tester) async {
    await show(tester);
    final top = bar(tester);
    final finger = await tester.startGesture(tester.getCenter(handle), kind: PointerDeviceKind.touch);
    for (var i = 0; i < 8; i++) {
      await finger.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final part = bar(tester);
    expect(part.top, greaterThan(top.top));
    expect(part.top, lessThan(700));
    await tester.pump(const Duration(milliseconds: 300));
    expect(bar(tester), part, reason: 'held');
    await finger.up();
    await wait(tester);
    expect(bar(tester), top);
    await leave(tester);
  });

  testWidgets('another panel takes over, and it glides up rather than jumps', (tester) async {
    await show(tester);
    final top = bar(tester);
    await tester.tap(handle);
    await wait(tester);
    final low = bar(tester);
    unawaited(trip.openDirections(const LatLng(35.69, 139.7), 'Hinode Garden'));
    final way = [low.top];
    for (var i = 0; i < 90; i++) {
      if (i % 10 == 0) await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 16));
      way.add(bar(tester).top);
    }
    for (var i = 1; i < way.length; i++) {
      expect((way[i] - way[i - 1]).abs(), lessThan(120), reason: '$way');
    }
    expect(bar(tester), top);
    await leave(tester);
  });

  testWidgets('without motion it is there at once', (tester) async {
    await show(tester, still: true);
    await tester.tap(handle);
    await tester.pump();
    await tester.pump();
    expect(bar(tester).center.dy, closeTo(832 - 20 - 16 - 32, 0.6));
    await leave(tester);
  });

  testWidgets('beside the map, in a wide window, it stays', (tester) async {
    await show(tester, size: const Size(1280, 760));
    final top = bar(tester);
    await tester.tap(handle);
    await wait(tester);
    expect(bar(tester), top);
    await photo(tester, 'reach-wide');
    await leave(tester);
  });
}

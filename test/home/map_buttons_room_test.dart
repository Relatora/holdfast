import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/home/map_overlays.dart';
import 'package:holdfast/home/map_tools.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/map/map_files.dart';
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

/// A saved map, for the credit it brings, and no picture of it: the pretend one
/// has no file.
class _NoPictures extends RegionStore {
  _NoPictures({super.files, super.client});

  @override
  Future<MapFiles> mapFiles() async => MapFiles.none;
}

const _buttons = [MapTools, ZoomButtons, MyLocationButton, PlaceFilters, AttributionChip];

/// The panel takes what its words need, and the buttons on the map share the
/// rest. Every height a phone can leave them is tried, as one more line in the
/// panel is enough to push one button under another.
void main() {
  for (final (look, letters, zoom) in [('usual', 1.0, true), ('large letters', 1.3, true), ('no zoom buttons', 1.0, false)]) {
    testWidgets('no button on the map is ever under another ($look)', (tester) async {
      tester.view
        ..physicalSize = const Size(384, 960)
        ..devicePixelRatio = 1
        ..padding = const FakeViewPadding(top: 34, bottom: 20)
        ..viewPadding = const FakeViewPadding(top: 34, bottom: 20);
      addTearDown(tester.view.reset);
      await ownLetters(tester);
      const square = '9-454-201';
      SharedPreferences.setMockInitialValues({
        'onboardingDismissed': true,
        'batterySaver': true,
        'savedAreas':
            '{"areas": [{"id": "area-1", "name": "Tokyo", "lat": 35.68, "lon": 139.69, "km": 25, '
            '"squares": ["$square"], "wanted": false, "bytes": 1010}], '
            '"squares": {"$square": "2026-12-28T00:00:00.000Z"}, "parts": {}, "overview": true}',
        'activeRegion': 'area-1',
      });
      final settings = await AppSettings.load();
      settings.zoomButtons = zoom;
      final hazards = HazardRepository.sandbox(deviceId: 'me'), locator = DeviceLocator();
      final files = FakeFiles()..saved[square] = '{"pois": []}';
      final regions = _NoPictures(files: files, client: MockClient((_) async => http.Response('', 503)));
      await tester.runAsync(regions.load);
      final trip = AppTrip(regions: regions, hazardRepo: hazards, settings: settings, locator: locator);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppSettings>.value(value: settings),
            ChangeNotifierProvider<HazardRepository>.value(value: hazards),
            ChangeNotifierProvider<RegionStore>.value(value: regions),
            ChangeNotifierProvider<DeviceLocator>.value(value: locator),
            Provider<AppTrip?>.value(value: trip),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(),
            home: MediaQuery.withClampedTextScaling(
              minScaleFactor: letters,
              child: HomeScreen(onGlobe: (_, {required toolsLeft}) {}),
            ),
          ),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }

      final under = <String>{};
      final seen = <Type>{};
      Future<void> tall(double height) async {
        tester.view.physicalSize = Size(384, height);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      /// What is under what, and whether the tools are on the right. Null
      /// where there is no room for them at all.
      bool? check(String when) {
        final places = {
          for (final kind in _buttons)
            if (find.byType(kind).evaluate().isNotEmpty) kind: tester.getRect(find.byType(kind)),
        };
        seen.addAll(places.keys);
        final all = places.entries.toList();
        for (var i = 0; i < all.length; i++) {
          for (var j = i + 1; j < all.length; j++) {
            if (!all[i].value.overlaps(all[j].value)) continue;
            final shared = all[i].value.intersect(all[j].value);
            under.add('$when: ${all[i].key} and ${all[j].key} by ${shared.height.toStringAsFixed(1)}');
          }
        }
        final tools = places[MapTools];
        return tools == null ? null : tools.center.dx > 192;
      }

      for (final height in [832.0, 740.0, 620.0]) {
        await tall(height);
        await photo(tester, 'buttons-$look-${height.round()}');
      }

      final sides = <bool>{};
      for (var height = 960.0; height >= 480; height -= 4) {
        await tall(height);
        if (check('$height') case final right?) sides.add(right);
      }
      expect(under, isEmpty);
      expect(seen, containsAll(_buttons.where((kind) => zoom || kind != ZoomButtons)));
      expect(sides, {true, false}, reason: 'tried with the tools on either side');

      // The words under the dial change as it turns, a line more or less.
      for (var height = 860.0; height >= 560; height -= 12) {
        await tall(height);
        await tall(height - 28);
        final side = check('$height, a line more');
        await tall(height);
        final back = check('$height, a line less');
        if (side != null) expect(back, side, reason: 'no hopping at $height');
      }

      // Folded, the map has room for all of them, wherever they were.
      for (final height in [860.0, 700.0, 640.0, 560.0]) {
        await tall(height);
        await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        // The shortest has room for all of them only with the pill on the left.
        expect(check('$height, folded'), height > 600 || !zoom);
        expect(find.byType(ZoomButtons), zoom ? findsOneWidget : findsNothing);
        await tester.tapAt(const Offset(384 - 8 - 32, 0) + Offset(0, height - 20 - 16 - 32));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        check('$height, open again');
      }
      expect(under, isEmpty);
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

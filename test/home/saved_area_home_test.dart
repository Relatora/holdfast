import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/home/spot_sheet.dart';
import 'package:holdfast/regions/region_files.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../areas/area_fakes.dart';

void main() {
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The map screen on a device that has [files], saved as one area.
  Future<void> home(WidgetTester tester, {required bool saved}) async {
    SharedPreferences.setMockInitialValues({
      if (saved) ...{
        'savedAreas':
            '{"areas": [{"id": "area-1", "name": "Tokyo", "lat": 35.68, "lon": 139.69, "km": 50, '
            '"squares": ["9-454-201"], "wanted": false, "bytes": 1010}], '
            '"squares": {"9-454-201": "2026-12-24T00:00:00.000Z"}, "parts": {}, "overview": true}',
        'activeRegion': 'area-1',
      },
    });
    final settings = await AppSettings.load();
    final hazards = HazardRepository.sandbox(deviceId: 'me');
    final files = FakeFiles();
    if (saved) {
      await files.download(
        regionId: '9-454-201',
        basemap: null,
        pois: Uri(),
        onProgress: (_, _) {},
        cancel: DownloadCancel(),
      );
    }
    final regions = RegionStore(files: files, client: MockClient((_) async => http.Response('', 503)));
    addTearDown(hazards.dispose);
    addTearDown(regions.dispose);
    await tester.runAsync(regions.load);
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
        ],
        child: MaterialApp(theme: AppTheme.dark(), home: const HomeScreen()),
      ),
    );
    await settle(tester);
  }

  testWidgets('a saved area is a map like any other', (tester) async {
    await home(tester, saved: true);
    expect(tester.takeException(), isNull);
    expect(find.text('No map on this device yet'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 40));
  });

  testWidgets('without one it says so', (tester) async {
    await home(tester, saved: false);
    expect(find.text('No map on this device yet'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 40));
  });

  for (final canSave in [true, false]) {
    testWidgets('a held spot ${canSave ? 'offers' : 'does not offer'} to save the area around it', (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(360, 640);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final settings = await AppSettings.load();
      SpotAction? chosen;
      await tester.pumpWidget(
        ChangeNotifierProvider<AppSettings>.value(value: settings, child: MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => chosen = await showSpotSheet(context, const LatLng(35, 139), canSave: canSave),
              child: const Text('hold'),
            ),
          ),
        )),
      );
      await tester.tap(find.text('hold'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Directions'), findsOneWidget);
      if (!canSave) return expect(find.text('Save this area'), findsNothing);
      await tester.tap(find.text('Save this area'));
      await tester.pumpAndSettle();
      expect(chosen, SpotAction.save);
    });
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/map/hazard_marker.dart';
import 'package:holdfast/regions/region_files.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/reputation/my_reporting_screen.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../areas/area_fakes.dart';
import '../photo.dart';

/// The middle of the saved area, where the map and so the panel look.
const _lat = 35.68, _lon = 139.69;

void main() {
  late AppSettings settings;
  late HazardRepository repo;

  late void Function(FlutterErrorDetails)? before;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Ends a test: the screen goes, and what it was still waiting for runs out.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 40));
    FlutterError.onError = before;
  }

  /// [screen] on a device whose filter shows only what is about water.
  Future<void> open(WidgetTester tester, Widget screen, {Size size = const Size(412, 860)}) async {
    SharedPreferences.setMockInitialValues({
      'onboardingDismissed': true,
      'batterySaver': true,
      'savedAreas':
          '{"areas": [{"id": "area-1", "name": "Tokyo", "lat": $_lat, "lon": $_lon, "km": 50, '
          '"squares": ["9-454-201"], "wanted": false, "bytes": 1010}], '
          '"squares": {"9-454-201": "2026-12-24T00:00:00.000Z"}, "parts": {}, "overview": true}',
      'activeRegion': 'area-1',
    });
    await ownLetters(tester);
    settings = await AppSettings.load();
    settings.hazardCategories = {HazardCategory.water};
    repo = HazardRepository.sandbox(deviceId: 'me');
    final files = FakeFiles();
    await files.download(
      regionId: '9-454-201',
      basemap: Uri(),
      pois: Uri(),
      onProgress: (_, _) {},
      cancel: DownloadCancel(),
    );
    final regions = RegionStore(files: files, client: MockClient((_) async => http.Response('', 503)));
    // The pretend map has no file to read pictures from.
    before = FlutterError.onError;
    FlutterError.onError = (e) => e.library == 'image resource service' ? null : before?.call(e);
    addTearDown(repo.dispose);
    addTearDown(regions.dispose);
    await tester.runAsync(regions.load);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<HazardRepository>.value(value: repo),
          ChangeNotifierProvider<RegionStore>.value(value: regions),
        ],
        child: MaterialApp(theme: AppTheme.dark(), home: screen),
      ),
    );
    await settle(tester);
  }

  Future<Hazard> report(HazardType type, {double latitude = _lat}) =>
      repo.report(type: type, severity: HazardSeverity.moderate, latitude: latitude, longitude: _lon);

  /// The same from somebody else.
  Future<Hazard> theirs(HazardType type, {double latitude = _lat}) async {
    final stranger = HazardRepository.sandbox(deviceId: 'a stranger');
    addTearDown(stranger.dispose);
    final hazard = await stranger.report(
      type: type,
      severity: HazardSeverity.moderate,
      latitude: latitude,
      longitude: _lon,
    );
    repo.receive([HazardEvent.report('from-${hazard.id}', hazard)]);
    return hazard;
  }

  Finder marker(Hazard h) => find.byWidgetPredicate((w) => w is HazardMarker && w.hazard.id == h.id);

  for (final (name, size) in [('a phone', const Size(412, 860)), ('Windows', const Size(1280, 760))]) {
    testWidgets('on $name: your report shows whatever the filter, and the panel takes it back', (tester) async {
      await open(tester, const HomeScreen(), size: size);
      final mine = await report(HazardType.police);
      await settle(tester);
      await photo(tester, 'mine-${size.width.round()}');
      expect(marker(mine), findsOneWidget);
      expect(find.textContaining('Police activity'), findsWidgets);
      expect(find.textContaining('hidden by your filter'), findsNothing);

      await tester.tap(find.text('Take it back'));
      await settle(tester);
      expect(marker(mine), findsNothing);
      expect(find.text('Take it back'), findsNothing);
      await tester.tap(find.text('Undo'));
      await settle(tester);
      expect(marker(mine), findsOneWidget);
      await close(tester);
    });
  }

  testWidgets('what the panel warns of can be looked up; what is only near stays filtered out', (tester) async {
    await open(tester, const HomeScreen());
    final here = await theirs(HazardType.fire), near = await theirs(HazardType.police, latitude: _lat + 0.012);
    await settle(tester);
    expect(marker(here), findsOneWidget);
    expect(marker(near), findsNothing);
    expect(find.text('1 hazard hidden by your filter'), findsOneWidget);
    expect(find.text('Take it back'), findsNothing, reason: 'it is not yours');

    await tester.tap(find.textContaining('Fire').first);
    await settle(tester);
    expect(find.text('Hazards (1)'), findsOneWidget);
    await close(tester);
  });

  testWidgets('My reporting lists what you have on the map, and takes it back', (tester) async {
    await open(tester, const MyReportingScreen());
    await report(HazardType.police);
    await theirs(HazardType.fire);
    await settle(tester);
    await photo(tester, 'my-reporting');
    expect(find.text('Police activity'), findsOneWidget);
    expect(find.text('Fire'), findsNothing);
    await tester.tap(find.text('Take back'));
    await settle(tester);
    expect(find.text('Police activity'), findsNothing);
    expect(repo.myLiveReports, isEmpty);
    await close(tester);
  });
}

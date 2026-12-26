import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/home/map_overlays.dart';
import 'package:holdfast/map/hazard_marker.dart';
import 'package:holdfast/regions/region_files.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/reputation/my_reporting_screen.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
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
  /// [real] is with a store that joins reports, as outside a drill.
  Future<void> open(
    WidgetTester tester,
    Widget screen, {
    Size size = const Size(412, 860),
    bool real = false,
    ThemeData? theme,
    double letters = 1,
  }) async {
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
    repo = real ? HazardRepository(deviceId: 'me') : HazardRepository.sandbox(deviceId: 'me');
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
        child: MaterialApp(
          theme: theme ?? AppTheme.dark(),
          home: MediaQuery.withClampedTextScaling(minScaleFactor: letters, child: screen),
        ),
      ),
    );
    await settle(tester);
  }

  Future<Hazard> report(HazardType type, {double latitude = _lat, double longitude = _lon}) => repo.report(
    type: type,
    severity: HazardSeverity.moderate,
    latitude: latitude,
    longitude: longitude,
    distanceMeters: 60,
  );

  /// The same from somebody else.
  Future<Hazard> theirs(
    HazardType type, {
    double latitude = _lat,
    double longitude = _lon,
    String by = 'a stranger',
  }) async {
    final stranger = HazardRepository.sandbox(deviceId: by);
    addTearDown(stranger.dispose);
    final hazard = await stranger.report(
      type: type,
      severity: HazardSeverity.moderate,
      latitude: latitude,
      longitude: longitude,
      distanceMeters: 300,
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

  group('the place under the ring stays there', () {
    Offset ring(WidgetTester tester) => tester.getCenter(find.byType(SpotRing));
    MapCamera camera(WidgetTester tester) => MapCamera.of(tester.element(find.byType(MarkerLayer).first));

    /// The keyboard goes as it does on a phone, a little every frame.
    Future<void> lower(WidgetTester tester, {double from = 320}) async {
      for (var up = from - 40; up >= 0; up -= 40) {
        tester.view.viewInsets = FakeViewPadding(bottom: up);
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await settle(tester);
    }

    Future<Hazard> fireUnderRing(WidgetTester tester) async {
      final at = camera(tester).screenOffsetToLatLng(ring(tester));
      final fire = await theirs(HazardType.fire, latitude: at.latitude, longitude: at.longitude);
      await settle(tester);
      return fire;
    }

    void expectOnFire(WidgetTester tester, Hazard fire) {
      final at = camera(tester).latLngToScreenOffset(LatLng(fire.latitude, fire.longitude));
      expect((at - ring(tester)).distance, lessThan(3), reason: 'fire at $at, ring at ${ring(tester)}');
      expect(find.textContaining('Fire at this spot'), findsOneWidget);
      expect(find.textContaining('Clear'), findsNothing);
    }

    testWidgets('when what it says makes the panel taller, and when the keyboard goes', (tester) async {
      await open(tester, const HomeScreen());
      // A map that was never moved stays in the middle anyway.
      await tester.dragFrom(const Offset(60, 200), const Offset(0, 30));
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await settle(tester);
      final fire = await fireUnderRing(tester);
      expectOnFire(tester, fire);
      await lower(tester);
      expectOnFire(tester, fire);
      await close(tester);
    });

    testWidgets('when the keyboard comes and goes on the way to it', (tester) async {
      await open(tester, const HomeScreen());
      settings.batterySaver = false;
      await settle(tester);
      final fire = await fireUnderRing(tester);
      await tester.tap(find.byIcon(Icons.add_rounded).first);
      await tester.pump(const Duration(milliseconds: 60));
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await settle(tester);
      await lower(tester);
      expectOnFire(tester, fire);
      await close(tester);
    });

    testWidgets('and moving the map by hand still looks somewhere else', (tester) async {
      await open(tester, const HomeScreen());
      await fireUnderRing(tester);
      final before = camera(tester).screenOffsetToLatLng(ring(tester));
      await tester.dragFrom(const Offset(60, 200), const Offset(0, 90));
      await settle(tester);
      final after = camera(tester).screenOffsetToLatLng(ring(tester));
      expect(after.latitude, greaterThan(before.latitude + 0.01));
      expect(find.textContaining('Fire at this spot'), findsNothing);
      await close(tester);
    });
  });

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

  for (final (name, size, theme, letters) in [
    ('a phone', const Size(400, 860), AppTheme.dark(), 1.0),
    ('a small phone, large letters', const Size(360, 640), AppTheme.light(), 1.3),
    ('Windows', const Size(1280, 760), AppTheme.light(), 1.0),
  ]) {
    testWidgets('on $name: a flood three people saw is one mark, with a dot at each other place', (tester) async {
      await open(tester, const HomeScreen(), size: size, real: true, theme: theme, letters: letters);
      final first = await theirs(HazardType.flood, latitude: _lat + 0.004, by: 'ann');
      await tester.pump(const Duration(milliseconds: 5));
      await theirs(HazardType.flood, latitude: _lat + 0.009, longitude: _lon + 0.006, by: 'ben');
      await tester.pump(const Duration(milliseconds: 5));
      await report(HazardType.flood, latitude: _lat - 0.001, longitude: _lon - 0.007);
      await settle(tester);
      await photo(tester, 'joined-${size.width.round()}');
      expect(find.byType(HazardMarker), findsOneWidget);
      expect(marker(first), findsOneWidget);
      final dots = find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Flood, also reported here');
      expect(dots, findsNothing, reason: 'from this far they would lie on the mark');
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byIcon(Icons.add_rounded).first);
        await settle(tester);
      }
      await photo(tester, 'joined-near-${size.width.round()}');
      expect(dots, findsNWidgets(2));

      await tester.tap(marker(first));
      await settle(tester);
      await photo(tester, 'joined-page-${size.width.round()}');
      expect(find.text('Confirmed by people nearby'), findsOneWidget);
      expect(find.text('Confirmed by 2 people'), findsOneWidget, reason: 'the two besides you');
      expect(find.text('Reported in 3 places'), findsOneWidget);
      expect(find.text('2 other people reported it too. Their reports stay.'), findsOneWidget);
      await tester.ensureVisible(find.text('Take back my report'));
      await settle(tester);
      await photo(tester, 'joined-end-${size.width.round()}');
      await tester.tap(find.text('Take back my report'));
      await settle(tester);
      expect(repo.isMine(repo.byId(first.id)!), isFalse);
      // Two people are one short of confirming it, and this device hides what
      // isn't confirmed.
      expect(marker(first), findsNothing);
      settings.showUnverifiedHazards = true;
      await settle(tester);
      expect(marker(first), findsOneWidget);
      await close(tester);
    });
  }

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

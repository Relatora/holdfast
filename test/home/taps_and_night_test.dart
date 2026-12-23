import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/hazards/hazards_sheet.dart';
import 'package:holdfast/home/map_menu.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/map/hazard_marker.dart';
import 'package:holdfast/map/location_layer.dart';
import 'package:holdfast/map/map_palette.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/theme/night_filter.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _here = LatLng(37.05, -3.83);

void main() {
  testWidgets('a report where you stand opens, with the location dot on top of it', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: FlutterMap(
          options: const MapOptions(initialCenter: _here, initialZoom: 14),
          children: [
            MarkerLayer(
              markers: [
                Marker(
                  point: _here,
                  width: 80,
                  height: 80,
                  child: GestureDetector(
                    onTap: () => opened++,
                    child: const ColoredBox(color: Colors.orange),
                  ),
                ),
              ],
            ),
            ...locationLayers(
              Fix(at: _here, accuracyMeters: 5, source: FixSource.gps, time: DateTime.utc(2026, 12, 23)),
              MapPalette.night,
            ),
          ],
        ),
      ),
    );
    await tester.tapAt(tester.getCenter(find.byType(FlutterMap)));
    await tester.pump(const Duration(seconds: 1));
    expect(opened, 1);
  });

  testWidgets('Back closes the menu before anything else', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    final menu = MenuController();
    var others = 0;
    // The home screen's part: it alone decides what Back does.
    await tester.pumpWidget(
      ChangeNotifierProvider<AppSettings>.value(
        value: settings,
        child: MaterialApp(
          home: PopScope(
            canPop: false,
            onPopInvokedWithResult: (popped, _) => menu.isOpen ? menu.close() : others++,
            child: Scaffold(
              body: Align(
                alignment: Alignment.topRight,
                child: MapMenuButton(
                  controller: menu,
                  mapStatus: (Icons.map_rounded, 'Ottawa'),
                  updates: 0,
                  sync: SyncStatus.synced,
                  hazards: 4,
                  distantQuakes: 34,
                  filtered: false,
                  onMyMaps: () {},
                  onMaps: () {},
                  onHazards: () {},
                  onSettings: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    expect(find.text('4, plus 34 distant quakes'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(menu.isOpen, isFalse);
    expect(others, 0);
    await tester.binding.handlePopRoute();
    expect(others, 1);
  });

  testWidgets('with the menu open, Back does not leave the app', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    final menu = MenuController();
    await tester.pumpWidget(
      ChangeNotifierProvider<AppSettings>.value(
        value: settings,
        child: MaterialApp(
          home: Scaffold(
            body: MapMenuButton(
              controller: menu,
              mapStatus: (Icons.map_rounded, 'Ottawa'),
              updates: 0,
              sync: SyncStatus.synced,
              hazards: 0,
              filtered: false,
              onMyMaps: () {},
              onMaps: () {},
              onHazards: () {},
              onSettings: () {},
            ),
          ),
        ),
      ),
    );
    final route = ModalRoute.of(tester.element(find.byType(MapMenuButton)))!;
    expect(route.popDisposition, isNot(RoutePopDisposition.doNotPop));
    menu.open();
    await tester.pumpAndSettle();
    expect(route.popDisposition, RoutePopDisposition.doNotPop);
  });

  testWidgets('no hazard shows blue or green in night vision', (tester) async {
    late BuildContext night, dusk;
    Widget catching(void Function(BuildContext) take) => Builder(
      builder: (context) {
        take(context);
        return const SizedBox();
      },
    );
    await tester.pumpWidget(MaterialApp(theme: AppTheme.nightVision(), home: catching((c) => night = c)));
    for (final color in [Colors.white, for (final t in HazardType.values) t.color]) {
      final shown = nightSafe(night, color);
      expect(shown.b, 0);
      expect(shown.g, lessThan(0.12));
      expect(shown.r, greaterThan(0.1), reason: 'still seen');
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: catching((c) => dusk = c)));
    expect(nightSafe(dusk, HazardType.fire.color), HazardType.fire.color);
  });

  testWidgets('the hazard list keeps to red in night vision', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    final repo = HazardRepository(deviceId: 'me', persist: false);
    addTearDown(repo.dispose);
    repo.receive([
      HazardEvent.report(
        'e',
        Hazard(
          id: 'ash',
          type: HazardType.volcanicAsh,
          severity: HazardSeverity.low,
          latitude: _here.latitude,
          longitude: _here.longitude,
          reportedBy: 'me',
          reportedAt: DateTime.now(),
        ),
      ),
    ]);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<HazardRepository>.value(value: repo),
          ChangeNotifierProvider<AppSettings>.value(value: settings),
        ],
        child: MaterialApp(
          theme: AppTheme.nightVision(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showHazardsSheet(context, from: _here),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    for (final icon in tester.widgetList<Icon>(find.byType(Icon))) {
      if (icon.color case final c?) expect(c.b, 0, reason: '${icon.icon}');
    }
    for (final avatar in tester.widgetList<CircleAvatar>(find.byType(CircleAvatar))) {
      expect(avatar.backgroundColor!.b, 0);
    }
  });
}

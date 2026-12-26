import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/home/map_overlays.dart';
import 'package:holdfast/home/map_tools.dart';
import 'package:holdfast/map/map_layers.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late AppSettings settings;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await AppSettings.load();
  });

  Future<void> show(WidgetTester tester, Widget child, {double text = 1}) => tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: settings,
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: MediaQuery.withClampedTextScaling(
          minScaleFactor: text,
          maxScaleFactor: text,
          child: Scaffold(
            body: Align(alignment: Alignment.topLeft, child: child),
          ),
        ),
      ),
    ),
  );

  testWidgets('one tap leaves one kind of place, water first', (tester) async {
    final picked = <PoiCategory>{};
    await show(
      tester,
      StatefulBuilder(
        builder: (context, setState) => PlaceFilters(
          selected: picked,
          onToggle: (c) => setState(() => picked.contains(c) ? picked.remove(c) : picked.add(c)),
          onAll: () => setState(picked.clear),
        ),
      ),
    );
    expect(
      PlaceFilters.order.toSet(),
      PoiCategory.values.toSet().difference({PoiCategory.parking}),
      reason: 'no kind is left out but parking, which shows where a trip ends',
    );
    expect(find.text('All places'), findsNothing);
    await tester.tap(find.text('Water'));
    await tester.pump();
    expect(picked, {PoiCategory.water});
    await tester.tap(find.text('All places'));
    await tester.pump();
    expect(picked, isEmpty);
  });

  testWidgets('the hazards button counts, and says what it counts', (tester) async {
    var opened = 0;
    Widget tools(int hazards) =>
        MapTools(hazards: hazards, filtered: false, onLayers: () {}, onHazards: () => opened++);
    await show(tester, tools(3), text: 2);
    expect(find.text('3'), findsOneWidget);
    await tester.tap(find.byTooltip('3 hazards within 50 km'));
    expect(opened, 1);
    await show(tester, tools(0));
    expect(find.text('0'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a layer switched off stays off, and can come back', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await show(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showLayersSheet(context, mapStatus: 'Offline map: Sarnia'),
          child: const Text('Open'),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Readings'));
    await tester.pump();
    expect(settings.showsLayer(MapLayer.readings), isFalse);
    expect((await AppSettings.load()).showsLayer(MapLayer.readings), isFalse);
    expect(settings.showsLayer(MapLayer.places), isTrue);
    await tester.tap(find.text('Readings'));
    expect(settings.showsLayer(MapLayer.readings), isTrue);
  });

  testWidgets('the credit is spelled out first, then folds, and still opens', (tester) async {
    await show(tester, const AttributionChip());
    expect(find.text('© OpenStreetMap · Protomaps'), findsOneWidget);
    await tester.pump(AttributionChip.readFor);
    await tester.pumpAndSettle();
    expect(find.text('© OpenStreetMap · Protomaps'), findsNothing);
    expect(tester.getSize(find.byType(AttributionChip)).width, lessThan(40));
    await tester.tap(find.text('©'));
    await tester.pumpAndSettle();
    expect(find.textContaining('openstreetmap.org/copyright'), findsOneWidget);
  });
}

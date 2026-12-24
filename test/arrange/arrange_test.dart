import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/arrange/arrange.dart';
import 'package:holdfast/arrange/arrange_screens.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_filter.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/hazards/hazards_sheet.dart';
import 'package:holdfast/hazards/report_draft.dart';
import 'package:holdfast/placement/place_deck.dart';
import 'package:holdfast/placement/place_flow.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../centre/centre_harness.dart' show loadAppFonts;

const _here = LatLng(45.42, -75.69);

/// Writes what is on screen to build/, for a look at it by eye:
/// flutter test test/arrange --dart-define=PICTURES=true
const _pictures = bool.fromEnvironment('PICTURES');

void main() {
  late AppSettings settings;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await AppSettings.load();
  });

  Future<void> show(
    WidgetTester tester,
    Widget child, {
    Size size = const Size(360, 780),
    double text = 1,
    ThemeData? theme,
    HazardRepository? repo,
  }) async {
    await tester.runAsync(loadAppFonts);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<HazardRepository>.value(value: repo ?? HazardRepository(deviceId: 'me')),
        ],
        child: MaterialApp(
          theme: theme ?? AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text), disableAnimations: true),
            child: child!,
          ),
          home: child,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> picture(WidgetTester tester, String name) async {
    if (!_pictures) return;
    await tester.runAsync(() async {
      final view = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
      final image = await view.toImage(Offset.zero & tester.view.physicalSize);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('build/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  group('the report buttons', () {
    test('every kind is there once, whatever the order says', () {
      const orders = [
        <String>[],
        ['earthquake', 'flood'],
        ['tsunami', 'tsunami', 'a kind from another version', 'emp'],
      ];
      for (final driving in [false, true]) {
        for (final order in orders) {
          final all = [for (final page in reportPages(driving: driving, order: order)) for (final k in page) k.type];
          expect(all, hasLength(HazardType.values.length));
          expect(all.toSet(), HazardType.values.toSet());
        }
      }
      final first = reportPages(driving: false, order: orders[1]).first;
      expect(first, hasLength(firstTiles));
      expect([for (final k in first.take(3)) k.type], [HazardType.earthquake, HazardType.flood, HazardType.roadBlocked]);
      // In the words drivers use.
      expect(reportKinds(driving: true, order: ['roadBlocked']).first.short, 'Road closed');
    });

    testWidgets('one is put on the first screen, for driving or not, and undone', (tester) async {
      await show(tester, const ArrangeReportsScreen());
      await picture(tester, 'arrange-reports');
      expect(tester.widget<TextButton>(find.widgetWithText(TextButton, 'Usual order')).onPressed, isNull);
      await tester.scrollUntilVisible(find.byTooltip('Move Earthquake to the top'), 200, scrollable: find.byType(Scrollable).last);
      await tester.tap(find.byTooltip('Move Earthquake to the top'));
      await tester.pumpAndSettle();
      expect(settings.reportOrder.first, 'earthquake');
      expect(settings.drivingReportOrder, isEmpty);
      final mine = settings.reportOrder;

      await tester.tap(find.text('Usual order'));
      await tester.pumpAndSettle();
      expect(settings.reportOrder, isEmpty);
      // Undo puts back that one, also when the other has come up meanwhile.
      await tester.tap(find.text('While driving'));
      await tester.pumpAndSettle();
      expect(find.text('Traffic'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(settings.reportOrder, mine);
      expect(settings.drivingReportOrder, isEmpty);
    });

    testWidgets('by dragging, and with the arrow keys', (tester) async {
      await show(tester, const ArrangeReportsScreen());
      final grips = find.byType(Grip);
      final from = tester.getCenter(grips.at(2)), to = tester.getCenter(grips.at(0));
      final drag = await tester.startGesture(from);
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 1; i <= 8; i++) {
        await drag.moveTo(Offset.lerp(from, to - const Offset(0, 24), i / 8)!);
        await tester.pump(const Duration(milliseconds: 30));
      }
      await drag.up();
      await tester.pumpAndSettle();
      expect(settings.reportOrder.take(3), ['flood', 'roadBlocked', 'fire']);

      Focus.of(tester.element(find.descendant(of: grips.at(0), matching: find.byType(Icon)))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(settings.reportOrder.take(3), ['roadBlocked', 'flood', 'fire']);
    });

    testWidgets('the panel shows them so, and offers to arrange them', (tester) async {
      var asked = 0;
      Future<void> deck({List<String> order = const [], VoidCallback? onArrange, bool driving = false}) => show(
        tester,
        Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: PlaceDeck(
              draft: ReportDraft(at: _here),
              step: PlaceStep.kind,
              now: DateTime(2026, 12, 24),
              dial: 0,
              onDial: (_) {},
              places: const [],
              onStep: (_) {},
              onReport: () {},
              onAnother: () {},
              onDone: () {},
              onCancel: () {},
              onAddReading: () {},
              driving: driving,
              order: order,
              onArrange: onArrange,
            ),
          ),
        ),
      );
      await deck(order: ['earthquake', 'tsunami'], onArrange: () => asked++);
      await picture(tester, 'arrange-panel');
      expect(find.text('Earthquake'), findsOneWidget);
      expect(find.text('Chemical'), findsNothing, reason: 'pushed to the next screen');
      await tester.tap(find.text('More'));
      await tester.pump();
      expect(find.text('Chemical'), findsOneWidget);
      await tester.tap(find.text('Arrange'));
      await tester.pump();
      expect(asked, 1);
      expect(find.text('Earthquake'), findsOneWidget, reason: 'back on the first screen');

      await tester.pumpWidget(const SizedBox());
      await deck(driving: true);
      expect(find.text('Disaster'), findsOneWidget);
      expect(find.text('Arrange'), findsNothing, reason: 'not on the road, nor in a drill');
    });

    testWidgets('fits a small phone with large letters', (tester) async {
      await show(tester, const ArrangeReportsScreen(), size: const Size(320, 640), text: 2);
      await tester.tap(find.text('While driving'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('the Hazards list', () {
    Hazard at(HazardType type, double lat, [HazardSeverity severity = HazardSeverity.moderate]) => Hazard(
      id: type.name,
      type: type,
      severity: severity,
      latitude: lat,
      longitude: _here.longitude,
      reportedBy: 'me',
      reportedAt: DateTime.now(),
    );

    test('goes by kind and then by distance', () {
      final list = sortHazards(
        [at(HazardType.flood, 45.60), at(HazardType.roadBlocked, 45.43), at(HazardType.contaminatedWater, 45.50)],
        HazardSort.mine,
        latitude: _here.latitude,
        longitude: _here.longitude,
        order: arranged(HazardCategory.values, const ['water', 'transport']),
      );
      expect([for (final h in list) h.type], [HazardType.contaminatedWater, HazardType.flood, HazardType.roadBlocked]);
    });

    testWidgets('is put in order from the list itself, and stays so', (tester) async {
      settings.hazardSort = HazardSort.nearest;
      final repo = HazardRepository(deviceId: 'me');
      Future<void> report(HazardType type, double lat) => repo.report(
        type: type,
        severity: HazardSeverity.moderate,
        latitude: lat,
        longitude: _here.longitude,
      );
      await tester.runAsync(() async {
        await report(HazardType.roadBlocked, 45.43);
        await report(HazardType.flood, 45.60);
      });
      await show(tester, Builder(
        builder: (context) => TextButton(onPressed: () => showHazardsSheet(context, from: _here), child: const Text('open')),
      ), repo: repo);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      double y(String text) => tester.getTopLeft(find.widgetWithText(ListTile, text)).dy;
      expect(y('Road blocked'), lessThan(y('Flood')));
      await tester.tap(find.text('My order'));
      await tester.pumpAndSettle();
      await picture(tester, 'arrange-sheet');
      expect(y('Road blocked'), greaterThan(y('Flood')), reason: 'water comes before roads, to begin with');
      await tester.tap(find.text('Arrange'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Move Roads & buildings to the top'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(y('Road blocked'), lessThan(y('Flood')));
    });

    testWidgets('arranging it turns on "My order"', (tester) async {
      await show(tester, const ArrangeHazardsScreen());
      await picture(tester, 'arrange-hazards');
      await tester.tap(find.byTooltip('Move Utilities to the top'));
      await tester.pumpAndSettle();
      expect(settings.hazardOrder.first, 'utilities');
      expect(settings.hazardSort, HazardSort.mine);
      expect((await AppSettings.load()).hazardSort, HazardSort.mine);
    });
  });
}

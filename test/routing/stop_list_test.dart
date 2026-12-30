import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/deck/answer_deck.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/routing/directions.dart';
import 'package:holdfast/routing/directions_panel.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/trip_stops.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'router_test.dart' show ne, nw, se, sw, town;

void main() {
  const shop = TripStop(se, 'Shop'), sam = TripStop(ne, "Sam's house"), home = TripStop(nw, 'Home');
  late AppSettings settings;
  late Directions directions;
  var asked = 0;

  setUp(() async {
    asked = 0;
    SharedPreferences.setMockInitialValues({});
    settings = await AppSettings.load();
    directions = Directions(loadPack: (_) async => town().build(), mapCenter: () => sw, locate: () async => sw);
    await directions.open(to: nw, label: 'Home', regionId: 'town', avoid: const [], by: TravelMode.car);
  });

  Future<void> show(WidgetTester tester, {double height = 760}) async {
    tester.view.physicalSize = Size(360, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppSettings>.value(
        value: settings,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ListenableBuilder(
                listenable: directions,
                builder: (context, _) => DirectionsPanel(
                  directions: directions,
                  onStepTap: (_) {},
                  onGo: () {},
                  onPreview: () {},
                  hazards: const [],
                  outlook: outlookFor(sw, const [], now: DateTime.now()),
                  place: sw,
                  dial: 0,
                  onDial: (_) {},
                  onAddStop: () => asked++,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets('with one place, a stop is offered', (tester) async {
    await show(tester);
    await tester.tap(find.text('Add a stop'));
    expect(asked, 1);
  });

  /// Drags the row of [label] so many rows down, or up.
  Future<void> drag(WidgetTester tester, String label, int rows) async {
    final handle = find.byWidgetPredicate((w) => w is Icon && w.semanticLabel == 'Move $label');
    final finger = await tester.startGesture(tester.getCenter(handle));
    for (var i = 0; i < rows.abs() * 3; i++) {
      await finger.moveBy(Offset(0, rows.sign * 17));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await finger.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  List<String> order() => [for (final p in directions.points) p.label];

  testWidgets('the start is dragged into the trip, and back to where Go works', (tester) async {
    await directions.setPlaces([shop, home]);
    await show(tester, height: 900);
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Take out My location'), findsNothing);
    expect(find.text('1'), findsOneWidget, reason: 'the first stop, as on the map');

    await drag(tester, 'My location', 1);
    expect(order(), ['Shop', 'My location', 'Home']);
    expect(directions.start, shop);
    expect(find.byTooltip('Take out My location'), findsOneWidget);

    await drag(tester, 'My location', -1);
    expect(order(), ['My location', 'Shop', 'Home']);
    expect((directions.start, directions.fromMyLocation), (null, true));
  });

  testWidgets('Done stays in sight on the smallest phone with large letters', (tester) async {
    await directions.setPlaces([shop, sam, home]);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await show(tester, height: 640);
    await tester.scrollUntilVisible(find.text('Change'), 60, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.widgetWithText(DeckButton, 'Done')).bottom, lessThanOrEqualTo(640));
    // The last rows are out of sight, and still within a finger's reach.
    await drag(tester, 'My location', 3);
    expect(order(), ['Shop', "Sam's house", 'Home', 'My location']);
    await tester.tap(find.widgetWithText(DeckButton, 'Done'));
    await tester.pumpAndSettle();
    expect(find.text('Change'), findsOneWidget);
  });

  testWidgets('the end can become the start', (tester) async {
    await directions.setPlaces([shop, home]);
    await show(tester, height: 900);
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    await drag(tester, 'Home', -2);
    expect(order(), ['Home', 'My location', 'Shop']);
    await tester.tap(find.widgetWithText(DeckButton, 'Done'));
    await tester.pumpAndSettle();
    expect(find.text('From Home. Go works once you are there.'), findsOneWidget);
    expect(find.byTooltip('Swap start and destination'), findsOneWidget);
  });

  testWidgets('places are dragged into another order, the end too, and taken out', (tester) async {
    await directions.setPlaces([shop, sam, home]);
    await show(tester);
    expect(find.text('2 stops on the way'), findsOneWidget);
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // The end up to right after the start.
    await drag(tester, 'Home', -2);
    expect(directions.places, [home, shop, sam]);
    expect(directions.destinationLabel, "Sam's house");

    await tester.tap(find.byTooltip('Take out Home'));
    await tester.pumpAndSettle();
    expect(directions.places, [shop, sam]);
    await tester.tap(find.widgetWithText(DeckButton, 'Done'));
    await tester.pumpAndSettle();
    expect(find.text('By way of Shop'), findsOneWidget);
  });

  testWidgets('the quickest order, with the same end or any', (tester) async {
    await directions.setPlaces([sam, shop, home]);
    // The test's own letters are far wider than the app's.
    await show(tester, height: 900);
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Best order'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(directions.places, [shop, sam, home]);
    expect(find.textContaining('The quickest order,'), findsOneWidget);
    await tester.tap(find.text('End anywhere'));
    await tester.pumpAndSettle();
    expect(find.text('The trip can end anywhere'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

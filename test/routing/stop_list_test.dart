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

  testWidgets('places are dragged into another order, the end too, and taken out', (tester) async {
    await directions.setPlaces([shop, sam, home]);
    await show(tester);
    expect(find.text('2 stops on the way'), findsOneWidget);
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // The end up to the top.
    final handle = find.byWidgetPredicate((w) => w is Icon && w.semanticLabel == 'Move Home');
    final drag = await tester.startGesture(tester.getCenter(handle));
    for (var i = 0; i < 8; i++) {
      await drag.moveBy(const Offset(0, -18));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await drag.up();
    await tester.pumpAndSettle();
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
      await tester.tap(find.text('Quickest order'));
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

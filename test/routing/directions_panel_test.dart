import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/deck/answer_deck.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/routing/directions.dart';
import 'package:holdfast/routing/directions_panel.dart';
import 'package:holdfast/routing/route_answer.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'router_test.dart' show ne, se, sw, town;

final _now = DateTime.now();

/// Smoke from [km] west of the town, blowing across it.
Hazard _smoke(double km) => Hazard(
  id: 'fire',
  type: HazardType.fire,
  severity: HazardSeverity.high,
  latitude: sw.latitude,
  longitude: sw.longitude - km / 78.7,
  reportedBy: 'a',
  reportedAt: _now,
  details: hazardDetails(wind: const Wind(fromDegrees: 270, speedKmh: 10)),
);

void main() {
  late AppSettings settings;
  late Directions directions;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await AppSettings.load();
    directions = Directions(loadPack: (_) async => town().build(), mapCenter: () => ne, locate: () async => sw);
    await directions.open(to: ne, label: 'NE corner', regionId: 'town', avoid: const []);
    if (directions.mode != TravelMode.walk) directions.setMode(TravelMode.walk);
  });

  Future<void> show(WidgetTester tester, List<Hazard> hazards, {double dial = 0}) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var turned = dial;
    await tester.pumpWidget(
      ChangeNotifierProvider<AppSettings>.value(
        value: settings,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: StatefulBuilder(
                builder: (context, setState) => ListenableBuilder(
                  listenable: directions,
                  builder: (context, _) => DirectionsPanel(
                    directions: directions,
                    onStepTap: (_) {},
                    onGo: () {},
                    onPreview: () {},
                    hazards: hazards,
                    outlook: outlookFor(sw, hazards, now: _now),
                    place: sw,
                    dial: turned,
                    onDial: (v) => setState(() => turned = v),
                  ),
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

  DeckButton go(WidgetTester tester, String label) =>
      tester.widget<DeckButton>(find.ancestor(of: find.text(label), matching: find.byType(DeckButton)));

  testWidgets('parking near the door can be picked, and undone', (tester) async {
    directions = Directions(
      loadPack: (_) async => town().build(),
      mapCenter: () => sw,
      locate: () async => sw,
      parkingNear: (_) => const [
        Poi(
          id: 'p',
          category: PoiCategory.parking,
          name: '',
          latitude: 45.0,
          longitude: -74.98676,
          tags: {'fee': 'no', 'capacity': '45'},
        ),
      ],
    );
    // The streets are read on another thread, which the test's clock can't wait for.
    await tester.runAsync(
      () => directions.open(to: se, label: 'The shop', regionId: 'town', avoid: const [], by: TravelMode.car),
    );
    await show(tester, const []);
    // In sight from the start, with the walk and the cost.
    expect(find.textContaining('on foot to'), findsNothing);
    await tester.tap(find.text('Free'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Parking lot, free, 45 spaces. Then'), findsOneWidget);
    expect(find.textContaining('on foot to The shop'), findsOneWidget);
    expect(directions.parkedAt?.lot.id, 'p');
    expect(go(tester, 'Go').main, isTrue);
    await tester.tap(find.text('At the door'));
    await tester.pumpAndSettle();
    expect(find.textContaining('on foot to'), findsNothing);
    expect(directions.destination, se);
  });

  testWidgets('with nothing in the way, Go is the button', (tester) async {
    await show(tester, const []);
    expect(go(tester, 'Go').main, isTrue);
  });

  testWidgets('too late at the hour on the dial: leaving now is offered instead', (tester) async {
    await show(tester, [_smoke(15)], dial: dialTurn(const Duration(hours: 3)));
    expect(find.textContaining('Too late to leave at'), findsOneWidget);
    expect(go(tester, 'Go anyway').main, isFalse);
    expect(go(tester, 'Go anyway').onPressed, isNotNull, reason: 'it is still theirs to decide');
    await tester.tap(find.text('Leave now'));
    await tester.pumpAndSettle();
    expect(go(tester, 'Go').main, isTrue);
  });

  testWidgets('too late on foot: a car is offered', (tester) async {
    // Upwind smoke that gets to the far corner just before a walker would.
    final plan = directions.plan!;
    Hazard? late;
    for (var km = 1.0; km < 8 && late == null; km += 0.1) {
      if (leaveByFor(plan, [_smoke(km)], now: _now) case final leave when leave.tooLate(_now)) late = _smoke(km);
    }
    await show(tester, [late!]);
    expect(find.text('It is too late for this route'), findsOneWidget);
    await tester.tap(find.text('Try by car'));
    await tester.pumpAndSettle();
    expect(directions.mode, TravelMode.car);
  });
}

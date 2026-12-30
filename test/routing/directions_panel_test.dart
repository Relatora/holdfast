import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/deck/answer_deck.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/routing/directions.dart';
import 'package:holdfast/routing/directions_panel.dart';
import 'package:holdfast/routing/old_map.dart';
import 'package:holdfast/routing/route_answer.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo.dart';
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

  Future<void> show(
    WidgetTester tester,
    List<Hazard> hazards, {
    double dial = 0,
    OldMap? oldMap,
    VoidCallback? onUpdateMap,
    Size size = const Size(360, 760),
    double letters = 1,
    ThemeData? theme,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var turned = dial;
    await tester.pumpWidget(
      ChangeNotifierProvider<AppSettings>.value(
        value: settings,
        child: MaterialApp(
          theme: theme ?? AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(letters)),
            child: child!,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: StatefulBuilder(
                builder: (context, setState) => ListenableBuilder(
                  listenable: directions,
                  builder: (context, _) => DirectionsPanel(
                    directions: directions,
                    oldMap: oldMap,
                    onUpdateMap: onUpdateMap,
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

  testWidgets('the start and its swap fit the smallest phone with large letters', (tester) async {
    await directions.useMyLocation(false);
    await show(tester, const [], size: const Size(360, 640), letters: 1.3);
    await tester.ensureVisible(find.byTooltip('Swap start and destination'));
    await tester.pumpAndSettle();
    await photo(tester, 'swap-centre');
    expect(find.text('Map centre. Go needs my location.'), findsOneWidget);
    expect(find.text('Use my location'), findsOneWidget);
    expect(tester.getSize(find.byTooltip('Swap start and destination')).width, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
  });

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

  testWidgets('a map too old for traffic lights says so, for a drive, and Go stays in reach', (tester) async {
    await ownLetters(tester);
    const waiting = OldMap(parking: true, signs: true, newer: NewerMap.waiting);
    var asked = 0;
    await show(tester, const [], oldMap: waiting, onUpdateMap: () => asked++);
    expect(find.byType(OldMapNote), findsNothing, reason: 'nobody needs them on foot');
    directions.setMode(TravelMode.car);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Update it'));
    expect(asked, 1);
    for (final (name, size, letters, theme) in [
      ('dark', const Size(400, 860), 1.0, AppTheme.dark()),
      ('light', const Size(400, 860), 1.0, AppTheme.light()),
      ('small', const Size(360, 640), 1.3, AppTheme.dark()),
      ('wide', const Size(1280, 760), 1.0, AppTheme.dark()),
    ]) {
      for (final newer in [NewerMap.waiting, NewerMap.unreachable]) {
        await show(
          tester,
          const [],
          oldMap: OldMap(parking: true, signs: true, newer: newer),
          onUpdateMap: () {},
          size: size,
          letters: letters,
          theme: theme,
        );
        expect(find.byType(OldMapNote), findsOneWidget);
        expect(find.text('Update it'), newer == NewerMap.waiting ? findsOneWidget : findsNothing);
        expect(find.text('Go').hitTestable(), findsOneWidget, reason: name);
        await photo(tester, 'old-$name-${newer.name}');
      }
    }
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

  for (final (name, size, letters, theme) in [
    ('phone', const Size(400, 860), 1.0, AppTheme.light()),
    ('small', const Size(360, 640), 1.3, AppTheme.dark()),
    ('night', const Size(360, 640), 1.3, AppTheme.nightVision()),
  ]) {
    testWidgets('the note about the internet leaves Go in sight ($name)', (tester) async {
      directions.why = 'There is no internet, so this starts on foot. Settings can change that.';
      await show(tester, const [], size: size, letters: letters, theme: theme);
      expect(find.text('Go').hitTestable(), findsOneWidget);
      await photo(tester, 'usual-why-$name');
    });
  }

  testWidgets('it says why it starts on foot, and shows the parking that was picked for you', (tester) async {
    final lot = Poi(id: 'lot', category: PoiCategory.parking, name: 'Close', latitude: 45.0, longitude: -74.98676);
    directions = Directions(
      loadPack: (_) async => town().build(),
      mapCenter: () => sw,
      locate: () async => sw,
      parkingNear: (_) => [lot],
      parksFirst: (_) => true,
    );
    const why = 'There is no internet, so this starts on foot.';
    await tester.runAsync(
      () => directions.open(to: se, label: 'The shop', regionId: 'town', avoid: const [], by: TravelMode.walk, why: why),
    );
    await show(tester, const []);
    expect(find.text(why), findsOneWidget);
    await tester.tap(find.text('Car'));
    await tester.pumpAndSettle();
    expect(find.text(why), findsNothing, reason: 'now it is your own choice');
    expect(directions.parkedAt!.lot, lot);
    expect(find.textContaining('Parking for The shop'), findsOneWidget);
    await tester.tap(find.text('At the door'));
    await tester.pumpAndSettle();
    expect(directions.parkedAt, isNull);
    expect(find.textContaining('Parking for The shop'), findsNothing);
  });
}

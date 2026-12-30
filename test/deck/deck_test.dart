import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/deck/answer_deck.dart';
import 'package:holdfast/deck/time_dial.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/home/home_deck.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/pois/poi_index.dart';
import 'package:holdfast/routing/old_map.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/weather/weather_alert.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _here = LatLng(42.97, -82.33);
final _now = DateTime.now();

/// A lead dust cloud blowing east, from 5.7 km west of here.
Hazard _dust({double kmh = 12}) => Hazard(
  id: 'dust',
  type: HazardType.leadDust,
  severity: HazardSeverity.high,
  latitude: 42.97,
  longitude: -82.40,
  reportedBy: 'a',
  reportedAt: _now,
  details: hazardDetails(wind: Wind(fromDegrees: 270, speedKmh: kmh)),
);

Poi _poi(String id, PoiCategory category, double latitude, double longitude) =>
    Poi(id: id, name: id, category: category, latitude: latitude, longitude: longitude);

void main() {
  late AppSettings settings;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await AppSettings.load();
  });

  Future<void> show(
    WidgetTester tester,
    Widget Function(double dial, ValueChanged<double> onDial) deck, {
    Size size = const Size(390, 844),
    double text = 1,
    ThemeData? theme,
  }) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var dial = 0.0;
    await tester.pumpWidget(
      ChangeNotifierProvider<AppSettings>.value(
        value: settings,
        child: MaterialApp(
          theme: theme ?? AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomLeft,
              child: StatefulBuilder(
                builder: (context, setState) => SizedBox(
                  width: isWideLayout(context) ? deckWideWidth : null,
                  child: deck(dial, (v) => setState(() => dial = v)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  HomeDeck home(
    double dial,
    ValueChanged<double> onDial, {
    List<Hazard> hazards = const [],
    VoidCallback? onWayOut,
    VoidCallback? onHazards,
    bool hasMap = true,
    List<Widget> notes = const [],
  }) => HomeDeck(
    outlook: outlookFor(_here, hazards, now: _now),
    place: _here,
    here: true,
    dial: dial,
    onDial: onDial,
    hasMap: hasMap,
    hasPlaces: true,
    onWayOut: onWayOut ?? () {},
    onNearest: () {},
    onReport: () {},
    onHazards: onHazards ?? () {},
    onGetMap: () {},
    notes: notes,
  );

  testWidgets('says all clear, with no way out to take', (tester) async {
    await show(tester, home);
    expect(find.text('All clear around you'), findsOneWidget);
    expect(find.text('Way out'), findsNothing);
    expect(find.text('Nearest'), findsOneWidget);
    expect(find.byTooltip('Report a hazard'), findsOneWidget);
  });

  testWidgets('dragging the sun past the arrival turns the answer', (tester) async {
    var ways = 0, lists = 0;
    await show(tester, (v, on) => home(v, on, hazards: [_dust()], onWayOut: () => ways++, onHazards: () => lists++));
    expect(find.textContaining('Lead dust reaches you in'), findsOneWidget);
    await tester.tap(find.text('Way out'));
    expect(ways, 1);
    await tester.tap(find.textContaining('Lead dust reaches you in'));
    expect(lists, 1, reason: 'the sentence opens the reports behind it');

    final dial = tester.getRect(find.byType(TimeDial));
    await tester.dragFrom(dial.centerLeft + const Offset(30, 0), Offset(dial.width * 0.55, 0));
    await tester.pumpAndSettle();
    expect(find.textContaining('you would be in the lead dust'), findsOneWidget);
  });

  testWidgets('the dial is a slider to the keyboard and to screen readers', (tester) async {
    final semantics = tester.ensureSemantics();
    var value = 0.0;
    await show(tester, (v, on) => home(v, (x) => on(value = x)));
    final node = tester.getSemantics(find.bySemanticsLabel('Time to look at'));
    expect(node.label, 'Time to look at');
    expect(node.value, 'Now');
    expect(node.flagsCollection.isSlider, isTrue);
    expect(node.getSemanticsData().hasAction(SemanticsAction.increase), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    expect(value, 1);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(value, closeTo(0.98, 1e-9));
    semantics.dispose();
  });

  group('however much there is to say, what to do stays in sight', () {
    // A warning on its way, an alert, bad air and a filter that hides reports,
    // all at once.
    HomeDeck crowded(double dial, ValueChanged<double> onDial, [List<String>? pressed]) => HomeDeck(
      outlook: outlookFor(_here, [_dust()], now: _now),
      place: _here,
      here: true,
      dial: dial,
      onDial: onDial,
      hasMap: true,
      hasPlaces: true,
      onWayOut: () => pressed?.add('Way out'),
      onNearest: () => pressed?.add('Nearest'),
      onReport: () => pressed?.add('Report'),
      onHazards: () {},
      onGetMap: () {},
      weather: [
        for (final name in ['Winter storm warning', 'Wind advisory'])
          WeatherAlert(
            key: name,
            source: AlertSource.nws,
            name: name,
            level: AlertLevel.note,
            from: _now.subtract(const Duration(hours: 1)),
            until: _now.add(const Duration(hours: 9)),
            advice: 'Stay indoors.',
            text: 'Snow.',
            area: 'Here',
          ),
      ],
      notes: [
        DeckNote(icon: Icons.filter_alt_rounded, text: '3 hazards hidden by your filter', action: 'Show', onAction: () {}),
        DeckNote(icon: Icons.help_outline_rounded, text: 'Nobody has confirmed this yet', action: 'Look', onAction: () {}),
      ],
    );

    for (final (name, size, text) in const [
      ('a small phone with large letters', Size(360, 640), 1.3),
      ('the largest letters', Size(360, 640), 2.0),
      ('a phone on its side', Size(780, 360), 1.0),
      ('a small one on its side', Size(640, 360), 1.3),
      ('a PC', Size(1280, 760), 1.0),
    ]) {
      testWidgets(name, (tester) async {
        final pressed = <String>[];
        await show(tester, (v, on) => crowded(v, on, pressed), size: size, text: text);
        expect(tester.takeException(), isNull);
        for (final label in ['Way out', 'Nearest', 'Report']) {
          final button = find.ancestor(of: find.text(label), matching: find.byType(DeckButton));
          expect(tester.getRect(button).bottom, lessThanOrEqualTo(size.height));
          await tester.tap(button);
        }
        expect(pressed, ['Way out', 'Nearest', 'Report']);
        // The lines above them are still all there to scroll to.
        await tester.dragUntilVisible(
          find.text('Nobody has confirmed this yet'),
          find.byType(SingleChildScrollView),
          const Offset(0, -40),
        );
        await tester.pumpAndSettle();
        expect(find.text('Nobody has confirmed this yet').hitTestable(), findsOneWidget);
      });
    }

    testWidgets('above a keyboard in a low window it all scrolls', (tester) async {
      await show(tester, crowded, size: const Size(640, 300));
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('without a map it offers one, and can still report', (tester) async {
    await show(tester, (v, on) => home(v, on, hasMap: false));
    expect(find.text('Choose a map'), findsOneWidget);
    expect(find.byTooltip('Report a hazard'), findsOneWidget);
    expect(find.byType(TimeDial), findsNothing);
  });

  testWidgets('fits a small phone, a wide window and very large text', (tester) async {
    for (final (size, text) in [
      (const Size(320, 568), 1.0),
      (const Size(360, 740), 2.0),
      (const Size(390, 844), 3.0),
      (const Size(1280, 720), 1.0),
      (const Size(840, 390), 1.5),
    ]) {
      for (final theme in [AppTheme.light(), AppTheme.dark(), AppTheme.nightVision()]) {
        await show(
          tester,
          (v, on) => home(
            v,
            on,
            hazards: [_dust()],
            notes: const [
              DeckNote(icon: Icons.person_pin, text: 'Your report: lead dust', action: 'Take it back'),
              DeckNote(icon: Icons.filter_alt_rounded, text: '3 hazards hidden by your filter', action: 'Show all'),
            ],
          ),
          size: size,
          text: text,
          theme: theme,
        );
        expect(tester.takeException(), isNull, reason: '$size at $text');
        final deck = tester.getSize(find.byType(AnswerDeck));
        expect(deck.height, lessThanOrEqualTo(size.height * (size.height < 480 ? 0.86 : 0.72) + 1), reason: '$size at $text');
        expect(deck.width, size.width >= deckWideLayout ? deckWideWidth : size.width);
      }
    }
  });

  group('nearest', () {
    final shelterEast = _poi('East shelter', PoiCategory.shelter, 42.97, -82.32);
    final shopInDust = _poi('Shop in the dust', PoiCategory.grocery, 42.97, -82.399);
    final clinicNorth = _poi('North clinic', PoiCategory.medical, 43.05, -82.33);
    List<PoiHit> hits(List<Poi> pois) => [
      for (final p in pois) (poi: p, meters: distanceMeters(_here.latitude, _here.longitude, p.latitude, p.longitude)),
    ];

    test('leaves out what the cloud gets to first', () {
      final list = reachableFirst(hits([shelterEast, shopInDust, clinicNorth]), [_dust()], now: _now);
      expect([for (final r in list) r.hit.poi.id], ['East shelter', 'North clinic']);
      expect(list.first.arrives, isNotNull, reason: 'reachable, but not for ever');
      expect(list.last.arrives, isNull);
    });

    test('the way out goes to shelter that stays clear, before a shop that does', () {
      final shopNorth = _poi('North shop', PoiCategory.grocery, 43.0, -82.33);
      expect(wayOutFrom(_here, [shelterEast, shopNorth, clinicNorth], [_dust()], now: _now)?.id, 'North clinic');
      expect(wayOutFrom(_here, [shelterEast, shopNorth], [_dust()], now: _now)?.id, 'North shop');
      final vet = Poi(
        id: 'vet',
        category: PoiCategory.medical,
        name: 'College Park Animal Hospital',
        latitude: _here.latitude + 0.012,
        longitude: _here.longitude,
      );
      expect(
        wayOutFrom(_here, [vet, shopNorth], [_dust()], now: _now)?.id,
        'North shop',
        reason: 'a vet is no place to shelter',
      );
      expect(wayOutFrom(_here, [shelterEast], [_dust()], now: _now), isNull);
    });

    testWidgets('lists them with the filters, and opens one', (tester) async {
      Poi? opened;
      final toggled = <PoiCategory>[];
      await show(
        tester,
        (v, on) => NearestDeck(
          outlook: outlookFor(_here, [_dust()], now: _now),
          place: _here,
          hits: hits([shelterEast, shopInDust, clinicNorth]),
          hazards: [_dust()],
          dial: v,
          onDial: on,
          selected: const {},
          onToggle: toggled.add,
          onOpen: (p) => opened = p,
          onBack: () {},
        ),
      );
      expect(find.text('Nearest you can reach first'), findsOneWidget);
      expect(find.text('Shop in the dust'), findsNothing);
      expect(find.textContaining('km N, stays clear'), findsOneWidget);
      await tester.tap(find.text('North clinic'));
      expect(opened, clinicNorth);
      await tester.tap(find.byType(DeckChoice).first);
      expect(toggled, [PoiCategory.water], reason: 'what people run out of first');
    });

    testWidgets('a map from before there were hotels says so, and not that there are none', (tester) async {
      var updates = 0;
      Future<void> of(OldMap? oldMap) => show(
        tester,
        (v, on) => NearestDeck(
          outlook: outlookFor(_here, const [], now: _now),
          place: _here,
          hits: const [],
          hazards: const [],
          dial: v,
          onDial: on,
          selected: const {PoiCategory.lodging},
          onToggle: (_) {},
          onOpen: (_) {},
          onBack: () {},
          oldMap: oldMap,
          onUpdateMap: () => updates++,
        ),
      );
      await of(const OldMap(hotels: true, newer: NewerMap.waiting));
      expect(find.text('This map is too old to show hotels.'), findsOneWidget);
      expect(find.textContaining('No places of this kind'), findsNothing);
      await tester.tap(find.text('Update it'));
      expect(updates, 1);
      await of(null);
      expect(find.textContaining('No places of this kind'), findsOneWidget);
    });

    testWidgets('says when no map covers here, and offers one', (tester) async {
      var maps = 0;
      Future<void> at({required bool looking}) => show(
        tester,
        (v, on) => NearestDeck(
          outlook: outlookFor(_here, const [], now: _now),
          place: _here,
          hits: const [],
          hazards: const [],
          dial: v,
          onDial: on,
          selected: const {},
          onToggle: (_) {},
          onOpen: (_) {},
          onBack: () {},
          covered: false,
          looking: looking,
          onGetMap: () => maps++,
        ),
      );
      await at(looking: true);
      expect(find.text('Looking for places here…'), findsOneWidget);
      expect(find.text('Get a map'), findsNothing);
      await at(looking: false);
      expect(find.text('No places saved for this area'), findsOneWidget);
      expect(find.byType(DeckChoice), findsNothing, reason: 'nothing to filter');
      await tester.tap(find.text('Get a map'));
      expect(maps, 1);
    });
  });
}

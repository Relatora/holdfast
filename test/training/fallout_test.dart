import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/deck/answer_deck.dart';
import 'package:holdfast/hazards/effects/spread.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/placement/wind_ring.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/training/blast_lab.dart';
import 'package:holdfast/training/fallout.dart';
import 'package:holdfast/training/mushroom_cloud.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo.dart';

const _bomb = LatLng(43, -82);
const _ground = NuclearDetails(yieldKt: 100, burst: BurstType.surface);
const _west = Wind(fromDegrees: 270, speedKmh: 20, source: WindSource.forecast);

void main() {
  /// How often the wind was asked for, and where.
  final asked = <LatLng>[];
  setUp(asked.clear);

  /// The page puts you 3 km to the south-east of the bomb.
  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(400, 860),
    double text = 1,
    NuclearDetails bomb = _ground,
    bool moving = false,
    bool mayAsk = true,
    ThemeData? theme,
    Future<Wind?> Function(LatLng at)? wind,
  }) async {
    SharedPreferences.setMockInitialValues({'batterySaver': !moving, 'fetchWind': mayAsk});
    await tester.runAsync(SmokeSheet.make);
    await ownLetters(tester);
    final settings = await AppSettings.load();
    final regions = RegionStore(client: MockClient((_) async => http.Response('', 503)));
    addTearDown(regions.dispose);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<RegionStore>.value(value: regions),
        ],
        child: MaterialApp(
          theme: theme ?? AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: BlastLab(
            blast: _bomb,
            bomb: bomb,
            windAt: (at) {
              asked.add(at);
              return (wind ?? (_) async => _west)(at);
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// The page's markers never rest, so it can't be waited for.
  Future<void> run(WidgetTester tester, [int tenths = 8]) async {
    for (var i = 0; i < tenths; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester, {String label = 'Play the fallout'}) async {
    // To the middle of the panel: its handle covers the top.
    await Scrollable.ensureVisible(tester.element(find.text(label)), alignment: 0.5);
    await tester.pump();
    await tester.tap(find.text(label));
    await run(tester);
  }

  double hour(WidgetTester tester) => tester.widget<Slider>(find.byType(Slider)).value * falloutHours;
  OutlookState colour(WidgetTester tester) => tester.widget<AnswerDeck>(find.byType(AnswerDeck)).state;
  Wind wind(WidgetTester tester) => tester.widget<WindRing>(find.byType(WindRing)).wind!;

  test('it is the cloud of a reported detonation, and reaches you when that does', () {
    final fallout = falloutOf(_ground, _bomb, _west);
    final downwind = const Distance().offset(_bomb, 20000, 90);
    final reaches = plumeReachesAfter(fallout, downwind)!;
    expect(reaches, inInclusiveRange(0.7, 1), reason: '20 km in a wind of 20 km/h, less the width of the cloud');
    expect(falloutHeadline(reaches), 'Fallout reaches you after ${hoursInWords(reaches)}');
    // Upwind, and past the last hour.
    expect(plumeReachesAfter(fallout, const Distance().offset(_bomb, 20000, 270)), isNull);
    expect(falloutHeadline(null), 'This cloud misses you');
    // Guidance gives you ten minutes: no second-by-second promises.
    expect(falloutHeadline(0), 'Fallout reaches you within minutes');
    expect(falloutHeadline(0.1), 'Fallout reaches you within minutes');
    // From the air, there is none to draw.
    expect(plumeDrifts(falloutOf(const NuclearDetails(yieldKt: 100), _bomb, _west)), isFalse);
  });

  testWidgets('it plays by itself in the wind there, and turns red when it is over you', (tester) async {
    await show(tester, moving: true);
    await open(tester);
    expect(asked, [_bomb]);
    expect(find.textContaining('The wind there now: 20 km/h from W'), findsOneWidget);
    expect(find.textContaining('Open-Meteo'), findsOneWidget, reason: 'its licence asks for it');
    final early = hour(tester);
    await run(tester, 5);
    expect(hour(tester), greaterThan(early));
    await run(tester, 130);
    expect(hour(tester), falloutHours, reason: 'it stops at the end');

    // Stood right in its way: amber before it comes, red after.
    await tester.tap(find.text('you'));
    await tester.pump();
    final bomb = tester.getCenter(find.byType(WindRing));
    await tester.tapAt(bomb + const Offset(40, 0));
    await run(tester, 5);
    expect(find.textContaining('Fallout reaches you'), findsOneWidget);
    expect(colour(tester), OutlookState.now);
    tester.widget<Slider>(find.byType(Slider)).onChanged!(0);
    await tester.pump();
    expect(colour(tester), OutlookState.soon);
    expect(find.text('Shown: the blast'), findsOneWidget);

    // Stopped by hand it stays, and goes on from there.
    await tester.tap(find.byTooltip('Play'));
    await run(tester, 10);
    await tester.tap(find.byTooltip('Stop'));
    await tester.pump();
    final stopped = hour(tester);
    expect(stopped, greaterThan(0));
    await run(tester, 5);
    expect(hour(tester), stopped);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('it says it is simulating while the wind is asked for, and an answer for elsewhere is dropped', (
    tester,
  ) async {
    final answers = [Completer<Wind?>(), Completer<Wind?>()];
    var next = 0;
    await show(tester, wind: (_) => answers[next++].future);
    await open(tester);
    expect(find.text('Simulating…'), findsOneWidget);
    expect(find.text('Asking for the wind…'), findsOneWidget);
    expect(find.byType(WindRing), findsNothing);
    expect(find.textContaining('Fallout reaches'), findsNothing, reason: 'nobody knows yet');

    // The bomb goes somewhere else before the answer is there.
    await tester.tapAt(tester.getRect(find.byType(FlutterMap)).topCenter + const Offset(-60, 200));
    await run(tester, 5);
    expect(asked, hasLength(2));
    answers[0].complete(const Wind(fromDegrees: 0, speedKmh: 44, source: WindSource.forecast));
    await run(tester, 2);
    expect(find.text('Simulating…'), findsOneWidget);
    answers[1].complete(_west);
    await run(tester, 3);
    expect(find.text('Simulating…'), findsNothing);
    expect(wind(tester).speedKmh, 20);
  });

  testWidgets('with no signal it uses a made-up wind and says so, and one you set stays', (tester) async {
    await show(tester, mayAsk: false);
    await open(tester);
    expect(asked, isEmpty);
    expect(find.textContaining('A made-up wind: 15 km/h from W'), findsOneWidget);
    expect(find.text('Use the wind there now'), findsNothing);
    expect(hour(tester), falloutHours, reason: 'with the battery saver it is all there at once');
    expect(find.byTooltip('Play'), findsNothing);

    // Pulled round to the north.
    final ring = tester.getCenter(find.byType(WindRing));
    final scale = tester.widget<WindRing>(find.byType(WindRing)).scale;
    final handle = ring + scale.handleOf(270, 15);
    await tester.dragFrom(handle, ring + scale.handleOf(0, 30) - handle);
    await tester.pump();
    expect(find.textContaining('The wind you set'), findsOneWidget);
    expect(wind(tester).fromCompass, 'N');
    final set = wind(tester);

    // Another place is no reason to give it up.
    await tester.tapAt(ring + const Offset(20, -30));
    await run(tester, 5);
    expect(wind(tester).fromDegrees, set.fromDegrees);
    expect(find.textContaining('The wind you set'), findsOneWidget);
  });

  testWidgets('when nobody answers, the wind you set is kept', (tester) async {
    await show(tester, wind: (_) async => null);
    await open(tester);
    expect(find.textContaining('A made-up wind'), findsOneWidget);
    tester.widget<WindRing>(find.byType(WindRing)).onTurn(90, 33);
    await tester.pump();
    await Scrollable.ensureVisible(tester.element(find.text('Use the wind there now')), alignment: 0.5);
    await tester.pump();
    await tester.tap(find.text('Use the wind there now'));
    await run(tester, 3);
    expect(find.textContaining('The wind you set: 33 km/h from E'), findsOneWidget);
  });

  testWidgets('a cloud that misses you is no all-clear', (tester) async {
    await show(tester);
    await open(tester);
    expect(find.text('This cloud misses you'), findsOneWidget);
    expect(find.textContaining('That doesn’t make it safe'), findsOneWidget);
    expect(colour(tester), OutlookState.soon);
    tester.widget<Slider>(find.byType(Slider)).onChanged!(0);
    await tester.pump();
    expect(colour(tester), OutlookState.soon);
  });

  testWidgets('its card folds away as the other one does, and comes back', (tester) async {
    await show(tester);
    await open(tester);
    final low = tester.getCenter(find.byType(WindRing)).dy;
    await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
    await run(tester);
    final button = find.byWidgetPredicate((w) => w is Semantics && w.properties.hint == 'Opens the panel');
    expect(button, findsOneWidget);
    expect(tester.getCenter(find.byType(WindRing)).dy, greaterThan(low), reason: 'it has the whole map');
    // The phone's back button still leads to the blast, with its card open.
    await tester.binding.handlePopRoute();
    await run(tester);
    expect(find.byType(FalloutDeck), findsNothing);
    expect(find.textContaining('You are').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('from the air there is hardly any, and it can be tried from the ground', (tester) async {
    await show(tester, bomb: const NuclearDetails(yieldKt: 100));
    expect(find.textContaining('little fallout comes down near by'), findsOneWidget);
    await open(tester, label: 'Play the fallout from the ground');
    expect(find.byType(FalloutDeck), findsOneWidget);
    expect(find.byType(PolygonLayer), findsOneWidget);
    // Which leaves the bomb, and so the odds, as they were.
    await tester.tap(find.text('Back to the blast'));
    await run(tester, 3);
    expect(find.textContaining('little fallout comes down near by'), findsOneWidget);
  });

  testWidgets('back is to the blast first, by the button or the phone’s own', (tester) async {
    for (final phone in [false, true]) {
      await show(tester);
      await open(tester);
      expect(find.byType(FalloutDeck), findsOneWidget);
      if (phone) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.text('Back to the blast'));
      }
      await run(tester, 3);
      expect(find.byType(FalloutDeck), findsNothing);
      expect(find.byType(WindRing), findsNothing);
      expect(find.textContaining('You are'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  for (final (name, size, text, theme) in [
    ('phone', const Size(400, 860), 1.0, AppTheme.light()),
    ('small', const Size(360, 640), 1.3, AppTheme.dark()),
    ('side', const Size(844, 390), 1.0, AppTheme.light()),
    ('wide', const Size(1280, 760), 1.0, AppTheme.light()),
    ('night', const Size(400, 860), 1.0, AppTheme.nightVision()),
  ]) {
    testWidgets('it fits: $name', (tester) async {
      await show(tester, size: size, text: text, theme: theme);
      if (name == 'phone') await photo(tester, 'fallout-before');
      await open(tester);
      await run(tester, 10);
      expect(tester.takeException(), isNull);
      await photo(tester, 'fallout-$name');
      expect(find.text('An estimate, for practice.').hitTestable(), findsOneWidget, reason: 'without scrolling');
      expect(find.byType(Slider).hitTestable(), findsOneWidget, reason: 'so is the hour');
      // The bomb, and the handle that turns the wind, are where they can be
      // seen and touched.
      final map = tester.getRect(find.byType(FlutterMap)), ring = tester.widget<WindRing>(find.byType(WindRing));
      final centre = tester.getCenter(find.byType(WindRing));
      expect(map.contains(centre), isTrue);
      expect(
        find.byType(WindRing).hitTestable(at: Alignment.center),
        findsNothing,
        reason: 'only its handle is touched',
      );
      final handle = centre + ring.scale.handleOf(270, 20);
      expect(map.deflate(8).contains(handle), isTrue, reason: '$handle in $map');
      expect(tester.getRect(find.byType(AnswerDeck)).contains(handle), isFalse);
    });
  }
}

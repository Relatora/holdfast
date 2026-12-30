/// The world on a phone: the way in, the three ways back, and what can be
/// done there.
library;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart' show MapCamera;
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/centre_panels.dart';
import 'package:holdfast/centre/globe/globe.dart';
import 'package:holdfast/centre/home_link.dart';
import 'package:holdfast/centre/pocket_world.dart';
import 'package:holdfast/centre/week_line.dart';
import 'package:holdfast/centre/world_model.dart';
import 'package:holdfast/centre/world_on_map.dart';
import 'package:holdfast/centre/world_view.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/home/home_deck.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/placement/place_deck.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/warning/warning_view.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../photo.dart';
import 'centre_harness.dart';

void main() {
  const phone = Size(390, 844);
  final world = find.byType(PocketWorld), map = find.byType(HomeScreen).hitTestable();
  final button = find.byTooltip('The world');
  WorldModel model(WidgetTester tester) => tester.element(find.byType(WorldView)).read<WorldModel>();
  MapCamera camera(WidgetTester tester) =>
      MapCamera.of(tester.element(find.byType(WorldOnMap, skipOffstage: false)));

  Future<Centre> open(
    WidgetTester tester, {
    Size size = phone,
    String? world,
    int status = 200,
    ThemeData? theme,
    bool still = false,
    double textScale = 1,
  }) async {
    final centre = await showCentre(
      tester,
      platform: TargetPlatform.android,
      size: size,
      home: true,
      world: world,
      status: status,
      theme: theme,
      still: still,
      textScale: textScale,
    );
    await tester.tap(button);
    await settle(tester, 24);
    return centre;
  }

  testWidgets('starts on the map, and asks nobody for the world until it is opened', (tester) async {
    final centre = await showCentre(tester, platform: TargetPlatform.android, size: phone, home: true);
    expect(map, findsOneWidget);
    expect(world, findsNothing);
    expect(centre.asked, 0);
    await tester.tap(button);
    await settle(tester);
    expect(world, findsOneWidget);
    expect(map, findsNothing);
    expect(centre.asked, 1);
    expect(find.text('Magnitude 7.1'), findsOneWidget);
    await putAway(tester);
  });

  for (final (name, back) in <(String, Future<void> Function(WidgetTester))>[
    ('My map', (tester) => tester.tap(find.text('My map'))),
    ('the button on the same spot', (tester) => tester.tap(find.byTooltip('Back to my map'))),
    ('the phone\'s own back', (tester) async => tester.binding.handlePopRoute()),
  ]) {
    testWidgets('$name leads back to the map as it was', (tester) async {
      await showCentre(tester, platform: TargetPlatform.android, size: phone, home: true);
      await tester.drag(find.byType(HomeScreen), const Offset(-70, 40));
      await settle(tester, 20);
      final was = camera(tester), spot = tester.getCenter(button);
      await tester.tap(button);
      await settle(tester);
      expect(tester.getCenter(find.byTooltip('Back to my map')), spot);

      await back(tester);
      await settle(tester);
      expect(world, findsNothing);
      expect(map, findsOneWidget);
      expect(camera(tester).center, was.center);
      expect(camera(tester).zoom, was.zoom);
      await putAway(tester);
    });
  }

  testWidgets('Back out of the world leaves what is open on the map alone', (tester) async {
    await showCentre(tester, platform: TargetPlatform.android, size: phone, home: true, still: true);
    await tester.tap(button);
    await settle(tester);
    final event = model(tester).events.first;
    await tester.tap(find.text('My map'));
    await settle(tester);
    final link = tester.widget<HomeScreen>(find.byType(HomeScreen)).link!;
    link.side!.act(HomeAction.nearest);
    await settle(tester);
    final nearest = find.byType(NearestDeck, skipOffstage: false);
    expect(nearest, findsOneWidget);
    // One of the world's events, tapped on the map.
    link.onEvent(event);
    await settle(tester);
    expect(world, findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(world, findsNothing);
    expect(nearest, findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(nearest, findsNothing);
    // On the map alone, Back leaves the app: nothing holds on to it.
    final route = ModalRoute.of(tester.element(find.byType(HomeScreen)))!;
    expect(route.popDisposition, RoutePopDisposition.bubble);
    await putAway(tester);
  });

  testWidgets('an event is looked at on the map, and My map still means one\'s own', (tester) async {
    await open(tester);
    final was = camera(tester).center;
    await tester.tap(find.text('Take me there'));
    await settle(tester, 30);
    await tester.tap(find.text('Open on the map'));
    await settle(tester, 20);
    expect(map, findsOneWidget);
    expect(camera(tester).center.longitude, closeTo(142, 1));
    // It is there to be seen, by its name.
    expect(find.text('Magnitude 7.1'), findsWidgets);

    await tester.tap(button);
    await settle(tester);
    expect(model(tester).chosen?.id, 'q1', reason: 'the globe is as it was left');
    await tester.tap(find.text('My map'));
    await settle(tester, 20);
    expect(const LatLng(45.42, -75.69).longitude, closeTo(camera(tester).center.longitude, 1));
    expect(camera(tester).center.longitude, closeTo(was.longitude, 0.01));
    await putAway(tester);
  });

  testWidgets('Next goes from one to the next, and More says whose word it is', (tester) async {
    await open(tester);
    await tester.tap(find.text('Next'));
    await settle(tester, 30);
    final event = model(tester).chosen!;
    expect(find.text(event.title), findsOneWidget);
    await tester.tap(find.text('More'));
    await settle(tester);
    expect(find.byType(DetailPanel), findsOneWidget);
    expect(find.text('Source: ${event.source}'), findsOneWidget);
    expect(find.text('Where this comes from'), findsOneWidget);
    // Back closes that first.
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(DetailPanel), findsNothing);
    expect(world, findsOneWidget);
    await putAway(tester);
  });

  testWidgets('kinds are switched off and on, one or all', (tester) async {
    final centre = await open(tester);
    await tester.tap(find.text('Earthquakes 2'));
    await settle(tester);
    expect(centre.settings.watchHidden, {'quake'});
    expect(find.text('Magnitude 7.1'), findsNothing);
    await tester.tap(find.text('Hide all'));
    await settle(tester);
    expect(find.text('Nothing watched'), findsOneWidget);
    expect(find.textContaining('Tap a kind above'), findsOneWidget);
    await tester.tap(find.text('Show all'));
    await settle(tester);
    expect(centre.settings.watchHidden, isEmpty);
    await putAway(tester);
  });

  testWidgets('the tour, the week and the flat map', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('A tour of the largest events'));
    await settle(tester);
    expect(find.text('End the tour'), findsOneWidget);
    final first = model(tester).chosen;
    await tester.pump(const Duration(seconds: 7));
    await settle(tester, 4);
    expect(model(tester).chosen, isNot(first));

    // The week takes the place of the kinds, and ends the tour.
    await tester.tap(find.byTooltip('The past week'));
    await settle(tester);
    expect(find.text('End the tour'), findsNothing);
    expect(find.byType(WeekLine), findsOneWidget);
    expect(model(tester).isLive, isFalse);
    await tester.tap(find.byTooltip('Back to now'));
    await settle(tester);
    expect(model(tester).isLive, isTrue);
    expect(find.byType(WeekLine), findsNothing);
    // Also when it was stopped somewhere in the past.
    await tester.tap(find.byTooltip('The past week'));
    await settle(tester);
    await tester.tap(find.byTooltip('Pause'));
    await settle(tester, 3);
    expect(model(tester).isLive, isFalse);
    await tester.tap(find.byTooltip('Back to now'));
    await settle(tester);
    expect(model(tester).isLive, isTrue);

    await tester.tap(find.byTooltip('Unroll it into a flat map'));
    await settle(tester, 20);
    expect(find.byTooltip('Roll it up into a globe'), findsOneWidget);
    await putAway(tester);
  });

  testWidgets('no way out leaves the map in the past', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('The past week'));
    await settle(tester);
    // To where something begins that is there already.
    for (var i = 0; i < 80 && find.text('Take me there').evaluate().isEmpty; i++) {
      await settle(tester, 1);
    }
    await tester.tap(find.byTooltip('Pause'));
    await settle(tester, 3);
    await tester.tap(find.text('Take me there'));
    await settle(tester, 30);
    final shown = model(tester);
    expect(shown.isLive, isFalse);
    await tester.tap(find.text('Open on the map'));
    await settle(tester, 20);
    expect(map, findsOneWidget);
    expect(shown.isLive, isTrue);
    await tester.tap(button);
    await settle(tester);
    expect(find.byType(WeekLine), findsNothing);
    await putAway(tester);
  });

  testWidgets('Back closes the menu first', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('What the globe shows'));
    await settle(tester);
    expect(find.text('Day and night'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('Day and night'), findsNothing);
    expect(world, findsOneWidget);
    await putAway(tester);
  });

  testWidgets('two fingers go closer, and at last on to the map there', (tester) async {
    await open(tester);
    final globe = tester.getCenter(find.byType(Globe));
    final controller = tester.widget<Globe>(find.byType(Globe)).controller;
    Future<void> pinch() async {
      final a = await tester.startGesture(globe - const Offset(20, 0), pointer: 7);
      final b = await tester.startGesture(globe + const Offset(20, 0), pointer: 8);
      for (var i = 0; i < 12; i++) {
        await a.moveBy(const Offset(-8, 0));
        await b.moveBy(const Offset(8, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await a.up();
      await b.up();
      await settle(tester, 4);
    }

    await pinch();
    expect(controller.zoom, greaterThan(2));
    await pinch();
    await pinch();
    await settle(tester);
    expect(map, findsOneWidget);
    await putAway(tester);
  });

  group('what begins outside the app is seen, though the world is in front:', () {
    const channel = MethodChannel('holdfast/world'), links = MethodChannel('holdfast/links');
    final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    final waiting = <String, Object>{};

    setUp(() {
      waiting.clear();
      messenger
        ..setMockMethodCallHandler(channel, (call) async => waiting.remove(call.method))
        ..setMockMethodCallHandler(links, (_) async => waiting.remove('link'));
    });
    tearDown(
      () => messenger
        ..setMockMethodCallHandler(channel, null)
        ..setMockMethodCallHandler(links, null),
    );

    Future<void> comeBack(WidgetTester tester) async {
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester, 20);
    }

    testWidgets('a report from the home screen', (tester) async {
      await open(tester);
      waiting['pressed'] = {'what': 'report', 'kind': 'fire'};
      await comeBack(tester);
      expect(world, findsNothing);
      expect(find.byType(PlaceDeck).hitTestable(), findsOneWidget);
      await putAway(tester);
    });

    testWidgets('the nearest help', (tester) async {
      await open(tester);
      waiting['pressed'] = {'what': 'nearest', 'kind': 'medical'};
      await comeBack(tester);
      expect(world, findsNothing);
      expect(map, findsOneWidget);
      await putAway(tester);
    });

    for (final (what, link) in [
      ('the way to a place', 'geo:45.43,-75.70?q=45.43,-75.70'),
      ('a search', 'geo:0,0?q=Main+Street'),
    ]) {
      testWidgets('$what from another app', (tester) async {
        await open(tester);
        waiting['link'] = link;
        await comeBack(tester);
        expect(world, findsNothing);
        await putAway(tester);
      });
    }
  });

  group('a warning about where you are', () {
    void gas(Centre centre) {
      final now = DateTime.now();
      centre.hazards.receive([
        HazardEvent.report(
          'gas-1',
          Hazard(
            id: 'gas',
            type: HazardType.gasLeak,
            severity: HazardSeverity.extreme,
            latitude: homeLat,
            longitude: homeLon,
            reportedAt: now,
            reportedBy: 'someone',
          ),
        ),
      ]);
    }

    WarningShow show(WidgetTester tester) =>
        tester.widget<WarningDisc>(find.byType(WarningDisc, skipOffstage: false)).show;

    testWidgets('brings the map forward', (tester) async {
      final centre = await open(tester);
      gas(centre);
      await settle(tester, 12);
      expect(world, findsNothing);
      expect(show(tester).warning?.hazard?.id, 'gas');
      expect(find.text(show(tester).warning!.headline).hitTestable(), findsWidgets);
      await putAway(tester);
    });

    testWidgets('waits for no longer than an open page', (tester) async {
      final centre = await open(tester);
      await tester.tap(find.text('More'));
      await settle(tester);
      gas(centre);
      await settle(tester, 12);
      await tester.binding.handlePopRoute();
      await settle(tester, 30);
      expect(world, findsNothing);
      expect(show(tester).warning?.hazard?.id, 'gas');
      await putAway(tester);
    });

    testWidgets('comes for a half-made report too, once', (tester) async {
      final centre = await open(tester);
      final event = model(tester).events.first;
      await tester.tap(find.text('My map'));
      await settle(tester);
      final link = tester.widget<HomeScreen>(find.byType(HomeScreen)).link!;
      link.side!.act(HomeAction.report);
      await settle(tester);
      link.onEvent(event);
      await settle(tester);
      expect(world, findsOneWidget);
      gas(centre);
      await settle(tester);
      expect(world, findsNothing);
      link.onEvent(event);
      await settle(tester);
      expect(world, findsOneWidget, reason: 'you have been told where to look');
      await putAway(tester);
    });
  });

  testWidgets('the scene in the panel stands still from the moment the battery is saved', (tester) async {
    final centre = await open(tester);
    /// How often it and the globe were painted in two seconds.
    Future<(int, int)> painted() async {
      final boundaries = [
        for (final type in [MovingMark, Globe])
          tester.renderObject<RenderRepaintBoundary>(
            find.descendant(of: find.byType(type), matching: find.byType(RepaintBoundary)).first,
          ),
      ];
      int count(RenderRepaintBoundary b) => b.debugSymmetricPaintCount + b.debugAsymmetricPaintCount;
      final before = [for (final b in boundaries) count(b)];
      // Two seconds on a screen with sixty frames a second.
      for (var i = 0; i < 125; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      return (count(boundaries[0]) - before[0], count(boundaries[1]) - before[1]);
    }

    final (mark, globe) = await painted();
    // Smooth, and no more than that.
    expect(mark, inInclusiveRange(24, 32));
    expect(globe, inInclusiveRange(55, 75));
    centre.settings.batterySaver = true;
    await settle(tester, 20);
    expect(await painted(), (0, 0));
    await putAway(tester);
  });

  testWidgets('says so when the map server does not answer', (tester) async {
    await open(tester, status: 500);
    expect(find.text('No picture of the world yet'), findsOneWidget);
    expect(find.textContaining('Your map works without it'), findsOneWidget);
    await putAway(tester);
  });

  testWidgets('an old picture says how old it is', (tester) async {
    await open(tester, world: smallWorld(DateTime.now().subtract(const Duration(hours: 5))));
    expect(find.textContaining('as it was 5 hours ago'), findsOneWidget);
    await putAway(tester);
  });

  testWidgets('a window that grows becomes the command centre, and the map is still the same', (tester) async {
    await showCentre(tester, size: const Size(900, 700), home: true);
    final was = tester.state(find.byType(HomeScreen, skipOffstage: false));
    await tester.tap(button);
    await settle(tester);
    expect(world, findsOneWidget);
    tester.view.physicalSize = const Size(1440, 900);
    await settle(tester);
    expect(world, findsNothing);
    expect(find.byType(LeadPanel), findsOneWidget);
    expect(button, findsNothing, reason: 'the bar has the way there');
    expect(tester.state(find.byType(HomeScreen, skipOffstage: false)), same(was));
    await putAway(tester);
  });

  testWidgets('the globe keeps its room, and everything fits, on small phones and on their side', (tester) async {
    for (final (name, size, text, theme, still) in [
      ('dusk', phone, 1.0, AppTheme.dark(), false),
      ('small', const Size(360, 640), 1.3, AppTheme.light(), false),
      ('side', const Size(800, 360), 1.0, AppTheme.dark(), false),
      ('night', const Size(400, 860), 1.0, AppTheme.nightVision(), true),
      ('tablet', const Size(800, 1200), 1.0, AppTheme.light(), false),
    ]) {
      await open(tester, size: size, textScale: text, theme: theme, still: still);
      expect(tester.takeException(), isNull, reason: name);
      final room = tester.getSize(find.byType(Globe));
      expect(room.height, greaterThan(size.height * 0.5), reason: name);
      await photo(tester, 'pocket-$name');
      await tester.tap(find.text('Take me there'), warnIfMissed: false);
      await settle(tester, 30);
      expect(tester.takeException(), isNull, reason: name);
      await photo(tester, 'pocket-$name-near');
      await tester.tap(find.byTooltip('The past week'));
      await settle(tester, 6);
      expect(tester.takeException(), isNull, reason: name);
      await photo(tester, 'pocket-$name-week');
      await putAway(tester);
    }
  });
}

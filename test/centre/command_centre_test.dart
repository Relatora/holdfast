import 'package:flutter_map/flutter_map.dart' show MapCamera;
import 'package:holdfast/centre/globe/globe_controller.dart';
import 'package:holdfast/centre/home_link.dart';
import 'package:holdfast/centre/world_on_map.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/centre_bar.dart';
import 'package:holdfast/centre/centre_panels.dart';
import 'package:holdfast/centre/week_line.dart';
import 'package:holdfast/centre/world_event.dart';
import 'package:holdfast/centre/world_model.dart';
import 'package:holdfast/centre/world_view.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/warning/warning_view.dart';
import 'package:holdfast/theme/holdfast_colors.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../photo.dart';
import 'centre_harness.dart';

void main() {
  WorldModel model(WidgetTester tester) => tester.element(find.byType(WorldView)).read<WorldModel>();
  final bar = find.byType(CentreBar);
  Finder tool(String name) => find.descendant(of: bar, matching: find.text(name));
  final world = find.byType(WorldView);
  // Laid out but not painted while it is covered.
  final map = find.byType(HomeScreen).hitTestable();

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key, {bool control = false}) async {
    if (control) await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(key);
    if (control) await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await settle(tester);
  }

  testWidgets('opens on the world, with the map behind it', (tester) async {
    await showCentre(tester);
    expect(world, findsOneWidget);
    expect(map, findsNothing);
    expect(find.descendant(of: find.byType(LeadPanel), matching: find.text('Magnitude 7.1')), findsOneWidget);

    await tester.tap(tool('My area'));
    await settle(tester);
    expect(world, findsNothing);
    expect(map, findsOneWidget);
    expect(find.text('Choose a map'), findsOneWidget);
    await putAway(tester);
  });

  testWidgets('on the map first, for those who chose that', (tester) async {
    final centre = await showCentre(tester, prefs: {'startWithWorld': false, 'onboardingDismissed': true});
    expect(map, findsOneWidget);
    expect(centre.asked, 0, reason: 'nobody looks at the world yet');
    await tester.tap(tool('The world'));
    await settle(tester);
    expect(centre.asked, greaterThan(0));
    await putAway(tester);
  });

  testWidgets('a phone and a small window have the map as always', (tester) async {
    for (final (platform, size) in [
      (TargetPlatform.android, const Size(1440, 900)),
      (TargetPlatform.windows, const Size(1000, 700)),
    ]) {
      final centre = await showCentre(tester, platform: platform, size: size);
      expect(bar, findsNothing);
      expect(map, findsOneWidget);
      expect(centre.asked, 0);
      await putAway(tester);
    }
  });

  testWidgets('a half-made report is still there after looking at the world, or in a smaller window', (tester) async {
    await showCentre(tester);
    await tester.tap(tool('Report'));
    await settle(tester);
    expect(map, findsOneWidget, reason: 'reports are placed on the map');
    await tester.tap(find.text('Gas leak').hitTestable());
    await settle(tester);
    final step = find.text('Gas leak');
    expect(step, findsWidgets);
    final screen = tester.state(find.byType(HomeScreen));

    await tester.tap(tool('The world'));
    await settle(tester);
    expect(map, findsNothing);
    await tester.tap(tool('My area'));
    await settle(tester);
    expect(step.hitTestable(), findsWidgets);

    tester.view.physicalSize = const Size(700, 900);
    await settle(tester);
    expect(bar, findsNothing);
    expect(step.hitTestable(), findsWidgets);
    tester.view.physicalSize = const Size(1440, 900);
    await settle(tester);
    expect(bar, findsOneWidget);
    expect(step.hitTestable(), findsWidgets);
    expect(tester.state(find.byType(HomeScreen)), same(screen));
    await putAway(tester);
  });

  group('the search of the map', () {
    SearchController search(WidgetTester tester) =>
        tester.widget<SearchAnchor>(find.byType(SearchAnchor)).searchController!;

    testWidgets('opens for directions, from the world', (tester) async {
      await showCentre(tester);
      await tester.tap(tool('Directions'));
      await settle(tester);
      expect(map, findsNothing, reason: 'the search lies over it');
      expect(
        tester
            .widget<Offstage>(find.ancestor(of: find.byType(HomeScreen), matching: find.byType(Offstage)).first)
            .offstage,
        isFalse,
      );
      expect(search(tester).isOpen, isTrue);
      await putAway(tester);
    });

    testWidgets('takes over what Ctrl K was asked for', (tester) async {
      await showCentre(tester);
      await press(tester, LogicalKeyboardKey.keyK, control: true);
      await tester.enterText(find.byType(TextField).last, 'pharmacy');
      await settle(tester, 3);
      await tester.tap(find.text('Find “pharmacy” on the map'));
      await settle(tester);
      expect(search(tester).isOpen, isTrue);
      expect(search(tester).text, 'pharmacy');
      await putAway(tester);
    });

    testWidgets('puts a half-made report away when directions are asked for, and not for Ctrl F', (tester) async {
      await showCentre(tester);
      await tester.tap(tool('Report'));
      await settle(tester);
      await tester.tap(find.text('Gas leak').hitTestable());
      await settle(tester);
      await press(tester, LogicalKeyboardKey.keyF, control: true);
      expect(find.text('Gas leak').hitTestable(), findsWidgets);

      await tester.tap(tool('Directions'));
      await settle(tester);
      expect(search(tester).isOpen, isTrue);
      expect(find.text('Gas leak').hitTestable(), findsNothing);
      await putAway(tester);
    });
  });

  group('further into the world than the globe goes', () {
    HomeSide home(WidgetTester tester) => tester.state<State<HomeScreen>>(find.byType(HomeScreen, skipOffstage: false)) as HomeSide;
    MapCamera camera(WidgetTester tester) =>
        MapCamera.of(tester.element(find.byType(WorldOnMap, skipOffstage: false)));
    bool lit(WidgetTester tester) => tester.widget<CentreBar>(bar).world;

    /// Turns the wheel over the middle until [done].
    Future<void> wheel(WidgetTester tester, double by, bool Function() done) async {
      final mouse = TestPointer(1, PointerDeviceKind.mouse)..hover(const Offset(720, 450));
      for (var i = 0; i < 40 && !done(); i++) {
        await tester.sendEventToBinding(mouse.scroll(Offset(0, by)));
        await settle(tester, 3);
      }
      await settle(tester);
    }

    testWidgets('the wheel lands on the map, still in the world, and leads back to the globe', (tester) async {
      await showCentre(tester, home: true);
      final globe = tester.widget<WorldView>(world).globe;
      final before = camera(tester).center;
      globe.show(const LatLng(-18, 36), 6);
      await settle(tester, 3);

      await wheel(tester, -100, () => map.evaluate().isNotEmpty);
      expect(map, findsOneWidget);
      expect(camera(tester).center.latitude, closeTo(-18, 4));
      expect(camera(tester).center.longitude, closeTo(36, 4));
      expect(lit(tester), isTrue, reason: 'this is not where the person is');

      await wheel(tester, 100, () => map.evaluate().isEmpty);
      expect(world, findsOneWidget);
      expect(globe.lat, closeTo(-18, 5));
      expect(globe.lon, closeTo(36, 5));
      expect(globe.zoom, lessThan(GlobeController.maxZoom));

      // Out of sight, the map went home.
      expect(camera(tester).center.latitude, closeTo(before.latitude, 0.01));
      await tester.tap(tool('My area'));
      await settle(tester);
      expect(lit(tester), isFalse);
      expect(camera(tester).center.longitude, closeTo(before.longitude, 0.01));
      await putAway(tester);
    });

    testWidgets('it is there at once, and not by way of the person\'s own area', (tester) async {
      await showCentre(tester, home: true);
      tester.widget<WorldView>(world).onMap(const LatLng(-18, 36), 7);
      await tester.pump();
      expect(camera(tester).center.latitude, closeTo(-18, 1));
      await settle(tester);
      expect(camera(tester).zoom, 7);
      home(tester).flyTo(const LatLng(-40, -120), 7);
      await settle(tester, 20);
      expect(find.text('No reports around this spot'), findsOneWidget);
      await putAway(tester);
    });

    testWidgets('My area means it, from there too', (tester) async {
      await showCentre(tester, home: true);
      final before = camera(tester).center;
      tester.widget<WorldView>(world).onMap(const LatLng(-18, 36), 7);
      await settle(tester);
      await tester.tap(tool('My area'));
      await settle(tester, 20);
      expect(map, findsOneWidget);
      expect(lit(tester), isFalse);
      expect(camera(tester).center.latitude, closeTo(before.latitude, 0.01));

      // At home, zooming out is only zooming out.
      await wheel(tester, 100, () => camera(tester).zoom <= 2.1);
      expect(map, findsOneWidget);
      await putAway(tester);
    });

    testWidgets('the event that was looked at is on the map, and leads back', (tester) async {
      await showCentre(tester, home: true);
      final events = model(tester);
      final flood = events.events.firstWhere((e) => e.id == 'f1');
      tester.widget<WorldView>(world).onMap(LatLng(flood.lat, flood.lon), 7);
      await settle(tester);
      final mark = find.descendant(of: find.byType(WorldOnMap), matching: find.byIcon(WorldKind.flood.icon));
      expect(mark, findsOneWidget);
      expect(find.textContaining('All clear').hitTestable(), findsNothing);
      expect(find.textContaining('from this spot'), findsOneWidget);
      expect(find.descendant(of: find.byType(WorldOnMap), matching: find.text(flood.title)), findsOneWidget);

      await tester.tap(mark);
      await settle(tester);
      expect(world, findsOneWidget);
      expect(events.chosen?.id, 'f1');

      // At home there are only the map's own hazards.
      await tester.tap(tool('My area'));
      await settle(tester);
      expect(find.byTooltip(flood.title), findsNothing);
      expect(mark, findsNothing);
      await putAway(tester);
    });

    testWidgets('a report begun there is not taken away', (tester) async {
      await showCentre(tester, home: true);
      tester.widget<WorldView>(world).onMap(const LatLng(-18, 36), 7);
      await settle(tester);
      home(tester).act(HomeAction.report);
      await settle(tester);
      expect(home(tester).comeHome(), isFalse);
      final there = camera(tester).center;
      await tester.tap(tool('My area'));
      await settle(tester);
      expect(find.text('Finish or cancel what is open here first.'), findsOneWidget);
      expect(camera(tester).center.latitude, closeTo(there.latitude, 0.01));
      await putAway(tester);
    });
  });

  group('a danger where you are', () {
    // Someone else's: about your own you need no warning.
    void gas(Centre centre) {
      final now = DateTime.now().toUtc();
      final hazard = Hazard(
        id: 'gas',
        type: HazardType.gasLeak,
        severity: HazardSeverity.extreme,
        latitude: homeLat,
        longitude: homeLon,
        reportedAt: now,
        reportedBy: 'someone',
      );
      centre.hazards.receive([HazardEvent.report('gas-1', hazard)]);
    }

    WarningShow show(WidgetTester tester) =>
        tester.widget<WarningDisc>(find.byType(WarningDisc, skipOffstage: false)).show;

    testWidgets('brings the map forward, and is not spent behind the globe', (tester) async {
      final centre = await showCentre(tester, home: true);
      expect(map, findsNothing);
      gas(centre);
      await settle(tester, 9);
      expect(map, findsOneWidget);
      expect(show(tester).warning?.hazard?.id, 'gas');
      expect(find.text(show(tester).warning!.headline).hitTestable(), findsWidgets);
      await putAway(tester);
    });

    testWidgets('waits for a half-made report, and does not keep the globe away', (tester) async {
      final centre = await showCentre(tester, home: true);
      await tester.tap(tool('Report'));
      await settle(tester);
      await tester.tap(tool('The world'));
      await settle(tester);
      gas(centre);
      await settle(tester);
      expect(map, findsOneWidget, reason: 'it is about you');
      await tester.tap(tool('The world'));
      await settle(tester);
      expect(map, findsNothing, reason: 'you have been told where to look');
      await putAway(tester);
    });
  });

  testWidgets('the keyboard goes with what is in front', (tester) async {
    await showCentre(tester);
    // Two of them have an escape: only the world's is in front.
    model(tester).chosen = model(tester).events.first;
    await press(tester, LogicalKeyboardKey.escape);
    expect(model(tester).chosen, isNull);

    await press(tester, LogicalKeyboardKey.keyR);
    expect(map, findsOneWidget);
    expect(find.text('Gas leak').hitTestable(), findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.text('Gas leak'), findsNothing);
    await press(tester, LogicalKeyboardKey.keyR);
    expect(find.text('Gas leak').hitTestable(), findsOneWidget, reason: 'the map has the keyboard now');
    await putAway(tester);
  });

  testWidgets('Ctrl K finds events and actions', (tester) async {
    await showCentre(tester);
    await press(tester, LogicalKeyboardKey.keyK, control: true);
    await tester.enterText(find.byType(TextField).last, 'mozam');
    await settle(tester, 3);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(model(tester).chosen?.id, 'f1');
    expect(find.byType(DetailPanel), findsOneWidget);

    await press(tester, LogicalKeyboardKey.keyK, control: true);
    await tester.enterText(find.byType(TextField).last, 'report');
    await settle(tester, 3);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('Gas leak').hitTestable(), findsOneWidget);
    await putAway(tester);
  });

  testWidgets('kinds are hidden, and arranged with the arrow keys, for good', (tester) async {
    final centre = await showCentre(tester);
    final watch = find.byType(WatchPanel);
    await tester.tap(find.descendant(of: watch, matching: find.text('Floods')));
    await settle(tester, 3);
    expect(model(tester).events.map((e) => e.kind), isNot(contains(WorldKind.flood)));
    expect(centre.settings.watchHidden, {'flood'});

    // The first grip is reached with Tab, and holds on to what it moves.
    final grip = find.bySemanticsLabel(RegExp('^Move ${WorldKind.values.first.plural}'));
    Focus.of(tester.element(find.descendant(of: grip, matching: find.byType(Icon)).first)).requestFocus();
    await tester.pump();
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(model(tester).kinds.indexOf(WorldKind.values.first), 2);
    expect(centre.settings.watchOrder[2], WorldKind.values.first.name);
    await putAway(tester);
  });

  testWidgets('all kinds are switched off at once, so that one can be looked at alone, and on again', (tester) async {
    final centre = await showCentre(tester);
    final all = find.widgetWithText(TextButton, 'All'), none = find.widgetWithText(TextButton, 'None');
    bool works(Finder button) => tester.widget<TextButton>(button).enabled;
    expect(works(all), isFalse, reason: 'everything is on already');
    var told = 0;
    centre.settings.addListener(() => told++);

    await tester.tap(none);
    await settle(tester, 6);
    expect(told, 1, reason: 'the globe is worked out once, not once a kind');
    expect(model(tester).events, isEmpty);
    expect(model(tester).count(WorldKind.flood), 1, reason: 'what there is still shows in the list');
    // A globe without anything on it must not pass for a quiet world.
    expect(find.text('Nothing watched'), findsOneWidget);
    expect(find.text('All quiet'), findsNothing);
    final field = find.ancestor(of: find.text('Nothing watched'), matching: find.byType(AnimatedContainer)).first;
    final colours = HoldfastColors.of(tester.element(field));
    expect((tester.widget<AnimatedContainer>(field).decoration! as BoxDecoration).color, isNot(colours.clear));
    expect(works(none), isFalse);
    await photo(tester, 'watch-none');

    await tester.tap(find.descendant(of: find.byType(WatchPanel), matching: find.text('Floods')));
    await settle(tester, 6);
    expect(model(tester).events.map((e) => e.kind).toSet(), {WorldKind.flood});
    expect(works(all) && works(none), isTrue);
    await photo(tester, 'watch-one');

    await tester.tap(all);
    await settle(tester, 6);
    expect(centre.settings.watchHidden, isEmpty);
    expect(model(tester).events.length, 4);
    await putAway(tester);
  });

  testWidgets('a screen reader switches a kind off and on again', (tester) async {
    final reader = tester.ensureSemantics();
    await showCentre(tester);
    final floods = find.semantics.byLabel(RegExp('^Floods, '));
    for (final shown in [false, true]) {
      tester.semantics.tap(floods);
      await settle(tester, 6);
      expect(model(tester).events.any((e) => e.kind == WorldKind.flood), shown);
    }
    await putAway(tester);
    reader.dispose();
  });

  testWidgets('a kind is dragged to another place', (tester) async {
    await showCentre(tester);
    final grip = find.bySemanticsLabel(RegExp('^Move ${WorldKind.values.first.plural}'));
    final drag = await tester.startGesture(tester.getCenter(grip), kind: PointerDeviceKind.mouse);
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await drag.up();
    await settle(tester);
    expect(model(tester).kinds.indexOf(WorldKind.values.first), greaterThan(0));
    await putAway(tester);
  });

  testWidgets('the week is replayed, up to now', (tester) async {
    await showCentre(tester);
    await tester.tap(find.byTooltip('Replay the week (Space)'));
    await settle(tester, 20);
    expect(model(tester).isLive, isFalse);
    expect(model(tester).events, isEmpty, reason: 'it had not happened yet');
    expect(find.text('Happening then'), findsOneWidget);
    await settle(tester, 130);
    expect(model(tester).isLive, isTrue);
    expect(find.byTooltip('Replay the week (Space)'), findsOneWidget);
    expect(find.descendant(of: find.byType(WeekLine), matching: find.text('Now')), findsOneWidget);
    await putAway(tester);
  });

  testWidgets('between two looks at the lists, only the globe moves on', (tester) async {
    await showCentre(tester);
    final world = model(tester), start = world.from;
    world.at = start;
    var told = 0, glided = 0;
    void onTold() => told++;
    void onGlide() => glided++;
    world.addListener(onTold);
    world.gliding.addListener(onGlide);
    for (var i = 1; i <= 5; i++) {
      world.glide(start.add(Duration(hours: i)));
    }
    expect((told, glided), (0, 5));
    expect(world.time, start.add(const Duration(hours: 5)));
    // Pausing there tells the lists where that is.
    world.at = world.time;
    expect(told, 1);
    expect(world.time, start.add(const Duration(hours: 5)));
    expect(world.gliding.value, isNull);
    world
      ..removeListener(onTold)
      ..gliding.removeListener(onGlide);
    await putAway(tester);
  });

  testWidgets('the patrol goes from one to the next until it is ended', (tester) async {
    await showCentre(tester);
    await tester.tap(find.text('Patrol'));
    await settle(tester);
    final first = model(tester).chosen!;
    expect(first.isMinor, isFalse);
    await settle(tester, 70);
    expect(model(tester).chosen, isNot(first));
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.text('End patrol'), findsNothing);
    expect(model(tester).chosen, isNull);
    await putAway(tester);
  });

  testWidgets('says so when the map server does not answer', (tester) async {
    await showCentre(tester, status: 503);
    expect(find.text('No picture of the world yet'), findsOneWidget);
    await tester.tap(tool('My area'));
    await settle(tester);
    expect(map, findsOneWidget);
    await putAway(tester);
  });

  testWidgets('everything fits in the least window with large words, and without motion', (tester) async {
    await showCentre(tester, size: const Size(1100, 640), textScale: 1.6, still: true);
    model(tester).chosen = model(tester).events.first;
    await settle(tester, 3);
    await tester.tap(tool('My area'));
    await settle(tester, 2);
    expect(map, findsOneWidget);
    await tester.tap(tool('The world'));
    await settle(tester, 2);
    expect(world, findsOneWidget);
    await putAway(tester);
  });
}

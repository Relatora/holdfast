import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/deck/answer_deck.dart';
import 'package:holdfast/deck/deck_fold.dart';
import 'package:holdfast/hazards/effects/survival_odds.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/training/blast_lab.dart';
import 'package:holdfast/training/blast_layer.dart';
import 'package:holdfast/training/mushroom_cloud.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo.dart';

/// The app's own letters: the test font's are far wider.
Future<void> _loadBarlow() async {
  final loader = FontLoader('Barlow');
  for (final f in Directory('assets/fonts').listSync(recursive: true).whereType<File>()) {
    final name = f.uri.pathSegments.last;
    if (name.startsWith('Barlow-') && name.endsWith('.ttf')) {
      loader.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
    }
  }
  await loader.load();
  final narrow = File('assets/fonts/BarlowCondensed-Bold.ttf').readAsBytes();
  await (FontLoader('Barlow Condensed')..addFont(narrow.then((b) => ByteData.sublistView(b)))).load();
}

final _theBomb = find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'The bomb');

void main() {
  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(400, 860),
    double text = 1,
    NuclearDetails? bomb,
    bool moving = false,
    ThemeData? theme,
  }) async {
    SharedPreferences.setMockInitialValues({'batterySaver': !moving});
    // Read from a picture that is worked out off the test's own clock.
    await tester.runAsync(SmokeSheet.make);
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
          home: BlastLab(blast: const LatLng(43, -82), bomb: bomb),
        ),
      ),
    );
    // The map is ready, the bomb is dropped, and it goes off.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('a bigger bomb, or standing closer, changes the odds', (tester) async {
    await show(tester);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('You are'), findsOneWidget);
    // Both pins are on the map from the start, clear of the bar on top of it.
    await tester.pump();
    final bar = tester.getRect(find.text('Tap to move'));
    final map = tester.getRect(find.byType(FlutterMap));
    for (final (what, at) in [
      ('the bomb', tester.getRect(_theBomb).bottomCenter),
      ('you', tester.getCenter(find.byIcon(Icons.person_rounded))),
    ]) {
      expect(map.contains(at), isTrue, reason: '$what at $at');
      expect(at.dy, greaterThan(bar.bottom));
    }
    expect(find.text('Outside'), findsOneWidget);
    expect(find.text('In a house'), findsOneWidget);
    expect(find.text('Under 1 in 100 live'), findsNothing);

    // Every kind is there to pick.
    for (final p in NuclearPreset.values) {
      expect(find.textContaining(p.label), findsOneWidget, reason: p.name);
    }
    final tsar = find.textContaining(NuclearPreset.tsar.label);
    await tester.ensureVisible(tsar);
    await tester.pump();
    await tester.tap(tsar);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('The bomb: 50 Mt of TNT'), findsOneWidget);
    expect(find.text('Under 1 in 100 live'), findsNWidgets(3));
  });

  bool goingOff(WidgetTester tester) => tester.state<BlastLayerState>(find.byType(BlastLayer)).goingOff;
  final rings = find.byType(CircleLayer);

  /// Until it is over: a frame starts it, and one more sees it end.
  Future<void> watch(WidgetTester tester) async {
    for (var i = 0; i < 70; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('it goes off when the page opens, and wherever it is moved to', (tester) async {
    await show(tester, moving: true);
    expect(goingOff(tester), isTrue);
    expect(rings, findsNothing, reason: 'the shock wave brings them');
    final bar = find.ancestor(of: find.text('Tap to move'), matching: find.byType(AnimatedOpacity));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.widget<AnimatedOpacity>(bar).opacity, 0, reason: 'the cloud climbs there');
    await watch(tester);
    expect(tester.widget<AnimatedOpacity>(bar).opacity, 1);
    expect(goingOff(tester), isFalse);
    expect(rings, findsOneWidget);
    await watch(tester);
    expect(goingOff(tester), isFalse, reason: 'it does not start over');

    // Another bomb changes the rings, not the place.
    final hBomb = find.textContaining(NuclearPreset.tsar.label);
    await tester.ensureVisible(hBomb);
    await tester.pump();
    await tester.tap(hBomb);
    await tester.pump(const Duration(milliseconds: 100));
    expect(goingOff(tester), isFalse);

    // Moving yourself doesn't set it off, moving the bomb does.
    Future<void> tapMap(Offset at) async {
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 400)); // It could still become a double tap.
      await tester.pump(const Duration(milliseconds: 20));
    }

    final spot = tester.getRect(find.byType(FlutterMap)).topCenter + const Offset(40, 200);
    await tester.tap(find.text('you'));
    await tester.pump();
    await tapMap(spot);
    expect(goingOff(tester), isFalse);
    await tester.tap(find.text('the bomb'));
    await tester.pump();
    final before = tester.getRect(_theBomb);
    await tapMap(spot + const Offset(-90, 30));
    expect(goingOff(tester), isTrue);
    expect(tester.getRect(_theBomb), isNot(before), reason: 'the cloud went there');
    expect(rings, findsNothing);
    double seconds() => tester.state<BlastLayerState>(find.byType(BlastLayer)).seconds;
    expect(seconds(), lessThan(0.1), reason: 'with the flash');
    expect(tester.widget<AnimatedOpacity>(bar).opacity, 1, reason: 'it is in use');
    // Again right away: from the start, but the screen doesn't keep flashing.
    await tapMap(spot);
    expect(seconds(), inInclusiveRange(0.5, 0.7));
    // And once that is a while ago, with it.
    await tester.pump(const Duration(seconds: 3));
    await tapMap(spot + const Offset(-60, 40));
    expect(seconds(), lessThan(0.1));
    await watch(tester);
    expect(goingOff(tester), isFalse);
    expect(rings, findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    // Leaving in the middle of it leaves nothing running.
    await show(tester, moving: true);
    expect(goingOff(tester), isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('it says it is simulating until the rings are there', (tester) async {
    await tester.runAsync(_loadBarlow);
    await show(tester, moving: true);
    final saying = find.text('Simulating…');
    await tester.pump(); // The frame that follows the tap shows it.
    expect(saying, findsOneWidget, reason: 'from the moment the page opens');
    await photo(tester, 'simulating');
    expect(rings, findsNothing);
    expect(
      tester
          .widgetList<Semantics>(find.ancestor(of: saying, matching: find.byType(Semantics)))
          .any((s) => s.properties.liveRegion ?? false),
      isTrue,
      reason: 'a screen reader hears it',
    );
    await watch(tester);
    expect(saying, findsNothing);
    expect(rings, findsOneWidget);

    // And again from the tap that moves the bomb, before anything is drawn.
    final spot = tester.getRect(find.byType(FlutterMap)).topCenter + const Offset(40, 220);
    await tester.tapAt(spot);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(goingOff(tester), isTrue);
    expect(saying, findsOneWidget);
    await watch(tester);
    expect(saying, findsNothing);

    // Leaving in the middle of it leaves nothing running.
    await tester.tapAt(spot + const Offset(0, 30));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('with the battery saver the rings and the cloud are just there', (tester) async {
    await show(tester);
    expect(goingOff(tester), isFalse);
    expect(rings, findsOneWidget);
    expect(find.text('Simulating…'), findsNothing, reason: 'there is nothing to wait for');
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'nothing moves');
  });

  final button = find.byWidgetPredicate((w) => w is Semantics && w.properties.hint == 'Opens the panel');
  final handle = find.byIcon(Icons.keyboard_arrow_down_rounded);
  bool folded(WidgetTester tester) => tester.widget<DeckFold>(find.byType(DeckFold)).progress.folded;

  /// The marker never rests, so it can't be waited for.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  for (final (name, size, moving) in const [
    ('a phone', Size(400, 860), true),
    ('a small phone', Size(360, 640), false),
    ('a phone on its side', Size(844, 390), true),
    ('a wide window', Size(1280, 760), true),
  ]) {
    testWidgets('on $name the card swipes down into a button, and the map has the page', (tester) async {
      await tester.runAsync(_loadBarlow);
      await show(tester, size: size, moving: moving);
      await settle(tester);
      final page = tester.getRect(find.byType(FlutterMap)), card = tester.getRect(find.byType(AnswerDeck));
      expect(page.bottom, size.height, reason: 'the map runs on under the card');

      // It scrolls, and still a pull at its top takes it away.
      final words = find.textContaining('You are');
      final list = tester.state<ScrollableState>(find.ancestor(of: words, matching: find.byType(Scrollable)).first);
      expect(list.position.maxScrollExtent, greaterThan(0));
      await tester.drag(words, Offset(0, card.height * 0.6));
      await settle(tester);
      expect(folded(tester), isTrue);
      expect(list.position.pixels, 0);
      // Both of you are still on the map, with the whole of it to be in.
      expect(page.contains(tester.getRect(_theBomb).bottomCenter), isTrue);
      final you = tester.getRect(find.byIcon(Icons.person_rounded)),
          fit = tester.getRect(find.byTooltip('Show both on the map'));
      expect(page.contains(you.center), isTrue);
      expect(tester.getRect(button).overlaps(fit), isFalse);
      expect(tester.getRect(button).overlaps(you), isFalse, reason: 'you are not under the button');
      expect(fit.overlaps(you), isFalse, reason: 'nor under the other one');

      // Where the card was is map now, and the answer getting worse is no
      // reason to come back.
      final to = tester.getCenter(find.byIcon(Icons.person_rounded)) + const Offset(3, 3);
      final before = tester.getRect(_theBomb);
      await tester.tapAt(to);
      await tester.pump(const Duration(milliseconds: 400));
      await settle(tester);
      expect(tester.getRect(_theBomb), isNot(before));
      expect(folded(tester), isTrue);

      await tester.tap(button);
      await settle(tester);
      expect(folded(tester), isFalse);
      // Further down the list the finger scrolls, both ways.
      await tester.drag(words, const Offset(0, -150));
      await settle(tester);
      final down = list.position.pixels;
      expect(down, greaterThan(50));
      await tester.dragFrom(card.center, const Offset(0, 40));
      await settle(tester);
      expect(list.position.pixels, lessThan(down));
      expect(folded(tester), isFalse);
      // And the handle is there for those who don't swipe.
      await tester.tap(handle);
      await settle(tester);
      expect(folded(tester), isTrue);
    });
  }

  for (final (width, text) in const [(320.0, 1.0), (360.0, 1.15), (412.0, 1.3)]) {
    testWidgets('each place and its odds are on one line, $width wide with letters $text', (tester) async {
      await tester.runAsync(_loadBarlow);
      await show(tester, size: Size(width, 700), text: text);
      expect(find.text('Nearly all live'), findsNWidgets(3));
      for (final (i, shelter) in Shelter.values.indexed) {
        final name = tester.getRect(find.text(shelter.label)),
            odds = tester.getRect(find.text('Nearly all live').at(i));
        expect(odds.left, greaterThan(name.right), reason: shelter.name);
        expect((odds.bottom - name.bottom).abs(), lessThan(8), reason: shelter.name);
      }
    });
  }

  testWidgets('it fits a small phone in large text, and a wide window', (tester) async {
    await tester.runAsync(_loadBarlow);
    await show(tester, size: const Size(340, 600), text: 2);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await show(tester, size: const Size(1300, 800));
    expect(tester.takeException(), isNull);
  });
}

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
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
    final bar = tester.getRect(find.text('Tap the map to move'));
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

  testWidgets('it goes off once, when the page opens', (tester) async {
    await show(tester, moving: true);
    expect(goingOff(tester), isTrue);
    expect(rings, findsNothing, reason: 'the shock wave brings them');
    final bar = find.ancestor(of: find.text('Tap the map to move'), matching: find.byType(AnimatedOpacity));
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

    // Nor does moving it: a flash with every tap is hard on the eyes.
    final map = tester.getRect(find.byType(FlutterMap)), before = tester.getRect(_theBomb);
    await tester.tapAt(map.center + const Offset(40, 60));
    await tester.pump(const Duration(milliseconds: 400)); // It could still become a double tap.
    await tester.pump(const Duration(milliseconds: 100));
    expect(goingOff(tester), isFalse);
    expect(tester.getRect(_theBomb), isNot(before), reason: 'the cloud went there');
    await tester.pumpWidget(const SizedBox());

    // Leaving in the middle of it leaves nothing running.
    await show(tester, moving: true);
    expect(goingOff(tester), isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('with the battery saver the rings and the cloud are just there', (tester) async {
    await show(tester);
    expect(goingOff(tester), isFalse);
    expect(rings, findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'nothing moves');
  });

  testWidgets('it fits a small phone in large text, and a wide window', (tester) async {
    await tester.runAsync(_loadBarlow);
    await show(tester, size: const Size(340, 600), text: 2);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await show(tester, size: const Size(1300, 800));
    expect(tester.takeException(), isNull);
  });
}

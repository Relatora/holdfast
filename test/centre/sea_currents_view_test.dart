/// The sea on the globe, on a phone and on Windows: asked by a tap, switched
/// off, and out of the way of everything else.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/centre_look.dart';
import 'package:holdfast/centre/centre_panels.dart';
import 'package:holdfast/centre/globe/globe.dart';
import 'package:holdfast/centre/world_model.dart';
import 'package:holdfast/centre/world_view.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../photo.dart';
import 'centre_harness.dart';
import 'sea_currents_test.dart' show seaOf;

/// The file of the layer, for looking at the pictures: flutter test
/// --dart-define=PHOTOS=true --dart-define=SEA=currents.png
const _real = String.fromEnvironment('SEA');

Future<Uint8List> _file() async {
  if (_real.isNotEmpty) return File(_real).readAsBytes();
  final sea = seaOf((lon, lat) => lon.abs() < 60 ? null : (east: 0.7, north: 0.7));
  final buffer = await ui.ImmutableBuffer.fromUint8List(sea.bytes);
  final codec = await ui.ImageDescriptor.raw(
    buffer,
    width: sea.wide,
    height: sea.high,
    pixelFormat: ui.PixelFormat.rgba8888,
  ).instantiateCodec();
  final png = await (await codec.getNextFrame()).image.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

void main() {
  final day = DateTime.now().toUtc().subtract(const Duration(days: 2));
  String world() {
    final all = jsonDecode(smallWorld(DateTime.now())) as Map<String, Object?>;
    all['layers'] = [
      {'id': 'currents', 'name': 'NOAA', 'day': day.toIso8601String(), 'file': 'currents-1.png'},
    ];
    return jsonEncode(all);
  }

  for (final (name, size, theme, letters, still) in [
    ('phone', const Size(400, 860), AppTheme.dark(), 1.0, false),
    ('small', const Size(360, 640), AppTheme.light(), 1.3, false),
    ('night', const Size(400, 860), AppTheme.nightVision(), 1.0, true),
    ('windows', const Size(1440, 900), AppTheme.dark(), 1.0, false),
    ('windows-light', const Size(1280, 760), AppTheme.light(), 1.0, false),
  ]) {
    final isPhone = size.width < 600;
    testWidgets('a tap on the sea says how it flows there ($name)', (tester) async {
      final file = (await tester.runAsync(_file))!;
      await showCentre(
        tester,
        platform: isPhone ? TargetPlatform.android : TargetPlatform.windows,
        size: size,
        home: isPhone,
        world: world(),
        layer: file,
        theme: theme,
        textScale: letters,
        still: still,
      );
      if (isPhone) await tester.tap(find.byTooltip('The world'));
      // The picture comes off the network, and is read by the engine.
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await settle(tester, 5);
      }
      final model = tester.element(find.byType(WorldView)).read<WorldModel>();
      expect(model.feed.currents, isNotNull);

      // The first time: should they stay?
      expect(find.text('Keep ocean currents?'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await photo(tester, 'sea-$name-ask');
      expect(find.text('Turn them off').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Keep them'));
      await settle(tester, 5);
      expect(find.text('Keep ocean currents?'), findsNothing);
      expect(model.settings.oceanCurrents, isTrue);
      await photo(tester, 'sea-$name');

      // Out in the Pacific, away from the earthquake.
      final globe = tester.widget<Globe>(find.byType(Globe));
      globe.controller.flyTo(-160, 25, zoom: 1.6);
      await settle(tester, 30);
      final box = tester.renderObject<RenderBox>(find.byType(Globe));
      Offset spot(LatLng at) => box.localToGlobal(
        globe.controller.view(box.size, covered: globe.covered).project(at.longitude, at.latitude).$1,
      );
      await tester.tapAt(spot(const LatLng(27, -165)));
      await settle(tester, 5);
      await photo(tester, 'sea-$name-asked');
      expect(model.spot!.latitude, closeTo(27, 0.5));
      expect(find.textContaining('not for navigation'), findsOneWidget);
      if (_real.isEmpty) expect(find.text('1.9 knots, going north-east'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // An event in its place, and the sea again, and enough of it.
      model.chosen = model.events.first;
      await settle(tester, 3);
      expect(model.spot, isNull);
      expect(find.textContaining('not for navigation'), findsNothing);
      await tester.tapAt(spot(const LatLng(27, -165)));
      await settle(tester, 5);
      await tester.tap(isPhone ? find.text('Done') : find.byTooltip('Close (Esc)').last);
      await settle(tester, 5);
      expect(model.spot, isNull);
      expect(find.textContaining('not for navigation'), findsNothing);

      // With nothing going on there is nothing next.
      if (isPhone) {
        model.watchEvery(false);
        await settle(tester, 3);
        await tester.tapAt(spot(const LatLng(27, -165)));
        await settle(tester, 5);
        expect(find.text('Done'), findsOneWidget);
        expect(find.text('Next'), findsNothing);
        model.watchEvery(true);
        await tester.tap(find.text('Done'));
        await settle(tester, 5);
        expect(find.text('Magnitude 7.1'), findsWidgets);
      }

      // Switched off, a tap on the sea is only that.
      await tester.tap(isPhone ? find.byTooltip('What the globe shows') : find.text('Layers'));
      await settle(tester, 5);
      await photo(tester, 'sea-$name-menu');
      final entry = find.textContaining('Ocean currents, ');
      await tester.ensureVisible(entry);
      await tester.tap(entry);
      await settle(tester, 3);
      await tester.tapAt(const Offset(5, 5));
      await settle(tester, 5);
      await tester.tapAt(spot(const LatLng(27, -165)));
      await settle(tester, 5);
      expect(model.spot, isNull);
      expect(tester.widget<Globe>(find.byType(Globe)).currents, isNull);
      expect(model.settings.oceanCurrents, isTrue, reason: 'only for now');
      await putAway(tester);
    });
  }

  testWidgets('a tap on its way to Next answers nothing when the question comes in between', (tester) async {
    final file = (await tester.runAsync(_file))!;
    await showCentre(
      tester,
      platform: TargetPlatform.android,
      size: const Size(400, 860),
      home: true,
      world: world(),
      layer: file,
      theme: AppTheme.dark(),
    );
    await tester.tap(find.byTooltip('The world'));
    await settle(tester, 20);
    // The currents are still on their way.
    final question = find.text('Keep ocean currents?'), next = tester.getCenter(find.text('Next'));
    expect(question, findsNothing);
    for (var i = 0; i < 40 && question.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(question, findsOneWidget);
    expect(tester.getRect(find.widgetWithText(CentreButton, 'Turn them off')).contains(next), isTrue);
    final settings = tester.element(find.byType(WorldView)).read<AppSettings>();
    await tester.tapAt(next);
    await settle(tester, 3);
    expect(settings.oceanCurrents, isNull);
    await tester.pump(AfterAMoment.wait);
    await settle(tester, 5);
    await tester.tapAt(next);
    await settle(tester, 3);
    expect(settings.oceanCurrents, isFalse);
    await putAway(tester);
  });

  for (final (name, prefs, asks, shows) in const [
    ('never asked', <String, Object>{}, true, true),
    ('kept', {'oceanCurrents': true}, false, true),
    ('turned off', {'oceanCurrents': false}, false, false),
    ('turned off in an older version', {'globeOff': ['currents', 'night']}, false, false),
  ]) {
    testWidgets('the currents, $name', (tester) async {
      final file = (await tester.runAsync(_file))!;
      await showCentre(tester, world: world(), layer: file, prefs: {'onboardingDismissed': true, ...prefs});
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await settle(tester, 5);
      }
      final model = tester.element(find.byType(WorldView)).read<WorldModel>(), settings = model.settings;
      Object? drawn() => tester.widget<Globe>(find.byType(Globe)).currents;
      expect(model.feed.currents, isNotNull);
      expect(find.text('Keep ocean currents?'), asks ? findsOneWidget : findsNothing);
      expect(drawn(), shows ? isNotNull : isNull);

      if (asks) {
        // It waits while something else is looked at.
        model.chosen = model.events.first;
        await settle(tester, 3);
        expect(find.text('Keep ocean currents?'), findsNothing);
        model.chosen = null;
        await settle(tester, 3);
        await tester.pump(AfterAMoment.wait);
        await settle(tester, 5);
        await tester.tap(find.text('Turn them off'));
        await settle(tester, 3);
        expect(find.text('Keep ocean currents?'), findsNothing);
        expect((settings.oceanCurrents, drawn()), (false, null));
      }

      // The menu is for now; what Settings says next counts again.
      model.showsCurrents = !model.showsCurrents;
      final now = model.showsCurrents;
      await settle(tester, 3);
      expect(drawn(), now ? isNotNull : isNull);
      expect(settings.oceanCurrents, !now);
      settings.batterySaver = true;
      expect(model.showsCurrents, now, reason: 'another setting has nothing to do with it');
      settings.oceanCurrents = now;
      settings.oceanCurrents = !now;
      await settle(tester, 3);
      expect(drawn(), now ? isNull : isNotNull);
      expect(settings.globeOff, name.contains('older') ? {'night'} : isEmpty);
      await putAway(tester);
    });
  }
}

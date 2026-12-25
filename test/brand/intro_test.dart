import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/brand/holdfast_mark.dart';
import 'package:holdfast/brand/intro_overlay.dart';
import 'package:holdfast/brand/intro_scene.dart';
import 'package:holdfast/centre/globe/world_outline.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app({required bool enabled, required bool animate, ValueChanged<bool>? onDontShowAgain, bool offerTour = false}) =>
    MaterialApp(
      builder: (context, child) => IntroOverlay(enabled: enabled, animate: animate, onDontShowAgain: onDontShowAgain, offerTour: offerTour, child: child!),
      home: Scaffold(
        body: Builder(builder: (context) => Text(IntroOverlay.wantsTour(context) ? 'the tour' : 'the map')),
      ),
    );

double _opacityOf(WidgetTester tester, String text) {
  final opacity = tester.widget<Opacity>(find.ancestor(of: find.text(text), matching: find.byType(Opacity)).first);
  return opacity.opacity;
}

void main() {
  testWidgets('switched off: the app shows straight away', (tester) async {
    await tester.pumpWidget(_app(enabled: false, animate: true));
    expect(find.text('the map'), findsOneWidget);
    expect(find.text('HOLDFAST'), findsNothing);
  });

  testWidgets('the story plays, then the message stays until a tap', (tester) async {
    await tester.pumpWidget(_app(enabled: true, animate: true));
    expect(_opacityOf(tester, IntroText.message), 0, reason: 'the words come after the storm');
    await tester.pump(); // the story starts once the first frame is up
    await tester.pump(const Duration(milliseconds: 6100));
    expect(_opacityOf(tester, IntroText.message), 1);
    expect(find.text(IntroText.report), findsOneWidget);
    await tester.tap(find.text('HOLDFAST'));
    await tester.pumpAndSettle();
    expect(find.text('HOLDFAST'), findsNothing);
    expect(find.text('the map'), findsOneWidget);
  });

  testWidgets('offers the tour until it has been seen, and closes into it', (tester) async {
    await tester.pumpWidget(_app(enabled: true, animate: false));
    expect(find.text(IntroText.tour), findsNothing);
    await tester.pumpWidget(_app(enabled: true, animate: false, offerTour: true));
    expect(find.byType(Checkbox), findsOneWidget, reason: 'one box, not one for each screen');
    await tester.tap(find.text(IntroText.tour));
    await tester.pumpAndSettle();
    expect(find.text('HOLDFAST'), findsNothing);
    expect(find.text('the tour'), findsOneWidget);
  });

  testWidgets('any key continues, and the key goes no further', (tester) async {
    await tester.pumpWidget(_app(enabled: true, animate: true));
    await tester.pump(const Duration(seconds: 1));
    final handled = await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    expect(handled, isTrue, reason: 'the map must not also jump to my location');
    await tester.pumpAndSettle();
    expect(find.text('HOLDFAST'), findsNothing);
  });

  for (final animate in [true, false]) {
    testWidgets('it never leaves by itself (${animate ? 'animated' : 'reduced motion'})', (tester) async {
      await tester.pumpWidget(_app(enabled: true, animate: animate));
      if (!animate) expect(_opacityOf(tester, IntroText.message), 1, reason: 'the finished frame at once');
      await tester.pump();
      await tester.pump(const Duration(minutes: 10));
      expect(find.text('HOLDFAST'), findsOneWidget);
      await tester.tap(find.text(IntroText.continueLabel));
      await tester.pumpAndSettle();
      expect(find.text('HOLDFAST'), findsNothing);
    });
  }

  testWidgets('ticking the box says so and leaves the intro up', (tester) async {
    final said = <bool>[];
    await tester.pumpWidget(_app(enabled: true, animate: false, onDontShowAgain: said.add));
    // Anywhere on the row: a near miss must not close the intro.
    await tester.tap(find.text(IntroText.dontShow));
    await tester.pump();
    expect(said, [true]);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
    expect(find.text('HOLDFAST'), findsOneWidget);
    await tester.tap(find.byType(Checkbox));
    expect(said, [true, false]);
  });

  testWidgets('from the keyboard: space ticks the box, Shift does nothing, Enter continues', (tester) async {
    final said = <bool>[];
    await tester.pumpWidget(_app(enabled: true, animate: false, onDontShowAgain: said.add));
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.altLeft);
    await tester.pump();
    expect(said, [true]);
    expect(find.text('HOLDFAST'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('HOLDFAST'), findsNothing);
  });

  testWidgets('a screen reader finds the box and the button, not the map behind', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_app(enabled: true, animate: false));
    expect(find.bySemanticsLabel(RegExp(IntroText.dontShow)), findsOneWidget);
    expect(find.bySemanticsLabel(IntroText.continueLabel), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('internet goes down')), findsOneWidget);
    expect(find.bySemanticsLabel('the map'), findsNothing);
    semantics.dispose();
  });

  testWidgets('the box and the button fit a small phone on its side, with large text', (tester) async {
    tester.view
      ..physicalSize = const Size(568, 320)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(_app(enabled: true, animate: false, offerTour: true));
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.byType(FilledButton)).bottom, lessThanOrEqualTo(320));
  });

  testWidgets('the box and the Settings switch are one choice', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    addTearDown(settings.dispose);
    await tester.pumpWidget(
      _app(enabled: true, animate: false, onDontShowAgain: (dontShow) => settings.showIntro = !dontShow),
    );
    await tester.tap(find.byType(Checkbox));
    expect((await AppSettings.load()).showIntro, isFalse, reason: 'remembered for the next start');
    settings.showIntro = true; // the switch in Settings
    expect((await AppSettings.load()).showIntro, isTrue);
  });

  testWidgets('the mark is not there until it lands', (tester) async {
    MarkProgress mark() => tester.widget<HoldfastMark>(find.byType(HoldfastMark)).progress;
    await tester.pumpWidget(_app(enabled: true, animate: true));
    await tester.pump();
    await tester.pump(Duration(milliseconds: (IntroTimes.landing * 1000).round() - 50));
    expect(mark().cage, 0, reason: 'the Earth is on its way to being it');
    await tester.pump(const Duration(milliseconds: 100));
    expect((mark().cage, mark().beacon), (1, 1));
  });

  test('the story can be told from anywhere, with or without the land', () {
    final world = WorldOutline.decode(ByteData.sublistView(File('assets/world/outline.bin').readAsBytesSync()));
    for (final home in [-180.0, -75.0, 0.0, 82.5, 180.0]) {
      for (var t = 0.0; t <= IntroTimes.end; t += 0.25) {
        final recorder = ui.PictureRecorder();
        IntroScenePainter(
          t: t,
          world: home == 0 ? null : world,
          mark: () => const Rect.fromLTWH(70, 80, 160, 160),
          home: home,
        ).paint(Canvas(recorder), const Size(300, 640));
        recorder.endRecording().dispose();
      }
    }
  });

  test('the mark paints every layer without throwing', () {
    for (final layers in MarkLayers.values) {
      final recorder = ui.PictureRecorder();
      HoldfastMarkPainter(layers: layers, progress: const MarkProgress(contours: 0.5, cage: 0.3, flicker: 0.8))
          .paint(Canvas(recorder), const Size.square(64));
      recorder.endRecording().dispose();
    }
  });
}

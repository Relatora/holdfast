import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/brand/intro_overlay.dart';
import 'package:holdfast/legal/legal_text.dart';
import 'package:holdfast/legal/legal_view.dart';
import 'package:holdfast/legal/terms_page.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  // What one test has read belongs to its own clock, and never arrives in the next.
  setUp(rootBundle.clear);
  Widget app({
    bool intro = false,
    bool terms = true,
    bool again = false,
    bool tour = false,
    VoidCallback? onAgreed,
    VoidCallback? onMap,
  }) => MaterialApp(
    theme: AppTheme.dark(),
    builder: (_, child) => IntroOverlay(
      enabled: intro,
      animate: false,
      offerTour: tour,
      askTerms: terms,
      termsAgain: again,
      onAgreed: onAgreed,
      child: child!,
    ),
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          autofocus: true,
          onPressed: onMap ?? () {},
          child: Text(
            IntroOverlay.covers(context) ? 'covered' : (IntroOverlay.wantsTour(context) ? 'the tour' : 'the map'),
          ),
        ),
      ),
    ),
  );

  /// Down to the button that agrees: until everything has been on the screen,
  /// there is none.
  Future<void> readOn(WidgetTester tester) async {
    for (var presses = 0; find.text(TermsPage.agree).evaluate().isEmpty; presses++) {
      expect(presses, lessThan(20));
      await tester.tap(find.text(TermsPage.more));
      await tester.pumpAndSettle();
    }
  }

  group('the texts', () {
    test('say the version the app asks for', () {
      expect(File('assets/legal/terms.md').readAsStringSync(), startsWith('Version $termsVersion, '));
    });

    test('are read whole: headings, points, bold words and links, and no signs left over', () {
      for (final document in LegalDocument.values) {
        final blocks = parseLegal(File(document.asset).readAsStringSync());
        expect(blocks.map((b) => b.kind).toSet(), LegalKind.values.toSet(), reason: document.title);
        final words = blocks.map((b) => b.text).join('\n');
        expect(words, isNot(matches(RegExp(r'[*#\[\]]|\]\('))), reason: document.title);
        final links = [for (final b in blocks) for (final s in b.spans) ?s.link];
        expect(links, isNotEmpty);
        expect(links.every((l) => l.isScheme('https')), isTrue);
      }
    });

    test('a line in pieces', () {
      final spans = parseLegal('- **For wind**, ask [them](https://example.org/a).').single.spans;
      expect([for (final s in spans) (s.text, s.bold, s.link?.host)], [
        ('For wind', true, null),
        (', ask ', false, null),
        ('them', false, 'example.org'),
        ('.', false, null),
      ]);
    });
  });

  testWidgets('nothing but the button gets past the terms', (tester) async {
    var agreed = 0, map = 0;
    await tester.pumpWidget(app(onAgreed: () => agreed++, onMap: () => map++));
    await tester.pumpAndSettle();
    for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.escape, LogicalKeyboardKey.space, LogicalKeyboardKey.keyR]) {
      await tester.sendKeyEvent(key);
    }
    await tester.tapAt(const Offset(4, 4));
    await tester.tap(find.text(TermsPage.heading));
    await tester.pumpAndSettle();
    expect((agreed, map), (0, 0));
    expect(find.text('covered'), findsOneWidget);

    await readOn(tester);
    await tester.tap(find.text(TermsPage.agree));
    await tester.pumpAndSettle();
    expect(agreed, 1);
    expect(find.byType(TermsPage), findsNothing);
    expect(find.text('the map'), findsOneWidget);
    // The keyboard is the map's again, without a click on it first.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(map, 1);
  });

  testWidgets('the keyboard is the map\'s after the intro and the terms too', (tester) async {
    var map = 0;
    await tester.pumpWidget(app(intro: true, onMap: () => map++));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect((map, find.byType(TermsPage).evaluate().length), (0, 1));
    await readOn(tester);
    await tester.tap(find.text(TermsPage.agree));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(map, 1);
  });

  testWidgets('the intro leaves onto the terms, and the tour waits for them', (tester) async {
    await tester.pumpWidget(app(intro: true, tour: true));
    await tester.pump();
    await tester.tap(find.text(IntroText.tour));
    await tester.pumpAndSettle();
    expect(find.text('covered'), findsOneWidget);
    await readOn(tester);
    await tester.tap(find.text(TermsPage.agree));
    await tester.pumpAndSettle();
    expect(find.text('the tour'), findsOneWidget);
  });

  testWidgets('agreed before: straight to the map', (tester) async {
    await tester.pumpWidget(app(terms: false));
    expect(find.byType(TermsPage), findsNothing);
    expect(find.text('the map'), findsOneWidget);
  });

  testWidgets('both texts open from it and close again, and new terms say so', (tester) async {
    await tester.pumpWidget(app(again: true));
    expect(find.textContaining('have changed'), findsOneWidget);
    for (final (label, words) in [('Read all the terms', 'You decide'), ('What the app sends', 'Slow roads, only if you say yes')]) {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(find.text(words), findsOneWidget);
      expect(find.text(TermsPage.agree), findsNothing, reason: 'nobody agrees by closing the text');
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
    }
    await readOn(tester);
  });

  testWidgets('on a small screen there is nothing to agree to until the rest was shown', (tester) async {
    tester.view
      ..physicalSize = const Size(360, 480)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var agreed = 0;
    await tester.pumpWidget(app(onAgreed: () => agreed++));
    await tester.pumpAndSettle();
    expect(find.text(TermsPage.agree), findsNothing);
    await tester.tap(find.text(TermsPage.more));
    await tester.pumpAndSettle();
    expect(agreed, 0);
    await readOn(tester);
    await tester.tap(find.text(TermsPage.agree));
    await tester.pumpAndSettle();
    expect(agreed, 1);
  });

  for (final (size, letters) in [(const Size(360, 640), 1.3), (const Size(360, 640), 2.0), (const Size(780, 360), 1.0), (const Size(1280, 760), 1.0)]) {
    testWidgets('fits ${size.width.round()}×${size.height.round()} with letters at $letters', (tester) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = letters;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await readOn(tester);
      expect(find.text(TermsPage.agree).hitTestable(), findsOneWidget);
    });
  }

  test('agreeing is remembered, with when, and lets the car in once', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    var car = 0;
    settings.onceAgreed(termsVersion, () => car++);
    settings.showIntro = false; // Any other change says nothing about it.
    expect((settings.termsAgreed, settings.termsAgreedAt, car), (0, null, 0));
    settings.agreeToTerms(termsVersion);
    settings.showIntro = true;
    expect(car, 1);
    final next = await AppSettings.load();
    expect(next.termsAgreed, termsVersion);
    expect(DateTime.now().difference(next.termsAgreedAt!).inMinutes, 0);
    next.onceAgreed(termsVersion, () => car++);
    expect(car, 2);
  });

  testWidgets('as a screen from Settings', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: const LegalScreen(LegalDocument.terms)));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('It is not an emergency service'), findsOneWidget);
  });
}

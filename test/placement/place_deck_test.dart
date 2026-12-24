import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/deck/answer_deck.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/hazards/hazard_engine.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/hazards/report_draft.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/placement/place_answer.dart';
import 'package:holdfast/placement/place_deck.dart';
import 'package:holdfast/placement/place_flow.dart';
import 'package:holdfast/placement/report_start.dart';
import 'package:holdfast/placement/wind_ring.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/theme/holdfast_colors.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _pin = LatLng(45.42, -75.69);
final _now = DateTime(2026, 12, 22, 13);

/// [km] from the pin on [bearing].
LatLng _off(double bearing, double km) => const Distance().offset(_pin, km * 1000, bearing);

Poi _poi(PoiCategory category, double bearing, double km) {
  final at = _off(bearing, km);
  return Poi(id: '$category$bearing$km', category: category, name: 'x', latitude: at.latitude, longitude: at.longitude);
}

String _clock(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';

ReportDraft _spill({Wind? wind = const Wind(fromDegrees: 270, speedKmh: 10)}) =>
    ReportDraft(at: _pin, type: HazardType.chemicalSpill, wind: wind);

void main() {
  group('the draft', () {
    test('a forecast fills in the wind, but never over a hand', () {
      final draft = _spill(wind: null);
      expect(draft.preview(_now)!.wind, isNull);
      draft.offerWind(const Wind(fromDegrees: 90, speedKmh: 20, source: WindSource.forecast));
      expect(draft.wind!.fromCompass, 'E');
      draft.turnWind(from: 180, kmh: 12);
      draft.offerWind(const Wind(fromDegrees: 90, speedKmh: 20, source: WindSource.forecast));
      expect(draft.wind!.fromCompass, 'S', reason: 'turned by hand');
      expect(draft.wind!.source, WindSource.manual);
      draft.useWind(const Wind(fromDegrees: 90, speedKmh: 20, source: WindSource.forecast));
      expect(draft.wind!.fromCompass, 'E', reason: 'asked for');
    });

    test('what is previewed is what is reported', () async {
      final repo = HazardRepository.sandbox(deviceId: 'me');
      final draft = _spill()
        ..severity = HazardSeverity.high
        ..note.text = '  white cloud over the yard ';
      final preview = draft.preview(_now)!;
      final reported = (await draft.submit(repo, from: _off(90, 0.32)))!;
      expect(reported.type, preview.type);
      expect(reported.severity, HazardSeverity.high);
      expect(reported.wind!.summary, preview.wind!.summary);
      expect(reported.description, 'white cloud over the yard');
      expect(reporterDistance(reported), 400, reason: 'rough, and only a distance');
      repo.dispose();
    });

    test('a detonation with nonsense for a yield is not ready', () {
      final draft = ReportDraft(at: _pin, type: HazardType.nuclearDetonation);
      expect(draft.ready, isTrue);
      draft
        ..preset = null
        ..yieldText.text = 'big';
      expect(draft.ready, isFalse);
      expect(draft.preview(_now), isNotNull, reason: 'the map still shows where');
    });
  });

  test('distances are shared rough', () {
    expect(roughDistance(3), 100);
    expect(roughDistance(320), 400);
    expect(roughDistance(1499), 2000);
    expect(roughDistance(12700), 13000);
  });

  test('rounding never changes how much a vote counts', () {
    const policy = HazardPolicy();
    double weight(double meters) =>
        voteWeight(HazardVote(deviceId: 'a', kind: VoteKind.confirm, at: _now, distanceMeters: meters), policy);
    for (var meters = 0.0; meters < 6000; meters += 50) {
      expect(weight(roughDistance(meters)), weight(meters), reason: '$meters m');
    }
  });

  group('the ring', () {
    const scale = RingScale(inner: 80, outer: 130);

    test('a wind and its place on the ring are the same thing', () {
      for (final (from, kmh) in [(0.0, 10.0), (45.0, 30.0), (200.0, 50.0), (359.0, 4.0)]) {
        final back = scale.windAt(scale.handleOf(from, kmh));
        expect(back.from, closeTo(from, 0.01));
        expect(back.kmh, closeTo(kmh, 0.01));
      }
    });

    test('north is up, and pulling past the end is the strongest', () {
      expect(scale.handleOf(0, 10).dy, lessThan(0));
      expect(scale.windAt(const Offset(500, 0)), (from: 90.0, kmh: 50.0));
      expect(scale.windAt(const Offset(1, 0)).kmh, 4);
    });

    test('it fits the room there is', () {
      expect(RingScale.within(110).outer, 110);
      expect(RingScale.within(900).outer, 146);
    });
  });

  group('the sentence', () {
    final places = [
      _poi(PoiCategory.grocery, 90, 3),
      _poi(PoiCategory.hardware, 90, 4),
      _poi(PoiCategory.medical, 90, 5),
      _poi(PoiCategory.grocery, 270, 3),
      _poi(PoiCategory.fuel, 90, 2),
    ];
    ({String headline, String detail, OutlookState state}) say(ReportDraft draft, {int minutes = 60, LatLng? me}) {
      final s = describePlacing(
        draft.preview(_now)!,
        at: _now.add(Duration(minutes: minutes)),
        start: _now,
        places: places,
        me: me,
        clock: _clock,
      );
      return (headline: s.headline, detail: s.detail, state: s.state);
    }

    test('counts who the cloud reaches by the hour on the dial', () {
      expect(say(_spill()).headline, 'By 14:00 the chemical cloud covers 2 shops and 1 clinic');
      expect(say(_spill(), minutes: 5).headline, 'By 13:05 the chemical cloud covers no shops or clinics');
      expect(say(_spill(), minutes: 0).headline, 'The chemical cloud starts here');
    });

    test('says when it reaches you, and turns red when you would be in it', () {
      final later = say(_spill(), minutes: 15, me: _off(90, 6));
      expect(later.detail, startsWith('It would reach you at about 13:'));
      expect(later.state, OutlookState.soon);
      final inside = say(_spill(), me: _off(90, 6));
      expect(inside.detail, startsWith('You would be in it from 13:'));
      expect(inside.state, OutlookState.now);
      expect(say(_spill(), me: _off(270, 6)).detail, startsWith('Wind from the W, 10 km/h.'));
    });

    test('asks for the wind rather than making one up', () {
      expect(say(_spill(wind: null)).headline, 'Which way is the wind blowing?');
    });

    test('a tsunami, a detonation and a blocked road have their own', () {
      expect(
        say(ReportDraft(at: _pin, type: HazardType.tsunami, tsunamiAtOrigin: true)).headline,
        contains('first wave'),
      );
      expect(say(ReportDraft(at: _pin, type: HazardType.nuclearDetonation)).headline, contains('danger area covers'));
      expect(say(ReportDraft(at: _pin, type: HazardType.roadBlocked)).headline, endsWith('here?'));
    });
  });

  group('the panel', () {
    late AppSettings settings;
    late HazardRepository repo;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = await AppSettings.load();
      repo = HazardRepository.sandbox(deviceId: 'me');
    });
    tearDown(() => repo.dispose());

    Future<List<String>> show(
      WidgetTester tester,
      ReportDraft draft, {
      PlaceStep step = PlaceStep.pin,
      Size size = const Size(360, 780),
      double text = 1,
      ThemeData? theme,
      bool quick = false,
      ReportSpot spot = ReportSpot.pin,
      bool takeBack = false,
      bool driving = false,
    }) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final said = <String>[];
      var current = step;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppSettings>.value(value: settings),
            ChangeNotifierProvider<HazardRepository>.value(value: repo),
          ],
          child: MaterialApp(
            theme: theme ?? AppTheme.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text), disableAnimations: true),
              child: child!,
            ),
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: StatefulBuilder(
                  builder: (context, rebuild) => PlaceDeck(
                    draft: draft,
                    step: current,
                    now: _now,
                    dial: dialTurn(const Duration(hours: 1)),
                    onDial: (_) {},
                    places: const [],
                    quick: quick,
                    spot: spot,
                    driving: driving,
                    onTakeBack: takeBack ? () => said.add('take back') : null,
                    onStep: (s) => rebuild(() => current = s),
                    onReport: () => said.add('report'),
                    onAnother: () => said.add('another'),
                    onDone: () => said.add('done'),
                    onCancel: () => said.add('cancel'),
                    onAddReading: () => said.add('reading'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      // Settling a countdown is running it out.
      step == PlaceStep.sending ? await tester.pump() : await tester.pumpAndSettle();
      return said;
    }

    testWidgets('where the spot is known: what it is, and it goes', (tester) async {
      final draft = ReportDraft(at: _pin);
      final said = await show(tester, draft, step: PlaceStep.kind, quick: true, spot: ReportSpot.you);
      expect(find.text('What do you see?'), findsOneWidget);
      expect(find.text('It goes on the map where you are.'), findsOneWidget);
      await tester.tap(find.text('Road blocked'));
      await tester.pump();
      expect(draft.type, HazardType.roadBlocked);
      expect(find.text('Reporting it where you are.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      expect(said, isEmpty, reason: 'there is time to say no');
      await tester.pump(const Duration(seconds: 2));
      expect(said, ['report']);
    });

    testWidgets('on the road it says it means where you pressed Report', (tester) async {
      await show(tester, ReportDraft(at: _pin), step: PlaceStep.kind, quick: true, spot: ReportSpot.road);
      expect(find.text('It goes on the map where you pressed Report.'), findsOneWidget);
      await tester.tap(find.text('Police'));
      await tester.pump();
      expect(find.text('Reporting it where you pressed Report.'), findsOneWidget);
    });

    testWidgets('the countdown can be cancelled, hurried or turned into the pin', (tester) async {
      Future<List<String>> counting() async {
        await tester.pumpWidget(const SizedBox());
        final draft = ReportDraft(at: _pin);
        final said = await show(tester, draft, step: PlaceStep.kind, quick: true, spot: ReportSpot.pressed);
        expect(find.text('It goes on the map at the spot you pressed.'), findsOneWidget);
        await tester.tap(find.text('Fire'));
        await tester.pump();
        return said;
      }

      var said = await counting();
      await tester.tap(find.text('Report now'));
      expect(said, ['report']);
      said = await counting();
      await tester.tap(find.text('Cancel'));
      expect(said, ['cancel']);
      said = await counting();
      await tester.tap(find.text('Adjust'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 10));
      expect(find.text('Report it here'), findsOneWidget);
      expect(said, isEmpty, reason: 'the clock stopped');
    });

    testWidgets('reduced motion does not shorten the time to say no', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
        disableAnimations: true,
      );
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final said = await show(tester, _spill(), step: PlaceStep.sending, quick: true);
      await tester.pump(const Duration(seconds: 3));
      expect(said, isEmpty);
      await tester.pump(const Duration(seconds: 3));
      expect(said, ['report']);
    });

    testWidgets('with a screen reader nothing goes by itself', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
        accessibleNavigation: true,
      );
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final said = await show(tester, _spill(), step: PlaceStep.sending, quick: true);
      await tester.pump(const Duration(minutes: 1));
      expect(said, isEmpty);
      await tester.tap(find.text('Report now'));
      expect(said, ['report']);
    });

    testWidgets('the pictures sit on the colour of the controls, and the rest on amber', (tester) async {
      for (final (theme, look) in [(AppTheme.light(), HoldfastColors.day), (AppTheme.dark(), HoldfastColors.dusk)]) {
        final draft = ReportDraft(at: _pin);
        Color field() => tester
            .widgetList<DecoratedBox>(find.descendant(of: find.byType(AnswerDeck), matching: find.byType(DecoratedBox)))
            .map((box) => (box.decoration as BoxDecoration).color)
            .nonNulls
            .first;
        await show(tester, draft, step: PlaceStep.kind, theme: theme);
        expect(field(), look.chrome);
        await tester.tap(find.text('Fire'));
        await tester.pumpAndSettle();
        expect(field(), look.soon);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('no name is cut off, however large the text', (tester) async {
      // In the app's own letters: those tests use otherwise are much wider.
      await tester.runAsync(() async {
        final letters = FontLoader('Barlow');
        for (final weight in ['Regular', 'SemiBold']) {
          final file = File('assets/fonts/Barlow-$weight.ttf').readAsBytes();
          letters.addFont(file.then(ByteData.sublistView));
        }
        await letters.load();
      });
      for (final (text, driving) in [(1.0, false), (1.3, false), (2.0, false), (1.0, true), (1.3, true)]) {
        for (final width in [320.0, 360.0, 412.0]) {
          await show(
            tester,
            ReportDraft(at: _pin),
            step: PlaceStep.kind,
            text: text,
            size: Size(width, 850),
            driving: driving,
          );
          for (final kind in driving ? drivingKinds : everydayKinds) {
            final words = tester.renderObject<RenderParagraph>(find.text(kind.short));
            expect(words.didExceedMaxLines, isFalse, reason: '${kind.short} $text $width');
            expect(
              words.getMaxIntrinsicHeight(words.size.width),
              lessThanOrEqualTo(words.size.height + 0.5),
              reason: '${kind.short} $text $width',
            );
          }
          await tester.pumpWidget(const SizedBox());
        }
      }
    });

    testWidgets('every kind has a tile; grave and distant ones are looked at first', (tester) async {
      for (final driving in [true, false]) {
        final all = [for (final page in reportPages(driving: driving)) for (final k in page) k.type];
        expect(all.toSet(), HazardType.values.toSet(), reason: 'nothing can only be reported some other way');
        expect(all.toSet().length, all.length, reason: 'and nothing twice');
      }
      final [firstPage, further] = reportPages(driving: false);
      expect(firstPage, everydayKinds);
      expect(everydayKinds.where((k) => needsPin(k.type)), isEmpty);
      for (final quick in [true, false]) {
        for (final kind in [...everydayKinds, ...further]) {
          final draft = ReportDraft(at: _pin);
          await show(tester, draft, step: PlaceStep.kind, quick: quick);
          if (further.contains(kind)) {
            await tester.ensureVisible(find.text('More'));
            await tester.tap(find.text('More'));
            await tester.pump();
          }
          await tester.ensureVisible(find.text(kind.short));
          await tester.tap(find.text(kind.short));
          await tester.pump(const Duration(milliseconds: 400));
          expect(tester.takeException(), isNull);
          expect(draft.type, kind.type);
          final waits = !quick || needsPin(kind.type);
          expect(find.text('Report it here'), waits ? findsOneWidget : findsNothing, reason: '${kind.short} $quick');
          expect(find.text('Report now'), waits ? findsNothing : findsOneWidget, reason: '${kind.short} $quick');
          await tester.pumpWidget(const SizedBox());
        }
      }
    });

    testWidgets('on the road it asks what drivers run into, and one tap reports it', (tester) async {
      final draft = ReportDraft(at: _pin);
      await show(tester, draft, step: PlaceStep.kind, quick: true, spot: ReportSpot.road, driving: true);
      for (final word in ['Traffic', 'Police', 'Crash', 'Stopped car', 'Road closed', 'Roadworks', 'Bad weather']) {
        expect(find.text(word), findsOneWidget);
      }
      expect(find.text('Flood'), findsNothing);
      // The hazards are still there, one screen further, and there is a way back.
      await tester.tap(find.text('Disaster'));
      await tester.pumpAndSettle();
      expect(find.text('Flood'), findsOneWidget);
      expect(find.text('Police'), findsNothing, reason: 'it was on the first');
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('Tsunami'), findsOneWidget);
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Crash'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(draft.type, HazardType.crash);
      expect(find.text('Report now'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('it can be taken back, while that is possible', (tester) async {
      final said = await show(tester, _spill(), step: PlaceStep.reported, takeBack: true);
      expect(find.text('Chemical spill reported'), findsOneWidget);
      await tester.tap(find.text('Take it back'));
      await tester.tap(find.text('Done'));
      expect(said, ['take back', 'done']);
      await tester.pumpWidget(const SizedBox());
      await show(tester, _spill(), step: PlaceStep.reported);
      expect(find.text('Report another'), findsOneWidget);
    });

    testWidgets('no tile loses a word on the smallest phone with large text', (tester) async {
      // In the app's own letters: the test font's are all as wide as they are
      // high, which nothing would fit.
      await tester.runAsync(() async {
        final barlow = FontLoader('Barlow');
        for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
          barlow.addFont(File('assets/fonts/Barlow-$weight.ttf').readAsBytes().then(ByteData.sublistView));
        }
        await barlow.load();
      });
      for (final kinds in [everydayKinds, otherKinds]) {
        await show(
          tester,
          ReportDraft(at: _pin),
          step: PlaceStep.kind,
          size: const Size(320, 640),
          text: 1.3,
        );
        if (kinds == otherKinds) {
          await tester.ensureVisible(find.text('More'));
          await tester.tap(find.text('More'));
          await tester.pump();
        }
        for (final kind in kinds) {
          final words = tester.renderObject<RenderParagraph>(find.text(kind.short));
          expect(words.didExceedMaxLines, isFalse, reason: kind.short);
          // Two words may take two lines; one is never broken in half.
          expect(
            words.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: kind.short.length)).length,
            lessThanOrEqualTo(kind.short.split(' ').length),
            reason: kind.short,
          );
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('Details holds everything the report form asks', (tester) async {
      final draft = _spill();
      final said = await show(tester, draft, size: const Size(360, 2600));
      await tester.tap(find.text('Details'));
      await tester.pumpAndSettle();
      for (final asked in [
        'Happening now',
        'Add the wind',
        'Blowing from',
        'How serious?',
        'What do you see? (optional)',
        'Measured something? Add a reading instead',
      ]) {
        expect(find.text(asked), findsOneWidget, reason: asked);
      }
      await tester.tap(find.text('Extreme'));
      await tester.tap(find.text('N'));
      await tester.enterText(find.byType(TextField), 'yellow cloud');
      expect(draft.severity, HazardSeverity.extreme);
      expect(draft.wind!.fromCompass, 'N');
      expect(draft.note.text, 'yellow cloud');
      await tester.tap(find.textContaining('Add a reading instead'));
      expect(said, ['reading']);
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Details'), findsOneWidget);
    });

    testWidgets('Cancel is on the panel until it is reported, always in the same place', (tester) async {
      final draft = ReportDraft(at: _pin);
      final said = await show(tester, draft, step: PlaceStep.kind);
      final cancel = find.text('Cancel').hitTestable();
      await tester.tap(cancel);
      expect(said, ['cancel'], reason: 'before anything is chosen');
      await tester.tap(find.text('More'));
      await tester.pump();
      await tester.tap(find.text('Radiation'));
      await tester.pumpAndSettle();
      final left = tester.getRect(find.widgetWithText(DeckButton, 'Cancel')).left;
      await tester.tap(cancel);
      await tester.tap(find.text('Details'));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.widgetWithText(DeckButton, 'Cancel')).left, left);
      await tester.tap(cancel);
      expect(said, ['cancel', 'cancel', 'cancel']);
      // One line each on a phone, so the row stays low.
      for (final label in ['Cancel', 'Back', 'Report it here']) {
        expect(tester.getSize(find.widgetWithText(DeckButton, label)).height, 54, reason: label);
      }
      await tester.pumpWidget(const SizedBox());
      await show(tester, draft, step: PlaceStep.reported);
      expect(cancel, findsNothing);
    });

    testWidgets('a choice can be read whether or not it is chosen', (tester) async {
      for (final theme in [AppTheme.dark(), AppTheme.light(), AppTheme.nightVision()]) {
        await show(tester, _spill(), step: PlaceStep.details, theme: theme);
        final chip = ChipTheme.of(tester.element(find.text('N')));
        for (final states in [
          <WidgetState>{},
          {WidgetState.selected},
        ]) {
          final fill = chip.color!.resolve(states)!;
          final words = (chip.labelStyle!.color! as WidgetStateColor).resolve(states);
          final light = [fill.computeLuminance(), words.computeLuminance()]..sort();
          expect((light[1] + 0.05) / (light[0] + 0.05), greaterThan(4.5), reason: '$states');
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('fits with large text, in every look and step', (tester) async {
      for (final theme in [AppTheme.dark(), AppTheme.light(), AppTheme.nightVision()]) {
        for (final type in [null, HazardType.nuclearDetonation, HazardType.radiation, HazardType.tsunami]) {
          for (final step in PlaceStep.values) {
            await show(
              tester,
              ReportDraft(at: _pin, type: type),
              step: step,
              text: 2.5,
              theme: theme,
            );
            final problem = tester.takeException();
            expect(problem, isNull, reason: '$type $step ${problem is FlutterError ? problem.toStringDeep() : ''}');
            await tester.pumpWidget(const SizedBox());
          }
        }
      }
    });

    testWidgets('the ring turns under a finger and with the keyboard', (tester) async {
      const scale = RingScale(inner: 80, outer: 130);
      final draft = _spill();
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: ListenableBuilder(
              listenable: draft,
              builder: (context, _) => WindRing(
                wind: draft.wind,
                scale: scale,
                onTurn: (from, kmh) => draft.turnWind(from: from, kmh: kmh),
                ink: Colors.white,
                onInk: Colors.black,
                halo: Colors.black,
              ),
            ),
          ),
        ),
      );
      final centre = tester.getCenter(find.byType(WindRing));
      final gesture = await tester.startGesture(centre + scale.handleOf(270, 10));
      await gesture.moveTo(centre + const Offset(-60, -60));
      await gesture.moveTo(centre + scale.handleOf(0, 40));
      await tester.pump();
      await gesture.up();
      expect(draft.wind!.fromCompass, 'N');
      expect(draft.wind!.speedKmh, closeTo(40, 0.5));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      expect(draft.windFrom, closeTo(5, 0.5));
      expect(draft.windKmh, closeTo(38, 0.5));
    });
  });
}

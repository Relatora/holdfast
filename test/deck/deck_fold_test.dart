import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/deck/answer_deck.dart';
import 'package:holdfast/deck/deck_fold.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/home/home_deck.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _here = LatLng(42.97, -82.33);
final _now = DateTime.now();

/// A lead dust cloud blowing east, from 5.7 km west of here.
final _dust = Hazard(
  id: 'dust',
  type: HazardType.leadDust,
  severity: HazardSeverity.high,
  latitude: 42.97,
  longitude: -82.40,
  reportedBy: 'a',
  reportedAt: _now,
  details: hazardDetails(wind: Wind(fromDegrees: 270, speedKmh: 12)),
);

const _phone = Size(390, 844), _sideways = Size(844, 600);

void main() {
  late AppSettings settings;
  late FoldProgress progress;
  late ValueNotifier<double> height;
  late int heights, mapTaps, reports;
  late ValueNotifier<({List<Hazard> hazards, Object? asks})> world;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await AppSettings.load();
    progress = FoldProgress();
    heights = mapTaps = reports = 0;
    height = ValueNotifier<double>(0)..addListener(() => heights++);
    world = ValueNotifier((hazards: const [], asks: null));
  });

  /// The panel over a map that counts taps, as the home screen has it.
  Future<void> show(WidgetTester tester, {Size size = _phone, ThemeData? theme, bool still = false}) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppSettings>.value(
        value: settings,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme ?? AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: still),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => Stack(
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      onTap: () => mapTaps++,
                      child: const ColoredBox(color: Color(0xFF35555C)),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: HeightReporter(
                      height: height,
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        heightFactor: 1,
                        child: SizedBox(
                          width: isWideLayout(context) ? deckWideWidth : null,
                          child: DeckFold(
                            progress: progress,
                            icon: Icons.verified_user_rounded,
                            child: ValueListenableBuilder(
                              valueListenable: world,
                              builder: (context, world, _) => world.asks == null
                                  ? HomeDeck(
                                      outlook: outlookFor(_here, world.hazards, now: _now),
                                      place: _here,
                                      here: true,
                                      dial: 0,
                                      onDial: (_) {},
                                      hasMap: true,
                                      hasPlaces: true,
                                      onWayOut: () {},
                                      onNearest: () {},
                                      onReport: () => reports++,
                                      onHazards: () {},
                                      onGetMap: () {},
                                    )
                                  : AnswerDeck(
                                      state: OutlookState.soon,
                                      asks: world.asks,
                                      dial: (_) => const SizedBox(height: 100),
                                      children: const [DeckSentence('Still there?')],
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final handle = find.byIcon(Icons.keyboard_arrow_down_rounded);
  final button = find.byWidgetPredicate((w) => w is Semantics && w.properties.hint == 'Opens the panel');

  Future<void> fold(WidgetTester tester) async {
    await tester.tap(handle);
    await tester.pumpAndSettle();
    expect(progress.folded, isTrue);
    expect(progress.value, 1);
  }

  for (final (name, size) in [('a phone', _phone), ('a phone on its side', _sideways)]) {
    testWidgets('on $name it folds, leaves the map to be touched, and opens again', (tester) async {
      await show(tester, size: size);
      final panel = tester.getRect(find.byType(AnswerDeck));
      await tester.tapAt(panel.center);
      expect(mapTaps, 0, reason: 'the open panel covers the map');

      heights = 0;
      await fold(tester);
      await tester.tapAt(panel.center);
      expect(mapTaps, 1);
      // Where the report button was is map now.
      await tester.tapAt(tester.getCenter(find.byIcon(Icons.add_alert_rounded)) - const Offset(0, 90));
      expect(reports, 0);

      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(progress.folded, isFalse);
      expect(progress.value, 0);
      await tester.tap(find.byIcon(Icons.add_alert_rounded));
      expect(reports, 1);
      expect(heights, 0, reason: 'folding must not lay the screen out again');
    });
  }

  testWidgets('pulls down and up by hand, and springs back from half way', (tester) async {
    await show(tester);
    final words = find.textContaining('All clear');
    await tester.drag(words, const Offset(0, 60));
    await tester.pumpAndSettle();
    expect(progress.folded, isFalse, reason: 'let go too early');
    await tester.drag(words, const Offset(0, 260));
    await tester.pumpAndSettle();
    expect(progress.folded, isTrue);
    await tester.fling(button, const Offset(0, -80), 1200);
    await tester.pumpAndSettle();
    expect(progress.folded, isFalse);
  });

  testWidgets('can be turned round on the way', (tester) async {
    await show(tester);
    await tester.tap(handle);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(progress.value, inExclusiveRange(0.1, 0.99));
    await tester.tapAt(tester.getCenter(button));
    await tester.pumpAndSettle();
    expect(progress.value, 0);
  });

  testWidgets('a danger opens it, and so does a question', (tester) async {
    await show(tester);
    await fold(tester);
    world.value = (hazards: [_dust], asks: null);
    await tester.pumpAndSettle();
    expect(progress.folded, isFalse, reason: 'it got worse');

    // The same danger lasting is no reason to come back again.
    await fold(tester);
    expect(find.byIcon(Icons.warning_rounded), findsWidgets);
    world.value = (hazards: [_dust], asks: null);
    await tester.pumpAndSettle();
    expect(progress.folded, isTrue);

    world.value = (hazards: [_dust], asks: 'flood');
    await tester.pumpAndSettle();
    expect(progress.folded, isFalse, reason: 'it asks something');
  });

  testWidgets('without motion it swaps at once', (tester) async {
    await show(tester, still: true);
    await tester.tap(handle);
    await tester.pump();
    expect(progress.value, 1);
    await tester.tap(button);
    await tester.pump();
    expect(progress.value, 0);
    // A slow pull counts as well, though nothing follows the finger.
    await tester.drag(find.textContaining('All clear'), const Offset(0, 120));
    await tester.pump();
    expect(progress.value, 1);
    await tester.drag(button, const Offset(0, -120));
    await tester.pump();
    expect(progress.value, 0);
  });

  testWidgets('screen readers get the button with what the panel says, and not what is folded', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(tester);
    expect(find.semantics.byLabel('Nearest'), findsOne);
    expect(find.semantics.byLabel('Fold the panel away'), findsOne);
    await fold(tester);
    expect(find.semantics.byLabel('Nearest'), findsNothing);
    expect(find.semantics.byLabel(RegExp('All clear')), findsOne);
    semantics.dispose();
  });

  test('the outline starts as the panel and ends as a circle', () {
    const panel = Size(390, 430), button = Rect.fromLTWH(318, 330, 64, 64);
    expect(FoldShape(panel, button, 0).rect, const Rect.fromLTRB(0, 10, 390, 430));
    final end = FoldShape(panel, button, 1);
    expect(end.rect, button);
    expect(end.radius, 32);
    var width = 391.0;
    for (var t = 0.0; t <= 1; t += 0.05) {
      final now = FoldShape(panel, button, t).rect.width;
      expect(now, lessThan(width));
      width = now;
    }
  });

  // Pictures of the fold to look at: flutter test --dart-define=FOLD_SHOTS=<folder>
  const shots = String.fromEnvironment('FOLD_SHOTS');
  testWidgets('pictures', skip: shots.isEmpty, (tester) async {
    Future<void> shoot(String name) async {
      final view =
          tester.renderObject(find.byType(Overlay).first).debugLayer ?? tester.binding.renderViews.first.debugLayer!;
      final image = await tester.runAsync(() async {
        final picture = await (view as OffsetLayer).toImage(Offset.zero & tester.view.physicalSize);
        return picture.toByteData(format: ui.ImageByteFormat.png);
      });
      File('$shots/$name.png').writeAsBytesSync(image!.buffer.asUint8List());
    }

    for (final (family, files) in [
      ('Barlow', ['Barlow-Medium', 'Barlow-SemiBold']),
    ]) {
      final loader = FontLoader(family);
      for (final f in files) {
        final file = File('assets/fonts/$f.ttf');
        if (file.existsSync()) loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
      }
      await loader.load();
    }
    for (final (look, theme, size) in [
      ('dusk', AppTheme.dark(), _phone),
      ('night', AppTheme.nightVision(), _phone),
      ('wide', AppTheme.dark(), _sideways),
    ]) {
      await show(tester, theme: theme, size: size);
      await tester.tap(handle);
      await tester.pump();
      for (var ms = 0; ms <= 440; ms += 40) {
        await shoot('$look-${ms.toString().padLeft(3, '0')}');
        await tester.pump(const Duration(milliseconds: 40));
      }
      await tester.pumpAndSettle();
      await shoot('$look-end');
      await tester.tap(button);
      await tester.pump();
      for (var ms = 40; ms <= 240; ms += 40) {
        await tester.pump(const Duration(milliseconds: 40));
        await shoot('$look-open-${ms.toString().padLeft(3, '0')}');
      }
      await tester.pumpAndSettle();
      await shoot('$look-opened');
    }
  });
}

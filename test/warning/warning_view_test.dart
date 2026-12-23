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
import 'package:holdfast/warning/warning.dart';
import 'package:holdfast/warning/warning_view.dart';
import 'package:holdfast/weather/weather_alert.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _here = LatLng(42.97, -82.33);
const _phone = Size(390, 844), _sideways = Size(844, 390), _window = Size(1280, 720);
final _now = DateTime.now();

final _statement = WeatherAlert(
  key: 'statement',
  source: AlertSource.canada,
  name: 'Special weather statement',
  level: AlertLevel.note,
  from: _now.subtract(const Duration(hours: 1)),
  until: _now.add(const Duration(hours: 5)),
  text: 'Strong winds tonight. Loose objects may be tossed about.',
);

final _dust = Hazard(
  id: 'dust',
  type: HazardType.leadDust,
  severity: HazardSeverity.high,
  latitude: 42.97,
  longitude: -82.40,
  reportedBy: 'a',
  reportedAt: _now,
  details: hazardDetails(wind: const Wind(fromDegrees: 270, speedKmh: 12)),
);

final _spill = Hazard(
  id: 'spill',
  type: HazardType.chemicalSpill,
  severity: HazardSeverity.extreme,
  latitude: 42.97,
  longitude: -82.33,
  reportedBy: 'a',
  reportedAt: _now,
  details: hazardDetails(wind: const Wind(fromDegrees: 270, speedKmh: 12)),
);

void main() {
  late AppSettings settings;
  late WarningShow show;
  late FoldProgress fold;
  late int mapTaps, nearest;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await AppSettings.load();
    show = WarningShow(const TestVSync());
    fold = FoldProgress();
    mapTaps = nearest = 0;
  });
  tearDown(() => show.dispose());

  List<Warning> warnings(List<Hazard> hazards, List<WeatherAlert> alerts) => warningsFor(
    outlookFor(_here, hazards, now: _now),
    alerts,
    isMine: (_) => false,
    direction: (_) => 'W',
    clock: (t) => '${t.hour}:00',
  );

  Future<void> pump(
    WidgetTester tester, {
    Size size = _phone,
    ThemeData? theme,
    double text = 1,
    List<Hazard> hazards = const [],
    List<WeatherAlert> alerts = const [],
  }) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final wide = size.width >= deckWideLayout;
    final height = ValueNotifier<double>(0);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppSettings>.value(
        value: settings,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme ?? AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: Scaffold(
            body: Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    onTap: () => mapTaps++,
                    child: const ColoredBox(color: Color(0xFF35555C)),
                  ),
                ),
                Positioned.fill(child: WarningShade(show)),
                Positioned(
                  left: 0,
                  bottom: 0,
                  width: wide ? deckWideWidth + 16 : size.width,
                  child: HeightReporter(
                    height: height,
                    child: Padding(
                      padding: wide ? const EdgeInsets.fromLTRB(16, 0, 0, 16) : EdgeInsets.zero,
                      child: DeckFold(
                        progress: fold,
                        icon: Icons.verified_user_rounded,
                        child: WarningScope(
                          show: show,
                          child: HomeDeck(
                            outlook: outlookFor(_here, hazards, now: _now),
                            place: _here,
                            here: true,
                            dial: 0,
                            onDial: (_) {},
                            hasMap: true,
                            hasPlaces: true,
                            onWayOut: () {},
                            onNearest: () => nearest++,
                            onReport: () {},
                            onHazards: () {},
                            onGetMap: () {},
                            weather: alerts,
                            onWeather: () {},
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: WarningDisc(
                    show,
                    room: () => wide
                        ? Rect.fromLTRB(deckWideWidth + 32, 12, size.width - 16, size.height - 16)
                        : Rect.fromLTRB(0, 8, size.width, size.height - height.value + 24),
                    fallback: () => Offset(size.width / 2, size.height - height.value + 96),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final disc = find.descendant(of: find.byType(WarningDisc), matching: find.byType(FittedBox));

  testWidgets('it says it large, and leaves by itself', (tester) async {
    await pump(tester, alerts: [_statement]);
    show.start(warnings(const [], [_statement]).single, animate: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    expect(disc, findsOneWidget);
    expect(find.descendant(of: disc, matching: find.text('Special weather statement')), findsOneWidget);
    // "A large portion of the screen", without a stretch of the imagination.
    expect(tester.getSize(disc).width, greaterThan(250));
    await tester.pumpAndSettle();
    expect(show.playing, isFalse);
    expect(disc, findsNothing);
  });

  testWidgets('a touch sends it on, and still does what it touched', (tester) async {
    await pump(tester, alerts: [_statement]);
    show.start(warnings(const [], [_statement]).single, animate: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.tap(find.text('Nearest'));
    expect(nearest, 1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1500));
    expect(show.playing, isFalse, reason: 'well before its time');

    show.start(warnings(const [], [_statement]).single, animate: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.tapAt(tester.getCenter(disc));
    expect(mapTaps, 0, reason: 'nothing behind the disc is touched');
    await tester.pumpAndSettle();
  });

  testWidgets('a folded panel opens for it', (tester) async {
    await pump(tester, alerts: [_statement]);
    await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
    await tester.pumpAndSettle();
    expect(fold.folded, isTrue);
    show.start(warnings(const [], [_statement]).single, animate: true);
    await tester.pumpAndSettle();
    expect(fold.folded, isFalse);
  });

  testWidgets('without motion it is simply there, then gone', (tester) async {
    // As the system says it, too: that must not cut the time to read it.
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pump(tester, alerts: [_statement]);
    show.start(warnings(const [], [_statement]).single, animate: false);
    await tester.pump();
    for (final ms in [400, 2600]) {
      await tester.pump(Duration(milliseconds: ms));
      expect(disc, findsOneWidget);
    }
    await tester.pumpAndSettle();
    expect(disc, findsNothing);
  });

  testWidgets('fits every screen, look and text size', (tester) async {
    for (final size in [_phone, _sideways, _window, const Size(320, 568)]) {
      for (final theme in [AppTheme.dark(), AppTheme.light(), AppTheme.nightVision()]) {
        for (final text in [1.0, 2.5]) {
          await pump(tester, size: size, theme: theme, text: text, hazards: [_spill]);
          show.start(warnings([_spill], const []).first, animate: true, driving: size == _sideways);
          await tester.pump();
          for (var i = 0; i < 14; i++) {
            await tester.pump(const Duration(milliseconds: 500));
            expect(tester.takeException(), isNull, reason: '$size $text');
          }
          expect(show.playing, isFalse);
          await tester.pumpWidget(const SizedBox());
        }
      }
    }
  });

  test('the pin is a disc that ends in its tip', () {
    const center = Offset(200, 200), tip = Offset(120, 500);
    expect(pin(center, 100, tip, 0).getBounds(), const Rect.fromLTRB(100, 100, 300, 300));
    final whole = pin(center, 100, tip, 1);
    expect(whole.contains(Offset.lerp(tip, center, 0.05)!), isTrue);
    expect(whole.getBounds().bottom, closeTo(500, 0.5));
    expect(whole.contains(const Offset(200, 101)), isTrue);
    // Too close for a point: the disc is already there.
    expect(pin(center, 100, const Offset(200, 290), 1).getBounds().bottom, 300);
  });

  // Pictures to look at: flutter test --dart-define=WARN_SHOTS=<folder>
  const shots = String.fromEnvironment('WARN_SHOTS');
  testWidgets('pictures', skip: shots.isEmpty, (tester) async {
    for (final family in ['Barlow', 'Barlow Condensed']) {
      final loader = FontLoader(family);
      for (final f in Directory('assets/fonts').listSync().whereType<File>()) {
        final name = f.uri.pathSegments.last;
        if (name.startsWith('${family.replaceAll(' ', '')}-')) {
          loader.addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
        }
      }
      await loader.load();
    }
    final icons = File('C:/src/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    if (icons.existsSync()) {
      await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())))).load();
    }
    for (final (name, size, theme, hazards, alerts) in [
      ('statement', _phone, AppTheme.dark(), <Hazard>[], [_statement]),
      ('dust', _phone, AppTheme.light(), [_dust], <WeatherAlert>[]),
      ('spill', _window, AppTheme.dark(), [_spill], <WeatherAlert>[]),
      ('night', _phone, AppTheme.nightVision(), [_spill], [_statement]),
      ('sideways', _sideways, AppTheme.dark(), <Hazard>[], [_statement]),
    ]) {
      await pump(tester, size: size, theme: theme, hazards: hazards, alerts: alerts);
      final given = warnings(hazards, alerts);
      show.start(given.first.besides([for (final w in given.skip(1)) w.headline]), animate: true);
      await tester.pump();
      final aims = switch (given.first.level) {
        WarningLevel.notice => 3500,
        WarningLevel.soon => 4100,
        _ => 4900,
      };
      var at = 0;
      for (final ms in [
        450,
        600,
        1500,
        aims + 160,
        aims + 300,
        aims + 420,
        aims + 600,
        aims + 700,
        aims + 760,
        aims + 900,
      ]) {
        await tester.pump(Duration(milliseconds: ms - at));
        at = ms;
        final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
        final data = await tester.runAsync(
          () async => (await layer.toImage(Offset.zero & size)).toByteData(format: ui.ImageByteFormat.png),
        );
        File('$shots/$name-${ms.toString().padLeft(4, '0')}.png').writeAsBytesSync(data!.buffer.asUint8List());
      }
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    }
  });
}

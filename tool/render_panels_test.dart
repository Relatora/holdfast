/// Renders the answer panels to images, in each look and size: a way to see
/// a change to lib/deck in seconds, without a device.
///
///     flutter test tool/render_panels_test.dart
///
/// Writes build/panels-LOOK.png. Under tool/ so the normal test run skips it.
library;

// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/deck/answer_deck.dart';
import 'package:holdfast/deck/outlook_dial.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/hazards/report_draft.dart';
import 'package:holdfast/home/home_deck.dart';
import 'package:holdfast/navigation/drive_view.dart';
import 'package:holdfast/navigation/road_sign_view.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/navigation/tilt.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/placement/place_deck.dart';
import 'package:holdfast/placement/report_start.dart';
import 'package:holdfast/placement/place_flow.dart';
import 'package:holdfast/placement/wind_ring.dart';
import 'package:holdfast/routing/road_signs.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/theme/holdfast_colors.dart';
import 'package:holdfast/training/drill_look.dart';
import 'package:holdfast/training/scenarios.dart';
import 'package:holdfast/training/training_controller.dart';
import 'package:holdfast/training/training_screen.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/routing/router_test.dart' show ne, routerFor, sw, town;

const _here = LatLng(42.97, -82.33);

Future<void> loadFonts() async {
  final flutter = Platform.environment['FLUTTER_ROOT'] ?? r'C:\src\flutter';
  for (final (family, files) in [
    ('Barlow', ['Regular', 'Medium', 'SemiBold', 'Bold'].map((w) => 'assets/fonts/Barlow-$w.ttf')),
    ('Barlow Condensed', ['Medium', 'SemiBold', 'Bold'].map((w) => 'assets/fonts/BarlowCondensed-$w.ttf')),
    ('MaterialIcons', ['$flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']),
  ]) {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(File(f).readAsBytes().then((b) => ByteData.sublistView(b)));
    }
    await loader.load();
  }
}

void main() {
  testWidgets('render the panels', (tester) async {
    await tester.runAsync(loadFonts);
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    final now = DateTime.now();
    final repo = HazardRepository.sandbox(deviceId: 'me');
    final dust = Hazard(
      id: 'dust',
      type: HazardType.leadDust,
      severity: HazardSeverity.high,
      latitude: 42.97,
      longitude: -82.40,
      reportedBy: 'a',
      reportedAt: now,
      details: hazardDetails(wind: const Wind(fromDegrees: 270, speedKmh: 12)),
    );
    Widget home(double dial, List<Hazard> hazards) => HomeDeck(
      outlook: outlookFor(_here, hazards, now: now),
      place: _here,
      here: true,
      dial: dial,
      onDial: (_) {},
      hasMap: true,
      hasPlaces: true,
      onWayOut: () {},
      onNearest: () {},
      onReport: () {},
      onHazards: () {},
      onGetMap: () {},
    );
    Poi poi(String name, PoiCategory c, double lat, double lon) =>
        Poi(id: name, name: name, category: c, latitude: lat, longitude: lon);
    final pois = [
      poi('Fire Station 4', PoiCategory.shelter, 42.99, -82.33),
      poi('Bluewater Health', PoiCategory.medical, 42.98, -82.35),
      poi('Canadian Tire', PoiCategory.hardware, 42.99, -82.32),
      poi('Food Basics', PoiCategory.grocery, 42.96, -82.31),
    ];
    Widget place(HazardType? type, PlaceStep step, {bool quick = false}) => PlaceDeck(
      draft: ReportDraft(at: const LatLng(42.97, -82.40), type: type, wind: const Wind(fromDegrees: 270, speedKmh: 12)),
      step: step,
      now: now,
      dial: dialTurn(const Duration(hours: 1)),
      onDial: (_) {},
      places: pois,
      onStep: (_) {},
      onReport: () {},
      onAnother: () {},
      onDone: () {},
      onCancel: () {},
      onAddReading: () {},
      quick: quick,
      spot: quick ? ReportSpot.you : ReportSpot.pin,
      accuracy: 12,
      onTakeBack: quick ? () {} : null,
    );
    final panels = <Widget Function()>[
      () => home(0, const []),
      () => home(0, [dust]),
      () => home(0.55, [dust]),
      () => NearestDeck(
        outlook: outlookFor(_here, [dust], now: now),
        place: _here,
        hits: [
          for (final p in pois)
            (poi: p, meters: distanceMeters(_here.latitude, _here.longitude, p.latitude, p.longitude)),
        ],
        hazards: [dust],
        dial: 0,
        onDial: (_) {},
        selected: const {PoiCategory.medical},
        onToggle: (_) {},
        onOpen: (_) {},
        onBack: () {},
      ),
      () => place(null, PlaceStep.kind, quick: true),
      () => place(HazardType.radiation, PlaceStep.kind),
      () => place(HazardType.roadBlocked, PlaceStep.sending, quick: true),
      () => place(HazardType.roadBlocked, PlaceStep.reported, quick: true),
      () => place(HazardType.fire, PlaceStep.pin),
      () => place(HazardType.fire, PlaceStep.details),
      () => place(HazardType.nuclearDetonation, PlaceStep.details),
      () => place(HazardType.fire, PlaceStep.reported),
      () => DrillScope(
        task: scenarios.first.objectives[1].text,
        done: 1,
        total: scenarios.first.objectives.length,
        onTap: () {},
        child: home(0, [dust]),
      ),
      () => DrillResult(
        controller: TrainingController(scenario: scenarios.first, center: _here, playerId: 'me')
          ..stars = 2
          ..score = 240,
      ),
    ];
    final track = RouteTrack(routerFor(town()).plan(sw, ne, TravelMode.walk));
    final progress = NavTracker(track).update(const LatLng(45.0, -74.997));
    final tiles = <Widget Function()>[
      ...panels,
      () => ManeuverSign(progress: progress, destination: 'NE corner'),
      () => Row(
        children: [
          const SpeedLimitSign(limit: SpeedLimit(50), look: LimitLook.plate),
          const SizedBox(width: 8),
          const SpeedBubble(kmh: 48),
          const SizedBox(width: 24),
          DrivePuck(turn: 0, animate: false, lean: TiltGeometry.maxAngle),
          DrivePuck(turn: 40, animate: false),
        ],
      ),
      () => const Row(
        children: [
          SpeedLimitSign(limit: SpeedLimit(89, miles: true), look: LimitLook.plate),
          SizedBox(width: 8),
          SpeedLimitSign(limit: SpeedLimit(100), look: LimitLook.ring),
          SizedBox(width: 8),
          SpeedBubble(kmh: 118, over: true),
          SizedBox(width: 24),
          RoadSignMarker(RoadSign.stop),
          SizedBox(width: 8),
          RoadSignMarker(RoadSign.light),
        ],
      ),
      () => Builder(
        builder: (context) {
          final map = HoldfastColors.of(context).map;
          const scale = RingScale(inner: 80, outer: 130);
          return SizedBox(
            height: 330,
            child: Stack(
              alignment: Alignment.center,
              children: [
                WindRing(
                  wind: const Wind(fromDegrees: 300, speedKmh: 22),
                  scale: scale,
                  onTurn: (_, _) {},
                  ink: map.ink,
                  onInk: map.halo,
                  halo: map.halo,
                ),
                Transform.translate(
                  offset: const Offset(0, -PlacementPin.height / 2),
                  child: const PlacementPin(type: HazardType.fire),
                ),
              ],
            ),
          );
        },
      ),
      () => SizedBox(
        height: 420,
        child: Stack(
          children: [
            const Positioned.fill(child: HazardTape()),
            Padding(
              padding: const EdgeInsets.all(20),
              child: DrillBar(
                title: scenarios.first.title,
                elapsed: const Duration(seconds: 74),
                done: 1,
                total: 4,
                notices: ValueNotifier(null),
                listOpen: false,
                onList: () {},
                onFinish: () {},
              ),
            ),
          ],
        ),
      ),
      () => PlacementBanner(
        type: HazardType.fire,
        searchOffline: (_) async => const [],
        searchOnline: null,
        onResult: (_) {},
        onCancel: () {},
      ),
    ];
    for (final (name, theme) in [
      ('dusk', AppTheme.dark()),
      ('day', AppTheme.light()),
      ('night', AppTheme.nightVision()),
    ]) {
      final key = GlobalKey();
      tester.view.physicalSize = Size(410.0 * tiles.length, 520);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppSettings>.value(value: settings),
            ChangeNotifierProvider<HazardRepository>.value(value: repo),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme,
            home: RepaintBoundary(
              key: key,
              child: Builder(
                builder: (context) => Material(
                  color: HoldfastColors.of(context).map.land,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (final p in tiles)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: SizedBox(
                            width: 390,
                            child: MediaQuery(
                              data: MediaQuery.of(context).copyWith(size: const Size(390, 700)),
                              child: p(),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AnswerDeck), findsNWidgets(panels.length));
      expect(find.byType(OutlookDial), findsWidgets);
      await tester.runAsync(() async {
        final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('build/panels-$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      });
    }
  });
}

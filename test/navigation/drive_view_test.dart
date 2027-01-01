import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/navigation/drive_view.dart';
import 'package:holdfast/navigation/lane_view.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/routing/directions.dart';
import 'package:holdfast/routing/directions_panel.dart';
import 'package:holdfast/routing/lanes.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo.dart';
import '../routing/router_test.dart' show ne, routerFor, sw, town;

Widget _app(Widget child) => MaterialApp(
  theme: AppTheme.dark(),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets('a clock shows local time, whatever the time was stamped in', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(builder: (c) => SizedBox(key: ValueKey(context = c))),
      ),
    );
    // As reports carry it, and as the clock on the wall has it.
    final stamped = DateTime.utc(2026, 12, 22, 21, 5);
    expect(formatClock(context, stamped), formatClock(context, stamped.toLocal()));
    expect(formatClock(context, DateTime(2026, 12, 22, 16, 5)), contains('4:05'));
  });

  final track = RouteTrack(routerFor(town()).plan(sw, ne, TravelMode.walk));

  testWidgets('the sign shows the next turn: arrow, distance and road', (tester) async {
    final progress = NavTracker(track).update(const LatLng(45.0, -74.993));
    await tester.pumpWidget(_app(ManeuverSign(progress: progress, destination: 'NE corner')));
    expect(find.text('East Ave'), findsOneWidget);
    expect(find.text('Turn left'), findsOneWidget);
    expect(find.text('550 m'), findsOneWidget);
    expect(find.byIcon(Icons.turn_left_rounded), findsOneWidget);
  });

  testWidgets('the sign says when you have arrived, or why it cannot guide', (tester) async {
    final tracker = NavTracker(track);
    final arrived = tracker.update(ne);
    await tester.pumpWidget(_app(ManeuverSign(progress: arrived, destination: 'NE corner')));
    expect(find.text('You have arrived at'), findsOneWidget);
    expect(find.text('NE corner'), findsOneWidget);

    await tester.pumpWidget(
      _app(const ManeuverSign(progress: null, destination: 'NE corner', problem: LocateProblem.serviceOff)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Waiting for your location'), findsOneWidget);
    expect(find.text('Location is switched off'), findsOneWidget);
  });

  testWidgets('Go needs the route to start where you are; Preview works from anywhere', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    for (final (here, canGo) in [(sw, true), (null, false)]) {
      final d = Directions(loadPack: (_) async => town().build(), mapCenter: () => sw, locate: () async => here);
      await tester.runAsync(() => d.open(to: ne, label: 'NE corner', regionId: 'town', avoid: const []));
      var went = false, previewed = false;
      await tester.pumpWidget(
        _app(
          ChangeNotifierProvider<AppSettings>.value(
            value: settings,
            child: DirectionsPanel(
              directions: d,
              onStepTap: (_) {},
              onGo: () => went = true,
              onPreview: () => previewed = true,
            ),
          ),
        ),
      );
      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();
      expect(went, canGo);
      // Pressed for a trip from somewhere else, it says why, and what works.
      expect(find.textContaining('this trip starts somewhere else'), canGo ? findsNothing : findsOneWidget);
      await tester.tap(find.text('Preview').last);
      expect(previewed, isTrue);
      expect(find.textContaining('arrive'), findsOneWidget);
    }
  });

  test('the camera pulls back as a car speeds up, and looks ahead of you', () {
    expect(driveZoom(TravelMode.car, 10 / 3.6), greaterThan(driveZoom(TravelMode.car, 100 / 3.6)));
    expect(driveZoom(TravelMode.walk, null), 18);
    const at = LatLng(45, -75);
    final centre = lookAhead(at, 0, 17, 200);
    expect(centre.latitude, greaterThan(at.latitude), reason: 'heading north: the centre is north of you');
    expect(centre.longitude, closeTo(at.longitude, 1e-9));
  });

  test('arrival clock and time left read naturally', () {
    expect(formatMinutes(const Duration(seconds: 61)), '2 min');
    expect(formatMinutes(const Duration(minutes: 65)), '1 h 05 min');
  });

  testWidgets('the lanes stand under the sign, and a screen reader says which', (tester) async {
    final semantics = tester.ensureSemantics();
    const lanes = [
      LaneHint(LaneArrow.left, LaneArrow.left),
      LaneHint(LaneArrow.through, 0),
      LaneHint(LaneArrow.through | LaneArrow.right, 0),
    ];
    final p = NavTracker(track).update(const LatLng(45.0, -74.993));
    NavProgress sees(List<LaneHint> lanes) => NavProgress(
      state: p.state,
      at: p.at,
      alongMeters: p.alongMeters,
      offMeters: p.offMeters,
      heading: p.heading,
      remainingMeters: p.remainingMeters,
      remaining: p.remaining,
      next: p.next,
      toNextMeters: p.toNextMeters,
      then: p.then,
      hazards: p.hazards,
      lanes: lanes,
    );
    await tester.pumpWidget(_app(ManeuverSign(progress: sees(const []), destination: 'NE corner')));
    expect(find.byType(LaneRow), findsNothing);
    await tester.pumpWidget(_app(ManeuverSign(progress: sees(lanes), destination: 'NE corner')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<CustomPaint>(find.descendant(of: find.byType(LaneRow), matching: find.byType(CustomPaint)))
          .where((c) => c.painter is LanePainter),
      hasLength(3),
    );
    expect(find.bySemanticsLabel(RegExp('use the left lane')), findsOneWidget);
    // As many as there can be, on a small phone.
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _app(ManeuverSign(progress: sees([for (var i = 0; i < 4; i++) ...lanes]), destination: 'NE')),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('the lanes look like those on the road', (tester) async {
    await ownLetters(tester);
    const a = LaneArrow.through, l = LaneArrow.left, r = LaneArrow.right;
    Widget sign(Turn turn, String words, List<int> lanes, {bool splits = false}) => Padding(
      padding: const EdgeInsets.all(8),
      child: SizedBox(
        width: 380,
        child: ManeuverSign(
          destination: '',
          progress: NavProgress(
            state: NavState.guiding,
            at: sw,
            alongMeters: 0,
            offMeters: 0,
            heading: 0,
            remainingMeters: 5000,
            remaining: const Duration(minutes: 5),
            next: TrackStep(RouteStep(instruction: words, meters: 100, turn: turn, at: sw), 200, LegKind.car),
            toNextMeters: 200,
            then: null,
            hazards: const [],
            lanes: laneHints(lanes, turn, splits: splits),
          ),
        ),
      ),
    );
    for (final (name, theme) in [
      ('light', AppTheme.light()),
      ('dark', AppTheme.dark()),
      ('night', AppTheme.nightVision()),
    ]) {
      tester.view.physicalSize = const Size(400, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Column(
              children: [
                sign(Turn.left, 'Turn left onto London Road', const [l, a, a | r]),
                sign(Turn.slightRight, 'Take the exit to Don Valley Parkway', const [a, a, a | 16, 16], splits: true),
                sign(Turn.right, 'Turn right onto Main Street', const [
                  1,
                  1 | l,
                  128 | l,
                  4 | a,
                  a,
                  a,
                  a | 16,
                  a | r,
                  r,
                  r | 64,
                ]),
                sign(Turn.straight, 'Continue onto Highway 402', const [128, 2, 1 | 8, 8, 64]),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await photo(tester, 'lanes-$name');
    }
  });
}

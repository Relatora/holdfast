import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/navigation/drive_view.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/routing/directions.dart';
import 'package:holdfast/routing/directions_panel.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../routing/router_test.dart' show ne, routerFor, sw, town;

Widget _app(Widget child) => MaterialApp(
  theme: AppTheme.dark(),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets('a clock shows local time, whatever the time was stamped in', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) => SizedBox(key: ValueKey(context = c)))));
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
    for (final (here, goEnabled) in [(sw, true), (null, false)]) {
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
      await tester.tap(find.text('Preview'));
      expect(went, goEnabled);
      expect(previewed, isTrue);
      expect(find.textContaining('arrive'), findsOneWidget);
      // Greyed out, Go says what it needs, in words.
      expect(find.textContaining('Go starts from my location'), goEnabled ? findsNothing : findsOneWidget);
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
}

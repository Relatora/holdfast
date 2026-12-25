import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/car_frame.dart';
import 'package:holdfast/navigation/drive_view.dart';
import 'package:holdfast/navigation/road_sign_view.dart';
import 'package:holdfast/navigation/road_watch.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/outlook/outlook_text.dart';
import 'package:holdfast/routing/road_signs.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:holdfast/routing/trip_stops.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart' hide Router;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo.dart';
import '../routing/pack_builder.dart';

const _east = Distance();
LatLng _at(double metres) => _east.offset(const LatLng(45, -75), metres, 90);

/// A road east with something new every 500 m: a stop sign for those going
/// east, one for those going west, a limit, lights on both halves of a wide
/// road, and then a stretch with a limit in miles.
RoutingGraph _road() {
  final b = PackBuilder();
  final v = [
    for (final m in [0.0, 500.0, 1000.0, 1500.0, 1530.0, 2000.0]) b.vertex(_at(m).latitude, _at(m).longitude),
  ];
  b
    ..edge(v[0], v[1], name: 'Long Rd', maxSpeed: 50, flags: EdgeFlags.stopAtEnd)
    ..edge(v[1], v[2], name: 'Long Rd', flags: EdgeFlags.stopAtStart)
    // Drawn from east to west.
    ..edge(v[3], v[2], name: 'Long Rd', maxSpeed: 80, flags: EdgeFlags.lightAtStart)
    ..edge(v[3], v[4], name: 'Long Rd', maxSpeed: 80, flags: EdgeFlags.lightAtEnd)
    ..edge(v[4], v[5], name: 'Long Rd', maxSpeed: 89, flags: EdgeFlags.miles);
  return RoutingGraph.decode(b.build());
}

RouteTrack _drive(double from, double to, {TravelMode mode = TravelMode.car}) =>
    RouteTrack(Router(_road()).plan(_at(from), _at(to), mode));

List<(RoadSign, int)> _signs(RouteTrack t) => [for (final s in t.signs) (s.sign, (s.alongMeters / 10).round() * 10)];

void main() {
  test('a drive knows where its road is one-way, and which way that leads', () {
    final b = PackBuilder();
    final v = [for (final m in [0.0, 500.0, 1000.0, 1500.0]) b.vertex(_at(m).latitude, _at(m).longitude)];
    b
      ..edge(v[0], v[1], name: 'Long Rd')
      ..edge(v[1], v[2], name: 'Long Rd', flags: EdgeFlags.carOneway)
      ..edge(v[2], v[3], name: 'Long Rd');
    final track = RouteTrack(Router(RoutingGraph.decode(b.build())).plan(_at(0), _at(1500), TravelMode.car));
    expect(track.oneWayAt(250), isNull);
    expect(track.oneWayAt(750), closeTo(90, 1));
    expect(track.oneWayAt(1250), isNull);
  });

  test('a drive knows its limits, and where it has none', () {
    final track = _drive(0, 2000);
    expect(track.limitAt(250), const SpeedLimit(50));
    expect(track.limitAt(750), isNull, reason: 'nothing is posted, and it does not guess');
    expect(track.limitAt(1250), const SpeedLimit(80));
    expect(track.limitAt(1800), const SpeedLimit(89, miles: true));
    expect(track.limitAt(1800)!.number, 55, reason: 'the number on the sign, not one worked out from kilometres');
    // Speed is told in the unit of the last sign.
    expect(
      [
        for (final m in [100.0, 750.0, 1400.0, 1800.0]) track.milesAt(m),
      ],
      [false, false, false, true],
    );
  });

  test('it comes to the signs that face it, each once', () {
    expect(_signs(_drive(0, 2000)), [(RoadSign.stop, 500), (RoadSign.light, 1500)]);
    // The other way: the lights at 1530 and 1500 are not for it, the stop at 500 is.
    expect(_signs(_drive(2000, 0)), [(RoadSign.stop, 1500)]);
  });

  test('a drive that ends before a sign does not come to it', () {
    expect(_signs(_drive(100, 400)), isEmpty);
    expect(_drive(100, 400).limitAt(100), const SpeedLimit(50));
    expect(_signs(_drive(100, 700)), [(RoadSign.stop, 400)]);
  });

  test('walking has no limits or signs', () {
    final walk = _drive(0, 2000, mode: TravelMode.walk);
    expect(walk.signs, isEmpty);
    expect(walk.limitAt(250), isNull);
  });

  test('a trip with a stop keeps them on both sides of it', () {
    final router = Router(_road());
    final plan = joinParts(
      [router.plan(_at(0), _at(700), TravelMode.car), router.plan(_at(700), _at(2000), TravelMode.car)],
      ['Shop'],
    );
    final track = RouteTrack(plan);
    expect(_signs(track), [(RoadSign.stop, 500), (RoadSign.light, 1500)]);
    expect(track.limitAt(250), const SpeedLimit(50));
    expect(track.limitAt(1250), const SpeedLimit(80));
  });

  test('every posted limit in miles comes back as it was', () {
    for (var mph = 5; mph <= 85; mph += 5) {
      expect(SpeedLimit((mph * 1.609).round(), miles: true).number, mph);
    }
  });

  test('a sign looks like those of the country', () {
    LimitLook look(int kmh, double lat, double lon, {bool miles = false}) =>
        LimitLook.at(SpeedLimit(kmh, miles: miles), lat, lon);
    expect(look(50, 42.97, -82.4), LimitLook.plate, reason: 'Sarnia');
    expect(look(89, 42.98, -82.42, miles: true), LimitLook.plate, reason: 'Port Huron');
    expect(look(80, 21.3, -157.8, miles: true), LimitLook.plate, reason: 'Honolulu');
    expect(look(48, 51.5, -0.1, miles: true), LimitLook.ring, reason: 'London');
    expect(look(50, 35.7, 139.7), LimitLook.ring, reason: 'Tokyo');
    expect(look(50, 19.4, -99.1), LimitLook.ring, reason: 'Mexico City');
    expect(look(50, 64.1, -21.9), LimitLook.ring, reason: 'Reykjavik');
  });

  test('the car is told the same, and nothing when off the route', () {
    final track = _drive(0, 2000);
    final tracker = NavTracker(track);
    Map<String, Object?> now(LatLng at, double kmh, {bool over = false, SignAhead? sign}) => carNow(
      CarScene(
        at: at,
        known: true,
        says: const Statement('', '', OutlookState.clear),
        hazards: const [],
        now: DateTime(2026),
        track: track,
        progress: tracker.update(at),
        speedMps: kmh / 3.6,
        over: over,
        sign: sign,
      ),
    );
    expect(now(_at(250), 52), containsPair('limit', 50));
    expect(now(_at(250), 58), containsPair('over', false), reason: 'the drive says when, not the speed alone');
    expect(now(_at(250), 58, over: true), containsPair('over', true));
    expect(now(_at(250), 58).containsKey('sign'), isFalse);
    expect(
      now(_at(250), 58, sign: SignAhead(RoadSign.rail, 80, _at(330))),
      containsPair('sign', {'kind': 'rail', 'meters': 80.0}),
    );
    expect(now(_at(250), 58), containsPair('plate', true));
    final unknown = now(_at(750), 58);
    expect(unknown, containsPair('speed', 58));
    expect(unknown.containsKey('limit'), isFalse);
    for (var i = 0; i < 3; i++) {
      now(const LatLng(45.01, -74.99), 40);
    }
    final lost = now(const LatLng(45.01, -74.99), 40);
    expect(lost, containsPair('mode', 'offRoute'));
    expect(lost, containsPair('speed', 40));
    expect(lost.containsKey('limit'), isFalse);
    final route = carRoute(track)!;
    expect(route['stop'], hasLength(1));
    expect(route['light'], hasLength(1));
  });

  testWidgets('the screen says the limit and the speed in the unit of the sign', (tester) async {
    Widget app(Widget child) => MaterialApp(
      theme: AppTheme.dark(),
      home: Scaffold(body: Center(child: child)),
    );
    const limit = SpeedLimit(89, miles: true);
    await tester.pumpWidget(
      app(
        const Row(
          children: [
            SpeedLimitSign(limit: limit, look: LimitLook.plate),
            SpeedBubble(kmh: 96.6, miles: true, over: true),
          ],
        ),
      ),
    );
    expect(find.text('55'), findsOneWidget);
    expect(find.text('60'), findsOneWidget);
    expect(find.text('mph'), findsOneWidget);
    expect(find.bySemanticsLabel('Speed limit 55 miles an hour'), findsOneWidget);
    expect(find.bySemanticsLabel('60 miles an hour, over the limit'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('traffic lights are one quiet line, beside the large warnings', (tester) async {
    await ownLetters(tester);
    SharedPreferences.setMockInitialValues({'batterySaver': true});
    final settings = await AppSettings.load();
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(400, 330);
    addTearDown(tester.view.reset);
    for (final (name, theme) in [('day', AppTheme.light()), ('dark', AppTheme.dark()), ('night', AppTheme.nightVision())]) {
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: settings,
          child: MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  for (final sign in RoadSign.values)
                    SignWarning(key: ValueKey(sign), SignAhead(sign, 84, const LatLng(45, -75))),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await photo(tester, 'signs-$name');
      double height(RoadSign sign) => tester.getSize(find.byKey(ValueKey(sign))).height;
      expect(height(RoadSign.light), lessThan(height(RoadSign.stop) * 0.65));
      expect(tester.takeException(), isNull);
    }
    expect(find.bySemanticsLabel(RegExp('^Traffic light in ')), findsOneWidget);
  });

  testWidgets('in night vision the signs are red, like the rest', (tester) async {
    for (final (theme, red) in [(AppTheme.nightVision(), true), (AppTheme.light(), false)]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const Column(
            children: [
              SpeedLimitSign(limit: SpeedLimit(50), look: LimitLook.ring),
              RoadSignMarker(RoadSign.stop),
              RoadSignMarker(RoadSign.light),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ColorFiltered), findsNWidgets(red ? 3 : 0));
    }
  });
}

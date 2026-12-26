import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/same_event.dart';
import 'package:holdfast/map/map_palette.dart';
import 'package:holdfast/navigation/drive_view.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/routing/directions_panel.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/traffic/road_traffic.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../photo.dart';
import '../routing/router_test.dart' show routerFor;
import '../navigation/bypass.dart' as bypass;

Hazard _jam(
  LatLng at, {
  HazardSeverity severity = HazardSeverity.moderate,
  HazardType type = HazardType.trafficJam,
  int? facing,
}) => Hazard(
  id: 'jam-${at.longitude}-$facing',
  type: type,
  severity: severity,
  latitude: at.latitude,
  longitude: at.longitude,
  reportedBy: 'someone',
  reportedAt: DateTime.utc(2026, 12, 26),
  details: {roadDirectionKey: ?facing},
);

TrafficStretch _slow(double from, double to) => TrafficStretch(from, to, Traffic.slow);
TrafficStretch _standing(double from, double to) => TrafficStretch(from, to, Traffic.standing);

/// 1 km east, a right turn, and 1 km south.
final _corner = RouteTrack(
  RoutePlan(
    mode: TravelMode.car,
    legs: [
      RouteLeg(
        kind: LegKind.car,
        points: const [LatLng(45, -75), LatLng(45, -74.9873), LatLng(44.991, -74.9873)],
        meters: 2000,
        duration: const Duration(seconds: 200),
        steps: const [
          RouteStep(instruction: 'Head east on Long Rd', meters: 1000, turn: Turn.start, at: LatLng(45, -75)),
          RouteStep(instruction: 'Turn right onto Last St', meters: 1000, turn: Turn.right, at: LatLng(45, -74.9873)),
          RouteStep(instruction: 'Arrive', meters: 0, turn: Turn.arrive, at: LatLng(44.991, -74.9873)),
        ],
      ),
    ],
  ),
);

void main() {
  final router = routerFor(bypass.town());
  // East along the Main St, about 4.7 km.
  final track = RouteTrack(router.plan(bypass.start, bypass.end, TravelMode.car));
  final middle = track.passes(bypass.middle, 40).single;

  group('a reported jam', () {
    test('slows the road up to it, and a little after', () {
      final [stretch] = reportedJams(track, [_jam(bypass.middle)]);
      expect(stretch.traffic, Traffic.slow);
      expect(stretch.from, closeTo(middle - jamBefore, 1));
      expect(stretch.to, closeTo(middle + jamAfter, 1));
    });

    test('stands still when it was reported as bad', () {
      expect(reportedJams(track, [_jam(bypass.middle, severity: HazardSeverity.high)]).single.traffic, Traffic.standing);
    });

    test('on the other side of the road is somebody else\'s, on the map and in the warnings', () {
      expect(reportedJams(track, [_jam(bypass.middle, facing: 270)]), isEmpty);
      expect(reportedJams(track, [_jam(bypass.middle, facing: 90)]), hasLength(1));
      expect(hazardsAhead(track, middle - 500, [_jam(bypass.middle, facing: 270)]), isEmpty);
      expect(hazardsAhead(track, middle - 500, [_jam(bypass.middle, facing: 90)]), hasLength(1));
      // Of a crash there you still hear: it may be in your way as well.
      expect(hazardsAhead(track, middle - 500, [_jam(bypass.middle, type: HazardType.crash, facing: 270)]), hasLength(1));
    });

    test('on another road, or of another kind, is not on this one', () {
      expect(reportedJams(track, [_jam(bypass.beside)]), isEmpty);
      expect(reportedJams(track, [_jam(bypass.middle, type: HazardType.crash)]), isEmpty);
    });

    test('is no matter on foot', () {
      final walk = RouteTrack(router.plan(bypass.start, bypass.end, TravelMode.walk));
      expect(reportedJams(walk, [_jam(bypass.middle)]), isEmpty);
    });

    test('says nothing of the road before the turn', () {
      final after = _corner.pointAt(1100);
      final [stretch] = reportedJams(_corner, [_jam(after)]);
      expect(stretch.from, closeTo(1000, 3));
      expect(stretch.to, closeTo(1300, 3));
      final before = reportedJams(_corner, [_jam(_corner.pointAt(900))]).single;
      expect(before.to, closeTo(1000, 3));
    });

    test('counts at every place it was seen, as one stretch', () {
      final further = track.pointAt(middle + 700);
      final jam = _jam(bypass.middle);
      final [stretch] = reportedJams(track, [
        jam.copyWith(alsoAt: [_jam(further)]),
      ]);
      expect(stretch.from, closeTo(middle - jamBefore, 1));
      expect(stretch.to, closeTo(middle + 700 + jamAfter, 1));
    });
  });

  test('where stretches overlap the worse one counts', () {
    expect(layTraffic([_slow(0, 1000), _standing(400, 600), _slow(900, 1200), _slow(2000, 2000)]), [
      _slow(0, 400),
      _standing(400, 600),
      _slow(600, 1200),
    ]);
    expect(layTraffic([_standing(5, 10), _slow(10, 20)]), [_standing(5, 10), _slow(10, 20)]);
    expect(layTraffic(const []), isEmpty);
  });

  test('it is put in words', () {
    final all = [_slow(1000, 1800), _standing(5000, 6200)];
    expect(trafficAhead(all, 0), 'Slow traffic in 1.0 km, for 800 m.');
    expect(trafficAhead(all, 1400), 'Slow traffic for another 400 m.');
    expect(trafficAhead(all, 1790), 'A traffic jam in 3.2 km, for 1.2 km.');
    expect(trafficAhead(all, 6200), isNull);
    expect(trafficOnTheWay(all), 'A traffic jam on 1.2 km and slow traffic on 800 m of the way.');
    expect(trafficOnTheWay(const []), isNull);
    // How long it takes is not the agency's word.
    const works = [TrafficStretch(500, 1000, Traffic.works, by: 'Kansas DOT', extra: 120)];
    expect(trafficAhead(works, 0), 'Roadworks in 500 m, for 500 m, says Kansas DOT, 2 min longer than usual.');
    const barrier = [TrafficStretch(500, 1000, Traffic.closed, by: 'Kansas DOT')];
    expect(trafficAhead(barrier, 0), 'Road closed in 500 m, for 500 m, says Kansas DOT.');
    expect(
      trafficOnTheWay([...barrier, _slow(2000, 3000), _standing(3000, 4000)]),
      'Road closed on 500 m, a traffic jam on 1.0 km and slow traffic on 1.0 km of the way.',
    );
    const wait = [TrafficStretch(1000, 2000, Traffic.standing, extra: 240)];
    expect(trafficAhead(wait, 0), 'A traffic jam in 1.0 km, for 1.0 km, 4 min longer than usual.');
    expect(trafficAhead(wait, 1500), 'A traffic jam for another 500 m, 2 min longer than usual.');
    expect(trafficOnTheWay(wait), 'A traffic jam on 1.0 km of the way, 4 min longer than usual.');
  });

  test('the wait is part of every time along the road from there on', () {
    final road = RouteTrack(track.plan), usual = road.totalSeconds;
    final tracker = NavTracker(road);
    final before = tracker.update(road.pointAt(1000)).remaining;
    road.traffic = const [TrafficStretch(2000, 3000, Traffic.standing, extra: 300)];
    expect(road.secondsAt(2000), road.usualSecondsAt(2000));
    expect(road.secondsAt(2500), closeTo(road.usualSecondsAt(2500) + 150, 0.01));
    expect(road.totalSeconds, closeTo(usual + 300, 0.01));
    expect(tracker.update(road.pointAt(1000)).remaining - before, const Duration(minutes: 5));
    expect(tracker.update(road.pointAt(3200)).remaining.inSeconds, closeTo(road.usualSecondsAt(road.length) - road.usualSecondsAt(3200), 2));
  });

  test('it is worked out once, again when something changes, and a report runs out', () {
    var asked = 0, now = DateTime.utc(2026, 12, 26);
    var jams = [_jam(bypass.middle)];
    final traffic = RoadTraffic(
      hazards: () {
        asked++;
        return jams;
      },
      clock: () => now,
    );
    addTearDown(traffic.dispose);
    final first = traffic.on(track);
    expect(first, hasLength(1));
    expect(traffic.on(track), same(first));
    expect(asked, 1);
    traffic.changed();
    expect(traffic.on(track), same(first), reason: 'the car is not sent the same again');
    expect(asked, 2);
    jams = [];
    now = now.add(RoadTraffic.lasts * 2);
    expect(traffic.on(track), isEmpty);
    expect(traffic.on(null), isEmpty);
  });

  testWidgets('roadworks, slow, standing and closed look different in every light', (tester) async {
    tester.view
      ..physicalSize = const Size(400, 420)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    track.traffic = [
      TrafficStretch(middle - 900, middle - 500, Traffic.works),
      _slow(middle - 500, middle - 100),
      _standing(middle - 100, middle + 300),
      TrafficStretch(middle + 300, middle + 700, Traffic.closed),
    ];
    addTearDown(() => track.traffic = const []);
    for (final (name, map) in [('day', MapPalette.day), ('dusk', MapPalette.dusk), ('night', MapPalette.night)]) {
      for (final driving in [true, false]) {
        await tester.pumpWidget(
          MaterialApp(
            home: FlutterMap(
              key: ValueKey('$name $driving'),
              options: MapOptions(initialCenter: track.pointAt(middle - 100), initialZoom: 14, backgroundColor: map.land),
              children: driving
                  ? driveRouteLayers(track, middle - 1100, map)
                  : routeLayers(track.plan, map, track: track),
            ),
          ),
        );
        await tester.pump();
        final layer = tester.widgetList<PolylineLayer>(find.byType(PolylineLayer)).last;
        final [works, slow, standing, closed, slowCars, standingCars, barrier] = layer.polylines;
        expect({slow.color, standing.color, map.route}, hasLength(3));
        expect((works.color, closed.color), (slow.color, standing.color));
        expect({slowCars.pattern, standingCars.pattern, barrier.pattern}, hasLength(3));
        await photo(tester, 'traffic-$name-${driving ? 'drive' : 'plan'}');
      }
    }
  });
}

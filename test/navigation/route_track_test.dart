import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/routing/lanes.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/road_signs.dart';
import 'package:latlong2/latlong.dart';

import '../routing/router_test.dart' show ne, routerFor, se, sw, town;

import 'package:holdfast/routing/directions.dart' show avoidAreas;
import 'package:holdfast/outlook/outlook.dart';

/// Walking from SW to NE: 1.1 km east along South St, then left and
/// 1.1 km north up East Ave.
RoutePlan _walk() => routerFor(town()).plan(sw, ne, TravelMode.walk);

Hazard _hazard(String id, HazardType type, LatLng at) => Hazard(
  id: id,
  type: type,
  severity: HazardSeverity.high,
  latitude: at.latitude,
  longitude: at.longitude,
  reportedBy: 'someone',
  reportedAt: DateTime.utc(2026, 11, 28),
);

/// A straight 1 km road east with turns 500 m and 600 m along: the second
/// comes too soon after the first to wait for.
RoutePlan _closeTurns() {
  const a = LatLng(45, -75), b = LatLng(45, -74.9873);
  final mid = const Distance().offset(a, 500, 90), after = const Distance().offset(a, 600, 90);
  return RoutePlan(
    mode: TravelMode.car,
    legs: [
      RouteLeg(
        kind: LegKind.car,
        points: const [a, b],
        meters: 1000,
        duration: const Duration(seconds: 100),
        steps: [
          const RouteStep(instruction: 'Head east on Long Rd', meters: 500, turn: Turn.start, at: a),
          RouteStep(instruction: 'Bear left onto Fork Rd', meters: 100, turn: Turn.slightLeft, at: mid),
          RouteStep(instruction: 'Turn right onto Last St', meters: 400, turn: Turn.right, at: after),
          const RouteStep(instruction: 'Arrive at your destination', meters: 0, turn: Turn.arrive, at: b),
        ],
      ),
    ],
  );
}

void main() {
  test('a car beside the road faces along it before it sets off', () {
    final beside = LatLng(sw.latitude - 0.00018, sw.longitude + 0.002); // 20 m from South St.
    final track = RouteTrack(routerFor(town()).plan(beside, ne, TravelMode.car));
    expect(track.bearingAt(0), closeTo(90, 1));
    expect(NavTracker(track).update(beside).heading, closeTo(90, 1));
    // From the middle of a field, the way to the road comes first.
    final far = LatLng(sw.latitude - 0.0009, sw.longitude + 0.002);
    expect(RouteTrack(routerFor(town()).plan(far, ne, TravelMode.car)).bearingAt(0), closeTo(0, 5));
  });

  test('a route becomes one line with each step placed along it', () {
    final plan = _walk();
    final track = RouteTrack(plan);
    expect(track.length, closeTo(plan.meters, plan.meters * 0.005));
    // The router and the track measure segments a little differently.
    expect(track.totalSeconds, closeTo(plan.duration.inSeconds, plan.duration.inSeconds * 0.01));
    expect([for (final s in track.steps) s.step.turn], [Turn.start, Turn.left, Turn.arrive]);
    expect(track.steps[1].alongMeters, closeTo(1100, 20), reason: 'the turn is at the SE corner');
    expect(track.steps.last.alongMeters, closeTo(track.length, 1));
    expect(track.bearingAt(500), closeTo(90, 1), reason: 'heading east on South St');
    expect(track.bearingAt(1600), closeTo(0, 1), reason: 'heading north on East Ave');
  });

  test('halfway along the first street: the next turn, the distance to it and the time left', () {
    final track = RouteTrack(_walk());
    final tracker = NavTracker(track);
    final p = tracker.update(const LatLng(45.0001, -74.993)); // 11 m north of South St, halfway
    expect(p.state, NavState.guiding);
    expect(p.alongMeters, closeTo(550, 15));
    expect(p.offMeters, closeTo(11, 2));
    expect(p.at.latitude, closeTo(45.0, 1e-6), reason: 'drawn on the road');
    expect(p.next!.step.instruction, 'Turn left onto East Ave');
    expect(p.toNextMeters, closeTo(550, 20));
    expect(p.then, isNull, reason: 'the arrival is a kilometre after the turn');
    expect(p.remainingMeters, closeTo(track.length - 550, 20));
    expect(p.remaining.inSeconds, closeTo(track.totalSeconds * p.remainingMeters / track.length, 5));
    expect(p.heading, closeTo(90, 1));
  });

  test('one stray fix is not a wrong turn; three in a row are', () {
    final tracker = NavTracker(RouteTrack(_walk()));
    tracker.update(const LatLng(45.0, -74.995));
    const away = LatLng(45.002, -74.993); // 220 m north of the route
    expect(tracker.update(away).state, NavState.guiding);
    expect(tracker.update(away).state, NavState.guiding);
    final third = tracker.update(away);
    expect(third.state, NavState.offRoute);
    expect(third.at, away, reason: 'off the route, you are drawn where you are');
    expect(third.alongMeters, closeTo(394, 15), reason: 'progress holds at the last place on the route');
    // Back on the road: guidance carries on.
    expect(tracker.update(const LatLng(45.0, -74.992)).state, NavState.guiding);
  });

  test('a rough fix gets more leeway before it counts as off the route', () {
    final strict = NavTracker(RouteTrack(_walk()));
    final lenient = NavTracker(RouteTrack(_walk()));
    const parallel = LatLng(45.0004, -74.993); // 44 m off
    for (var i = 0; i < 3; i++) {
      strict.update(parallel);
      lenient.update(parallel, accuracyMeters: 60);
    }
    expect(strict.update(parallel).state, NavState.offRoute);
    expect(lenient.update(parallel, accuracyMeters: 60).state, NavState.guiding);
  });

  test('close to the end is arrived, and stays arrived', () {
    final tracker = NavTracker(RouteTrack(_walk()));
    expect(tracker.update(const LatLng(45.0098, -74.986)).state, NavState.guiding, reason: '22 m short');
    expect(tracker.update(const LatLng(45.0099, -74.986)).state, NavState.arrived);
    expect(tracker.update(const LatLng(45.0095, -74.986)).state, NavState.arrived, reason: 'GPS jitter after arriving');
  });

  test('a turn right after the next one shows as "then"', () {
    final tracker = NavTracker(RouteTrack(_closeTurns()));
    final p = tracker.update(const Distance().offset(const LatLng(45, -75), 300, 90));
    expect(p.next!.step.instruction, 'Bear left onto Fork Rd');
    expect(p.toNextMeters, closeTo(200, 2));
    expect(p.then!.step.instruction, 'Turn right onto Last St');
  });

  test('hazards near the road ahead are found, nearest first; ones behind or far away are not', () {
    final track = RouteTrack(_walk());
    final hazards = [
      _hazard('up-east-ave', HazardType.roadBlocked, const LatLng(45.005, -74.986)),
      _hazard('at-the-corner', HazardType.flood, const LatLng(45.0005, -74.9865)),
      _hazard('behind', HazardType.roadBlocked, const LatLng(45.0, -74.998)),
      _hazard('far-away', HazardType.roadBlocked, const LatLng(45.03, -74.95)),
    ];
    final ahead = hazardsAhead(track, 550, hazards);
    expect([for (final h in ahead) h.hazard.id], ['at-the-corner', 'up-east-ave']);
    // The flood's 300 m area reaches the road 300 m before the corner: the
    // warning counts to its edge, not its middle.
    expect(ahead.first.aheadMeters, closeTo(1100 - 39 - 295 - 550, 25));
    expect(ahead.first.clearanceMeters, lessThan(0), reason: 'the road runs through it');
    // The block is 555 m up East Ave, with a 40 m area around it.
    expect(ahead.last.aheadMeters, closeTo(550 + 555 - 40, 30));
    expect(hazardsAhead(track, 550, hazards, lookAhead: 150), isEmpty, reason: 'beyond the look-ahead');
    // Inside the flood already, it is zero metres ahead.
    expect(hazardsAhead(track, 1000, hazards).first.aheadMeters, 0);
  });

  test('traffic is told of on the road itself, to those on wheels, and never avoided', () {
    final router = routerFor(town());
    final drive = RouteTrack(router.plan(sw, ne, TravelMode.car));
    final crash = _hazard('crash', HazardType.crash, const LatLng(45.0, -74.991));
    // 110 m to the side: another road's trouble, though a hazard would count.
    final elsewhere = _hazard('elsewhere', HazardType.trafficJam, const LatLng(44.999, -74.991));
    final ahead = hazardsAhead(drive, 0, [crash, elsewhere]);
    expect(ahead.single.hazard, crash);
    expect(ahead.single.title, 'Crash ahead');
    expect(ahead.single.asks, isTrue);
    expect(hazardsAhead(RouteTrack(_walk()), 0, [crash]), isEmpty, reason: 'nobody on foot is held up by it');
    for (final type in HazardType.values.where((t) => t.isTraffic)) {
      expect(avoidAreas([_hazard('t', type, ne)]), isEmpty, reason: '$type is no reason to go another way');
      expect(outlookFor(ne, [_hazard('t', type, ne)], now: DateTime.now()).threats, isEmpty);
    }
  });

  test('a hazard beside the road goes once you have passed it', () {
    final track = RouteTrack(_walk());
    // 120 m south of South St, half way along it: twice the lines' reach.
    final beside = _hazard('beside', HazardType.powerLines, LatLng(sw.latitude - 120 / 111320, -74.993));
    HazardAhead? at(double along) => hazardsAhead(track, along, [beside]).firstOrNull;
    expect(at(200)!.title, endsWith('ahead'));
    expect(at(560)!.inside, isFalse, reason: 'beside it is not in it');
    expect(at(560)!.title, endsWith('here'), reason: 'just seen: still time to answer');
    expect(at(760), isNull, reason: 'behind you');
  });

  test('smoke is an alert once it is there, not while it is on its way', () {
    final track = RouteTrack(_walk());
    final reported = DateTime.utc(2026, 12, 22, 13);
    final smoke = Hazard(
      id: 'smoke',
      type: HazardType.fire,
      severity: HazardSeverity.high,
      latitude: 45,
      longitude: -75 - 5 / 78.7,
      reportedBy: 'a',
      reportedAt: reported,
      details: hazardDetails(wind: const Wind(fromDegrees: 270, speedKmh: 10)),
    );
    expect(hazardsAhead(track, 100, [smoke], now: reported.add(const Duration(minutes: 5))), isEmpty);
    expect(hazardsAhead(track, 100, [smoke], now: reported.add(const Duration(hours: 1))), hasLength(1));
  });

  test('turn distances are rounded the way a driver reads them', () {
    expect(formatTurnDistance(9), 'Now');
    expect(formatTurnDistance(44), '40 m');
    expect(formatTurnDistance(347), '350 m');
    expect(formatTurnDistance(990), '1.0 km');
    expect(formatTurnDistance(1240), '1.2 km');
    expect(formatTurnDistance(14400), '14 km');
  });

  test('a step is split into the action and the road for the sign', () {
    expect(signWords('Turn left onto Bank St'), ('Turn left', 'Bank St'));
    expect(signWords('Head east on South St'), ('Head east', 'South St'));
    expect(signWords('Get off at Union'), ('Get off', 'Union'));
    expect(signWords('Arrive at your destination'), ('Arrive', 'your destination'));
    expect(signWords('Head straight to the destination'), ('Head straight', 'the destination'));
  });

  test('the preview plays the route back on the road, faster than planned', () {
    final track = RouteTrack(_walk());
    final sim = RouteSimulator(track, speedUp: 10);
    expect(sim.duration.inSeconds, closeTo(track.totalSeconds / 10, 1));
    for (var s = 0; s <= sim.duration.inSeconds; s += 7) {
      final frame = sim.at(Duration(seconds: s));
      expect(track.snap(frame.at).offMeters, lessThan(1));
      expect(frame.done, isFalse);
    }
    final halfway = sim.at(sim.duration ~/ 2);
    expect(track.snap(halfway.at).alongMeters, closeTo(track.length / 2, 10));
    expect(halfway.speedMps, closeTo(track.length / track.totalSeconds, 0.1), reason: 'walking pace');
    final end = sim.at(sim.duration + const Duration(seconds: 1));
    expect(end.done, isTrue);
    expect(end.at.latitude, closeTo(ne.latitude, 1e-6));
    expect(se.latitude, 45.0);
  });

  /// A straight road with lights this far along it.
  RouteTrack roadWith(List<int> along, {int meters = 1000}) => RouteTrack(
    RoutePlan(
      mode: TravelMode.car,
      legs: [
        RouteLeg(
          kind: LegKind.car,
          points: [
            for (final m in [0, ...along, meters]) LatLng(0, m / 111195),
          ],
          meters: meters.toDouble(),
          duration: const Duration(seconds: 80),
          steps: const [],
          signs: [for (var i = 1; i <= along.length; i++) (i, RoadSign.light)],
        ),
      ],
    ),
  );

  /// Where its lights are told.
  List<int> lightsAt(List<int> along) => [for (final sign in roadWith(along).signs) sign.alongMeters.round()];

  test('all the lights still to come are there, however many and however far', () {
    final along = [for (var m = 400; m <= 4800; m += 400) m];
    final ahead = roadWith(along, meters: 5000).signsAhead(1000);
    expect([for (final sign in ahead) sign.alongMeters.round()], along.skip(2));
  });

  test('the crossings around a wide junction and the junction itself are one set of lights', () {
    // Before, on and after it, 56 metres in all; then the next junction.
    expect(lightsAt([200, 228, 256, 320]), [200, 320]);
  });

  test('junctions on short blocks stay apart, though their crossings are close', () {
    // Junctions every 84 metres, each with a crossing 20 metres on either side.
    expect(
      lightsAt([
        for (var m = 100; m < 500; m += 84) ...[m - 20, m, m + 20],
      ]),
      [80, 164, 248, 332, 416],
    );
  });

  group('by ferry', () {
    /// A kilometre of road, five of water, and a kilometre more.
    const a = LatLng(45, -75);
    LatLng at(double east, [double north = 0]) =>
        const Distance().offset(const Distance().offset(a, east, 90), north, 0);
    final track = RouteTrack(
      RoutePlan(
        mode: TravelMode.car,
        legs: [
          RouteLeg(
            kind: LegKind.car,
            points: [a, at(1000), at(6000), at(7000)],
            meters: 7000,
            duration: const Duration(minutes: 30),
            boats: const [(1, 2)],
            steps: [
              const RouteStep(instruction: 'Head east on Dock Rd', meters: 1000, turn: Turn.start, at: a),
              RouteStep(instruction: 'Take the Island Ferry', meters: 5000, turn: Turn.straight, at: at(1000)),
              RouteStep(instruction: 'Leave the ferry onto Shore Rd', meters: 1000, turn: Turn.straight, at: at(6000)),
              RouteStep(instruction: 'Arrive at your destination', meters: 0, turn: Turn.arrive, at: at(7000)),
            ],
          ),
        ],
      ),
    );

    test('the boat may sail its own way, and you still get there', () {
      final tracker = NavTracker(track)..update(at(900));
      NavProgress? p;
      for (var x = 1500.0; x <= 5500; x += 500) {
        p = tracker.update(at(x, 700));
        expect(p.state, NavState.guiding, reason: '$x m along, 700 m to the side');
        expect(p.at.latitude, greaterThan(45.005), reason: 'drawn on the water where it is');
      }
      expect(p!.next!.step.instruction, 'Leave the ferry onto Shore Rd');
      expect(p.toNextMeters, closeTo(500, 60));
    });

    test('beside the road on land it is off the route all the same', () {
      final tracker = NavTracker(track)..update(at(100));
      for (var i = 0; i < 3; i++) {
        tracker.update(at(500, 300));
      }
      expect(tracker.update(at(500, 300)).state, NavState.offRoute);
    });
  });

  test('the lanes show when it is time to change over, and not long before', () {
    const hints = [LaneHint(LaneArrow.left, LaneArrow.left), LaneHint(LaneArrow.through, 0)];
    const a = LatLng(45, -75);
    final turn = const Distance().offset(a, 3000, 90), end = const Distance().offset(a, 3500, 90);
    NavTracker drive(int seconds) => NavTracker(
      RouteTrack(
        RoutePlan(
          mode: TravelMode.car,
          legs: [
            RouteLeg(
              kind: LegKind.car,
              points: [a, turn, end],
              meters: 3500,
              duration: Duration(seconds: seconds),
              steps: [
                const RouteStep(instruction: 'Head east', meters: 3000, turn: Turn.start, at: a),
                RouteStep(instruction: 'Turn left', meters: 500, turn: Turn.left, at: turn, lanes: hints),
                RouteStep(instruction: 'Arrive', meters: 0, turn: Turn.arrive, at: end),
              ],
            ),
          ],
        ),
      ),
    );
    List<LaneHint> at(NavTracker t, double along) => t.update(t.track.pointAt(along)).lanes;
    // In town, 36 km/h: from 450 m before it.
    expect(at(drive(350), 2400), isEmpty);
    expect(at(drive(350), 2600), hints);
    // On a motorway, 126 km/h: from about 1.5 km.
    expect(at(drive(100), 1300), isEmpty);
    expect(at(drive(100), 1600), hints);
    // Past the turn they are gone.
    expect(at(drive(100), 3100), isEmpty);
  });
}

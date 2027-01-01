import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/routing/lanes.dart';
import 'package:holdfast/routing/road_kinds.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:latlong2/latlong.dart';

import 'pack_builder.dart';

const l = LaneArrow.left, s = LaneArrow.through, r = LaneArrow.right;
const sl = LaneArrow.slightLeft, sr = LaneArrow.slightRight, bus = LaneArrow.closed;

/// Which lanes are the ones to be in: "+" is one, "-" isn't.
String pick(Lanes lanes, Turn turn, {bool splits = false}) =>
    laneHints(lanes, turn, splits: splits).map((h) => h.good ? '+' : '-').join();

void main() {
  test('the lanes with the arrow of the turn', () {
    expect(pick([l, s, s | r], Turn.left), '+--');
    expect(pick([l, s, s | r], Turn.right), '--+');
    expect(pick([l, s, s | r], Turn.straight), '-++');
    expect(laneHints([l, s | r], Turn.right).last, const LaneHint(s | r, r), reason: 'the arrow to follow');
    expect(pick([sl, s, s], Turn.left), '+--', reason: 'nothing else there goes left');
    expect(pick([l, sl, s], Turn.left), '+--', reason: 'two streets go left, and this is the nearer');
  });

  test('a bare lane goes straight on', () {
    expect(pick([l, 0, 0], Turn.straight), '-++');
    expect(pick([l, 0], Turn.right), '', reason: 'no arrow says that one can');
  });

  test('nothing where there is nothing to choose, or no telling', () {
    expect(pick([l, l], Turn.left), '');
    expect(pick([l | s, s], Turn.straight), '', reason: 'any of them will do');
    expect(pick([l, s, r], Turn.uTurn), '');
    expect(pick([], Turn.left), '', reason: 'on the way into a roundabout');
    // The road bends a little. Is that straight on, or the left?
    expect(pick([l, s, r], Turn.slightLeft), '');
    expect(pick([l, r], Turn.slightLeft), '+-');
    expect(pick([s, r], Turn.slightLeft), '+-');
  });

  test('where the road splits', () {
    expect(pick([s, s, s | sr, sr], Turn.slightRight, splits: true), '--++');
    expect(pick([s, s, r], Turn.slightRight, splits: true), '--+');
    expect(pick([s, s, sr], Turn.slightLeft, splits: true), '++-');
  });

  test('a lane for buses is no lane', () {
    expect(pick([l, s, r | bus], Turn.straight), '-+');
    expect(pick([s, r | bus], Turn.straight), '');
  });

  test('in words that can be heard once', () {
    String? words(String good) => laneWords([for (final c in good.split('')) LaneHint(s, c == '+' ? s : 0)]);
    expect(words('+--'), 'the left lane');
    expect(words('--+'), 'the right lane');
    expect(words('++-'), 'the two left lanes');
    expect(words('-+++'), 'the three right lanes');
    expect(words('-+-'), 'the middle lane');
    expect(words('-++-'), 'the two middle lanes');
    expect(words('-+--'), 'the second lane from the left');
    expect(words('--+-'), 'the second lane from the right');
    expect(words('-++--'), isNull);
    expect(words('+-+'), isNull);
    expect(words('---'), isNull);
    expect(words(''), isNull);
  });

  group('on the way', () {
    /// East along Main St over a wide avenue, whose halves are 30 m apart: the
    /// near one comes from the north, the far one goes there.
    ///
    ///            4    5
    ///            ↓    ↑
    ///     0 ──── 1 ── 2 ──── 3
    const start = LatLng(45, -75.01);
    LatLng to(double east, double north) => const Distance().offset(const Distance().offset(start, east, 90), north, 0);
    PackBuilder wide({bool nearGoesNorth = false, bool backwards = false}) {
      final b = PackBuilder();
      for (final p in [start, to(500, 0), to(530, 0), to(1000, 0), to(500, 600), to(530, 600)]) {
        b.vertex(p.latitude, p.longitude);
      }
      if (backwards) {
        b.edge(1, 0, name: 'Main St');
      } else {
        b.edge(0, 1, name: 'Main St');
      }
      return b
        ..edge(1, 2, name: 'Main St')
        ..edge(2, 3, name: 'Main St')
        ..edge(nearGoesNorth ? 1 : 4, nearGoesNorth ? 4 : 1, name: 'North Ave', flags: EdgeFlags.carOneway)
        ..edge(2, 5, name: 'North Ave', flags: EdgeFlags.carOneway);
    }

    List<LaneHint> lanes(PackBuilder b, {TravelMode mode = TravelMode.car}) =>
        Router(RoutingGraph.decode(b.build()))
            .plan(start, to(530, 600), mode)
            .steps
            .firstWhere((step) => step.instruction == 'Turn left onto North Ave')
            .lanes;

    test('those before a wide road count for its far side', () {
      final found = lanes(wide()..lanes(0, forward: [l, s, s]));
      expect(found.map((h) => h.good), [true, false, false]);
      expect(lanes(wide()..lanes(0, forward: [l, s, s]), mode: TravelMode.walk), isEmpty);
    });

    test('but not when one can turn off before', () {
      expect(lanes(wide(nearGoesNorth: true)..lanes(0, forward: [l, s, s])), isEmpty);
      final own = wide(nearGoesNorth: true)
        ..lanes(0, forward: [l, s, s])
        ..lanes(1, forward: [l, l, s]);
      expect(lanes(own).map((h) => h.good), [true, true, false]);
    });

    test('of the side one drives on, also against how the street is drawn', () {
      final b = wide(backwards: true)..lanes(0, forward: [s, r], backward: [l, s]);
      expect(lanes(b).map((h) => h.good), [true, false]);
      expect(lanes(wide(backwards: true)..lanes(0, forward: [l, s])), isEmpty);
    });

    test('none by the arrows before a roundabout', () {
      final b = wide()
        ..lanes(0, forward: [l, s])
        ..lanes(1, forward: []);
      expect(lanes(b), isEmpty);
    });

    test('a map with parts that are newer still reads', () {
      final b = wide()
        ..forbid([0, 1, 4])
        ..lanes(0, forward: [l, s]);
      final graph = RoutingGraph.decode(b.build(newerPart: true));
      expect(graph.turnNotes, hasLength(1));
      expect(graph.lanes, {
        0: [l, s],
      });
    });
  });

  group('roads to keep off', () {
    /// North to south: a toll road straight there, and a street a good deal
    /// longer. The island is only reached by boat, by two that hardly differ.
    const north = LatLng(45.05, -75), south = LatLng(45, -75), island = LatLng(44.95, -75);
    Router router({bool street = true}) {
      final b = PackBuilder();
      for (final p in [
        north,
        south,
        island,
        const LatLng(45.025, -75.05),
        const LatLng(45.0, -75.06),
        const LatLng(44.945, -75),
      ]) {
        b.vertex(p.latitude, p.longitude);
      }
      b.edge(0, 1, name: 'Highway 9', cls: RoadClass.motorway, maxSpeed: 100, flags: EdgeFlags.toll);
      if (street) {
        b
          ..edge(0, 3, name: 'Old Rd', cls: RoadClass.secondary)
          ..edge(3, 1, name: 'Old Rd', cls: RoadClass.secondary);
      }
      const boat = EdgeFlags.ferry;
      b
        ..edge(1, 2, name: 'Island Ferry', cls: RoadClass.road, flags: boat, maxSpeed: 100)
        ..edge(2, 5, name: 'Island Rd')
        ..edge(1, 4, name: 'Shore Rd', cls: RoadClass.secondary)
        ..edge(4, 2, name: 'Long Ferry', cls: RoadClass.road, flags: boat, maxSpeed: 95);
      return Router(RoutingGraph.decode(b.build()));
    }

    Set<RoadKind> on(RoutePlan plan) => plan.kinds;

    test('goes around them where there is a way, and by them where there is none', () {
      expect(on(router().plan(north, south, TravelMode.car)), {RoadKind.toll, RoadKind.highway});
      for (final kind in [RoadKind.toll, RoadKind.highway]) {
        expect(on(router().plan(north, south, TravelMode.car, without: {kind})), isEmpty, reason: kind.name);
        expect(on(router(street: false).plan(north, south, TravelMode.car, without: {kind})), contains(kind));
      }
      // The next plan of the same router is an ordinary one again.
      final same = router()..plan(north, south, TravelMode.car, without: {RoadKind.toll});
      expect(on(same.plan(north, south, TravelMode.car)), contains(RoadKind.toll));
    });

    test('an island is sailed to by the usual boat, for all that', () {
      final usual = router().plan(south, island, TravelMode.car);
      final off = router().plan(south, island, TravelMode.car, without: {RoadKind.ferry});
      expect(on(usual), {RoadKind.ferry});
      expect(off.steps.map((s) => s.instruction), usual.steps.map((s) => s.instruction));
      expect(usual.steps.map((s) => s.instruction), contains('Take the Island Ferry'));
    });

    test('a boat takes everybody the same time, and has no speed limit', () {
      // 5.56 km at 10 km/h.
      for (final mode in [TravelMode.car, TravelMode.bike, TravelMode.walk]) {
        final plan = router().plan(south, island, mode);
        expect(plan.duration.inMinutes, closeTo(33, 1), reason: mode.name);
        expect(plan.legs.expand((leg) => leg.limits).map((l) => l.$2).nonNulls, isEmpty);
        expect(plan.legs.single.boats, hasLength(1));
      }
    });

    test('the other ways to go stay off them too', () {
      final ways = router().ways(north, south, TravelMode.car, without: {RoadKind.toll}).toList();
      expect(ways, isNotEmpty);
      expect(ways.expand(on), isNot(contains(RoadKind.toll)));
    });
  });

  test('on foot the quick boat is found, although nobody walks that fast', () {
    // Around the bay it is 12 km. Across it is 11 km the other way first by
    // the straight line, but by a boat at 60 km/h.
    final b = PackBuilder();
    for (final p in const [
      LatLng(45, -75),
      LatLng(45, -75.01),
      LatLng(45, -74.80),
      LatLng(45.0, -74.81),
      LatLng(45.03, -74.90),
    ]) {
      b.vertex(p.latitude, p.longitude);
    }
    b
      ..edge(0, 1, name: 'Pier')
      ..edge(1, 2, name: 'Fast Ferry', cls: RoadClass.road, flags: EdgeFlags.ferry, maxSpeed: 150)
      ..edge(2, 3, name: 'Pier')
      ..edge(0, 4, name: 'Bay Rd')
      ..edge(4, 3, name: 'Bay Rd');
    final plan = Router(RoutingGraph.decode(b.build()))
        .plan(const LatLng(45, -75), const LatLng(45, -74.81), TravelMode.walk);
    expect(plan.kinds, {RoadKind.ferry});
    expect(plan.duration.inMinutes, lessThan(50));
  });
}

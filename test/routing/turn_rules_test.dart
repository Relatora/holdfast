import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:holdfast/routing/trip_streets.dart';
import 'package:holdfast/routing/turn_rules.dart';
import 'package:latlong2/latlong.dart';

import 'pack_builder.dart';

/// Streets of about 800 by 1100 m. South St is the fast one, so the way from
/// the west end to the north of Second Ave is to turn left at the second
/// crossing:
///
///     6 ─ North St ─ 7 ─────────── 8
///     │              │             │
///   First Ave    Second Ave    Third Ave
///     │              │             │
///     1 ─ South St ─ 2 ─────────── 3
///
/// Second Ave is where one square of saved areas ends and the next begins.
const _lat = 45.0, _north = 45.01, _west = -74.54125;
LatLng at(int vertex) => LatLng(vertex >= 3 ? _north : _lat, _west + (vertex % 3) * .01);

PackBuilder blocks() {
  final b = PackBuilder();
  for (var v = 0; v < 6; v++) {
    b.vertex(at(v).latitude, at(v).longitude);
  }
  return b
    ..edge(0, 1, name: 'South St', cls: RoadClass.primary)
    ..edge(1, 2, name: 'South St', cls: RoadClass.primary)
    ..edge(0, 3, name: 'First Ave')
    ..edge(1, 4, name: 'Second Ave')
    ..edge(2, 5, name: 'Third Ave')
    ..edge(3, 4, name: 'North St')
    ..edge(4, 5, name: 'North St');
}

final monday8 = DateTime(2026, 12, 28, 8), sunday8 = DateTime(2026, 12, 27, 8);

List<String> drive(PackBuilder b, LatLng from, LatLng to, {DateTime? now, double? heading, TravelMode mode = TravelMode.car}) =>
    streets(Router(RoutingGraph.decode(b.build()), clock: () => now ?? monday8).plan(from, to, mode, heading: heading));

const east = 90.0, west = 270.0;

List<String> streets(RoutePlan plan) => [
  for (final s in plan.steps)
    ?RegExp(r'\b(South|North|First|Second|Third)\b').firstMatch(s.instruction)?[1],
];

/// Partway along a street, so that it matters which way one comes.
LatLng between(int a, int b, [double t = .5]) => LatLng(
  at(a).latitude + (at(b).latitude - at(a).latitude) * t,
  at(a).longitude + (at(b).longitude - at(a).longitude) * t,
);

void main() {
  final start = between(0, 1), goal = between(1, 4);

  test('goes around the block instead of making a forbidden turn', () {
    expect(drive(blocks(), start, goal), ['South', 'Second']);
    expect(drive(blocks()..forbid([0, 1, 4]), start, goal, heading: east), ['South', 'Third', 'North', 'Second']);
    expect(drive(blocks()..forbid([0, 1, 4]), start, goal, heading: west), ['South', 'First', 'North', 'Second']);
  });

  test('also when the turn is right ahead', () {
    // 30 m before the crossing, as when a drive is worked out again there.
    final way = drive(blocks()..forbid([0, 1, 4]), between(0, 1, .96), goal, heading: east);
    expect(way, ['South', 'Third', 'North', 'Second'], reason: 'on, and not back the way it came');
  });

  test('does not turn round at the next crossing to get past a sign', () {
    // South St goes on far beyond, without another way up.
    final b = PackBuilder();
    for (final p in [at(0), at(1), at(2), at(3), at(4), const LatLng(45, _west + .06)]) {
      b.vertex(p.latitude, p.longitude);
    }
    b
      ..edge(0, 1, name: 'South St', cls: RoadClass.primary)
      ..edge(1, 2, name: 'South St', cls: RoadClass.primary)
      ..edge(2, 5, name: 'South St', cls: RoadClass.primary)
      ..edge(0, 3, name: 'First Ave')
      ..edge(1, 4, name: 'Second Ave')
      ..edge(3, 4, name: 'North St')
      ..forbid([0, 1, 4]);
    expect(drive(b, at(0), goal), ['First', 'North', 'Second']);
  });

  test('only straight on', () {
    final b = blocks()
      ..forbid([0, 1, 0])
      ..forbid([0, 1, 4]);
    expect(drive(b, between(0, 1, .9), goal, heading: east), ['South', 'Third', 'North', 'Second']);
  });

  test('a rule for certain hours counts then, by the time one gets there', () {
    final b = blocks()..forbid([0, 1, 4], hours: [(31, 7 * 60, 9 * 60)]);
    expect(drive(b, start, goal, now: monday8), isNot(['South', 'Second']));
    expect(drive(b, start, goal, now: sunday8), ['South', 'Second']);
    expect(drive(b, start, goal, now: DateTime(2026, 12, 28, 9, 1)), ['South', 'Second']);
    // It starts while on the way.
    expect(drive(b, start, goal, now: DateTime(2026, 12, 28, 6, 59, 50)), isNot(['South', 'Second']));
  });

  test('hours that go on past midnight', () {
    const hours = TurnHours([(days: 16, from: 22 * 60, to: 6 * 60)]); // Friday night
    expect(hours.covers(DateTime(2026, 12, 25, 23)), isTrue);
    expect(hours.covers(DateTime(2026, 12, 26, 5, 59)), isTrue, reason: 'Saturday morning');
    expect(hours.covers(DateTime(2026, 12, 26, 6)), isFalse);
    expect(hours.covers(DateTime(2026, 12, 25, 5)), isFalse, reason: 'Friday morning');
    const sunday = TurnHours([(days: 64, from: 22 * 60, to: 6 * 60)]);
    expect(sunday.covers(DateTime(2026, 12, 28, 1)), isTrue, reason: 'Monday, from Sunday');
  });

  test('a rule over several streets forbids only all of them in a row', () {
    // Not along South St and then back by North St, by way of Second Ave.
    final b = blocks()..forbid([0, 1, 4, 3]);
    final onNorth = between(3, 4);
    expect(drive(blocks(), between(0, 1, .9), onNorth, heading: east), ['South', 'Second', 'North']);
    expect(drive(b, between(0, 1, .9), onNorth, heading: east), isNot(['South', 'Second', 'North']));
    // The same two last streets, from elsewhere.
    expect(drive(b, between(1, 2, .1), onNorth, heading: west), ['South', 'Second', 'North']);
    // And the first two, on the way to elsewhere.
    expect(drive(b, between(0, 1, .9), between(4, 5, .2)), ['South', 'Second', 'North']);
  });

  test('a rule that begins along another one', () {
    final b = blocks()
      ..forbid([0, 1, 4, 5])
      ..forbid([1, 4, 3]);
    expect(drive(b, between(0, 1, .9), between(4, 5, .2)), isNot(['South', 'Second', 'North']));
    expect(drive(b, between(0, 1, .9), between(3, 4, .8)), isNot(['South', 'Second', 'North']));
  });

  test('the way out of a dead end is back', () {
    final b = blocks();
    final end = b.vertex(45.02, _west);
    b.edge(3, end, name: 'Third Ave');
    // Set out towards the end of it: there is no other way than to turn there.
    expect(drive(b, const LatLng(45.0199, _west), at(4)), isNotEmpty);
  });

  test('a way with a forbidden turn is better than none', () {
    final b = PackBuilder();
    for (final v in [0, 1, 2, 4]) {
      b.vertex(at(v).latitude, at(v).longitude);
    }
    b
      ..edge(0, 1, name: 'South St', flags: 1)
      ..edge(1, 2, name: 'South St', flags: 1)
      ..edge(1, 3, name: 'Second Ave')
      ..forbid([0, 1, 3]);
    expect(drive(b, start, goal), ['South', 'Second']);
  });

  test('walking and cycling have nothing to do with it', () {
    final b = blocks()..forbid([0, 1, 4]);
    expect(drive(b, start, goal, mode: TravelMode.walk), ['South', 'Second']);
    expect(drive(b, start, goal, mode: TravelMode.bike), ['South', 'Second']);
  });

  test('the arm is told by the bend next to the junction', () {
    final b = PackBuilder();
    for (var v = 0; v < 6; v++) {
      b.vertex(at(v).latitude, at(v).longitude);
    }
    const bend = LatLng(45.003, _west + .009);
    b
      ..edge(0, 1, name: 'South St', cls: RoadClass.primary)
      ..edge(1, 2, name: 'South St', cls: RoadClass.primary)
      ..edge(1, 4, name: 'Second Ave', shape: const [bend, LatLng(45.007, _west + .009)])
      ..edge(2, 5, name: 'Third Ave')
      ..edge(4, 5, name: 'North St')
      ..forbid([0, 1, 4], last: bend);
    final graph = RoutingGraph.decode(b.build());
    expect(graph.turns.count, 1);
    expect(drive(b, start, const LatLng(45.005, _west + .009), heading: east), ['South', 'Third', 'North', 'Second']);
  });

  test('a rule whose street is not in the file is left out', () {
    final b = blocks()..forbid([0, 1, 4], last: const LatLng(45.5, _west));
    final graph = RoutingGraph.decode(b.build());
    expect((graph.turnNotes.length, graph.turns.count), (1, 0));
    expect(drive(b, start, goal), ['South', 'Second']);
  });

  test('passes over what a later version may add', () {
    final b = blocks()..forbid([0, 1, 4]);
    expect(RoutingGraph.decode(b.build(newerPart: true)).turns.count, 1);
  });

  test('a turn from one square into the next', () {
    // The same blocks, cut in two along Second Ave: the rule and South St up
    // to the crossing are in the one file, Second Ave is in the other.
    PackBuilder part(List<int> corners) {
      final b = PackBuilder()..shared = {};
      for (final v in corners) {
        final here = b.vertex(at(v).latitude, at(v).longitude);
        if (v == 1 || v == 4) b.shared![here] = 1000 + v;
      }
      return b;
    }

    final west = part([0, 1, 3, 4])
      ..edge(0, 1, name: 'South St', cls: RoadClass.primary)
      ..edge(0, 2, name: 'First Ave')
      ..edge(2, 3, name: 'North St')
      ..forbid([0, 1, 3]);
    final east = part([1, 2, 4, 5])
      ..edge(0, 1, name: 'South St', cls: RoadClass.primary)
      ..edge(0, 2, name: 'Second Ave')
      ..edge(1, 3, name: 'Third Ave')
      ..edge(2, 3, name: 'North St');
    final files = {'9-149-184': west.build(), '9-150-184': east.build()};
    final trip = TripStreets.join([...files.keys], (id) => files[id], [start, goal]);
    expect((trip.graph.edgeCount, trip.graph.turns.count), (7, 1));
    final plan = Router(trip.graph, clock: () => monday8).plan(start, goal, TravelMode.car, heading: 90);
    expect(streets(plan), ['South', 'Third', 'North', 'Second']);
  });

  test('other ways and the way back from a closed road keep to it as well', () {
    final router = Router(RoutingGraph.decode((blocks()..forbid([0, 1, 4])).build()), clock: () => monday8);
    for (final plan in router.ways(at(0), goal, TravelMode.car)) {
      final way = streets(plan).join(' ');
      expect(way, isNot(contains('South Second')));
    }
  });
}

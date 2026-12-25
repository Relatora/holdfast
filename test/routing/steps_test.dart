import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/navigation/route_track.dart' show signWords;
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:latlong2/latlong.dart';

import 'pack_builder.dart';
import 'router_test.dart' show routerFor;

List<String> _say(PackBuilder b, LatLng from, LatLng to, [TravelMode mode = TravelMode.car]) => [
  for (final step in routerFor(b).plan(from, to, mode).steps) step.instruction,
];

void main() {
  /// Side Road, a ramp that splits onto Highway 402 one way or the other, and
  /// an exit to Mill Road. All going east; the ramps lie to the south.
  PackBuilder highway() {
    final b = PackBuilder();
    final west = b.vertex(45, -75.02), ramp = b.vertex(45, -75.01), on = b.vertex(45, -74.95);
    b
      ..edge(west, ramp, name: 'Side Road')
      ..edge(ramp, on, name: 'Side Road');
    final split = b.vertex(44.9994, -75.006);
    final join = b.vertex(44.9984, -75.0), other = b.vertex(44.9996, -75.0);
    b
      ..edge(ramp, split, cls: RoadClass.motorwayLink, oneway: EdgeFlags.carOneway)
      ..edge(split, join, cls: RoadClass.motorwayLink, oneway: EdgeFlags.carOneway)
      ..edge(split, other, cls: RoadClass.motorwayLink, oneway: EdgeFlags.carOneway);
    final before = b.vertex(44.9984, -75.01), exit = b.vertex(44.9984, -74.98), far = b.vertex(44.9984, -74.95);
    for (final (from, to) in [(before, join), (join, exit), (exit, far)]) {
      b.edge(from, to, cls: RoadClass.motorway, oneway: EdgeFlags.carOneway, name: 'Highway 402', modes: ModeBits.car);
    }
    final foot = b.vertex(44.9978, -74.975), south = b.vertex(44.99, -74.975);
    b
      ..edge(exit, foot, cls: RoadClass.motorwayLink, oneway: EdgeFlags.carOneway)
      ..edge(foot, south, name: 'Mill Road');
    return b;
  }

  test('a highway is joined and left in words a driver knows', () {
    final said = _say(highway(), const LatLng(45, -75.02), const LatLng(44.99, -74.975));
    expect(said, [
      'Head east on Side Road',
      'Take the ramp to Highway 402',
      'Keep right to Highway 402',
      'Merge onto Highway 402',
      'Take the exit to Mill Road',
      'Turn right onto Mill Road',
      'Arrive at your destination',
    ]);
    expect(signWords(said[1]), ('Take the ramp', 'Highway 402'));
    expect(signWords(said[2]), ('Keep right', 'Highway 402'));
  });

  test('the arrow points to the side the exit is on', () {
    final plan = routerFor(highway()).plan(const LatLng(45, -75.02), const LatLng(44.99, -74.975), TravelMode.car);
    final exit = plan.steps.firstWhere((s) => s.instruction.startsWith('Take the exit'));
    expect(exit.turn, Turn.slightRight);
  });

  test('a lane that cuts a corner is the turn itself', () {
    final b = PackBuilder();
    final a = b.vertex(45, -75), off = b.vertex(45, -74.99), corner = b.vertex(45, -74.9895);
    final on = b.vertex(44.9996, -74.9895), south = b.vertex(44.99, -74.9895);
    b
      ..edge(a, off, name: 'Long Road')
      ..edge(off, corner, name: 'Long Road')
      ..edge(off, on, cls: RoadClass.primaryLink, oneway: EdgeFlags.carOneway)
      ..edge(corner, on, name: 'Mill Road', oneway: EdgeFlags.carOneway)
      ..edge(on, south, name: 'Mill Road');
    expect(_say(b, const LatLng(45, -75), const LatLng(44.99, -74.9895)), [
      'Head east on Long Road',
      'Turn right onto Mill Road',
      'Arrive at your destination',
    ]);
  });

  test('straight on over a stretch without a name is no step', () {
    final b = PackBuilder();
    final at = [for (var i = 0; i < 4; i++) b.vertex(45, -75.0 + i * 0.01)];
    b
      ..edge(at[0], at[1], name: 'Long Road')
      ..edge(at[1], at[2])
      ..edge(at[2], at[3], name: 'Long Road');
    final plan = routerFor(b).plan(const LatLng(45, -75), const LatLng(45, -74.97), TravelMode.car);
    expect(plan.steps.map((s) => s.instruction), ['Head east on Long Road', 'Arrive at your destination']);
    expect(plan.steps.first.meters, closeTo(plan.meters, 5), reason: 'the stretch still counts');
  });

  test('nobody is sent onto "the road"', () {
    final b = PackBuilder();
    final a = b.vertex(45, -75), c = b.vertex(45, -74.99), n = b.vertex(45.01, -74.99);
    b
      ..edge(a, c)
      ..edge(c, n);
    List<String> said() => _say(b, const LatLng(45, -75), const LatLng(45.01, -74.99));
    expect(said(), ['Head east', 'Arrive at your destination'], reason: 'it only bends');
    b.edge(c, b.vertex(45, -74.98));
    expect(said(), ['Head east', 'Turn left', 'Arrive at your destination']);
  });

  test('a street that turns a corner is followed round it', () {
    final b = PackBuilder();
    final a = b.vertex(45, -75), c = b.vertex(45, -74.99), n = b.vertex(45.01, -74.99);
    b
      ..edge(a, c, name: 'Bank St')
      ..edge(c, n, name: 'Bank St')
      ..edge(c, b.vertex(45, -74.98), name: 'Other St');
    final said = _say(b, const LatLng(45, -75), const LatLng(45.01, -74.99));
    expect(said[1], 'Turn left to stay on Bank St');
    expect(signWords(said[1]), ('Turn left', 'Bank St'));
  });

  test('a small roundabout is not a row of turns', () {
    final b = PackBuilder();
    // Four sides of 25 m, driven anticlockwise.
    final ring = [
      b.vertex(45, -75),
      b.vertex(45.0001, -74.9998),
      b.vertex(45.0003, -74.9998),
      b.vertex(45.0004, -75),
    ];
    for (var i = 0; i < 4; i++) {
      b.edge(ring[i], ring[(i + 1) % 4], oneway: EdgeFlags.carOneway);
    }
    b
      ..edge(b.vertex(44.99, -75), ring[0], name: 'South St')
      ..edge(ring[1], b.vertex(45.0001, -74.99), name: 'East St')
      ..edge(ring[3], b.vertex(45.01, -75), name: 'North St');
    final said = _say(b, const LatLng(44.99, -75), const LatLng(45.01, -75));
    expect(said.where((s) => s.startsWith('Turn')).length, lessThanOrEqualTo(2), reason: 'in and out: $said');
    expect(said[said.length - 2], endsWith('North St'));
  });

  test('a kind of way that can be seen is still told', () {
    final b = PackBuilder();
    final a = b.vertex(45, -75), c = b.vertex(45, -74.99), n = b.vertex(45.01, -74.99);
    b
      ..edge(a, c, name: 'Park Lane')
      ..edge(c, n, cls: RoadClass.footway, modes: ModeBits.foot);
    expect(
      _say(b, const LatLng(45, -75), const LatLng(45.01, -74.99), TravelMode.walk)[1],
      'Turn left onto the footpath',
    );
  });
}

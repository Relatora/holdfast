import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/routing/road_signs.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:holdfast/signs/added_sign.dart';
import 'package:holdfast/signs/junction.dart';
import 'package:latlong2/latlong.dart';

import '../routing/pack_builder.dart';

const _far = Distance();
LatLng _at(double east, [double north = 0]) =>
    _far.offset(_far.offset(const LatLng(45, -75), east, 90), north, 0);

/// Long Road runs east. It meets Side Street at 500 m, the way into a car park
/// at 700 m, and at 1000 m Wide Avenue, which is two one-way halves 24 m
/// apart. At 1500 m a motorway goes over it, with a bend just above.
RoutingGraph _town({int longFlags = 0}) {
  final b = PackBuilder();
  int v(double east, [double north = 0]) => b.vertex(_at(east, north).latitude, _at(east, north).longitude);
  final start = v(0), side = v(500), park = v(700), west = v(1000), east = v(1024), end = v(2000);
  const long = RoadClass.secondary;
  b
    ..edge(start, side, name: 'Long Road', cls: long, flags: longFlags)
    ..edge(side, park, name: 'Long Road', cls: long)
    ..edge(park, west, name: 'Long Road', cls: long)
    ..edge(west, east, name: 'Long Road', cls: long)
    ..edge(east, end, name: 'Long Road', cls: long)
    ..edge(v(500, 400), side, name: 'Side Street')
    ..edge(side, v(500, -400), name: 'Side Street')
    ..edge(park, v(700, 60), cls: RoadClass.service)
    ..edge(v(1000, 400), west, name: 'Wide Avenue', flags: EdgeFlags.carOneway)
    ..edge(west, v(1000, -400), name: 'Wide Avenue', flags: EdgeFlags.carOneway)
    ..edge(v(1024, -400), east, name: 'Wide Avenue', flags: EdgeFlags.carOneway)
    ..edge(east, v(1024, 400), name: 'Wide Avenue', flags: EdgeFlags.carOneway)
    ..edge(v(1500, -600), v(1500, 600), name: 'Motorway', cls: RoadClass.motorway, shape: [_at(1500, 8)]);
  return RoutingGraph.decode(b.build());
}

RouteTrack _drive(RoutingGraph graph, LatLng from, LatLng to) => RouteTrack(Router(graph).plan(from, to, TravelMode.car));

List<SignSpot> _spots(List<(RoadSign, Junction, int?)> signs) {
  final when = DateTime.utc(2026, 12, 30);
  return foldSigns([
    for (final (i, (sign, junction, way)) in signs.indexed)
      HazardEvent.sign(
        'e$i',
        signId: 's$i',
        deviceId: 'me',
        at: when,
        payload: AddedSign(id: 's$i', sign: sign, at: junction.at, also: junction.also, way: way, by: 'me', when: when).toJson(),
      ),
  ], now: when);
}

List<(RoadSign, int)> _signs(RouteTrack track) => [for (final s in track.signs) (s.sign, s.alongMeters.round())];

void main() {
  final graph = _town();
  final out = _drive(graph, _at(0), _at(2000)), back = _drive(graph, _at(2000), _at(0));

  test('it is the junction you have just passed, or stand before', () {
    int? where(double along) {
      final found = junctionOnTheWay(graph, out, along);
      return found == null ? null : const Distance().distance(_at(0), found.junction.at).round();
    }

    expect(where(480), 500, reason: 'waiting at the line');
    expect(where(505), 500);
    expect(where(600), 500, reason: 'six seconds on');
    expect(where(705), 700, reason: 'right at the way in, which may have lights');
    expect(where(640), 500, reason: 'and not the way in that comes next');
    expect(where(300), isNull, reason: 'too far from any to be sure');
    expect(where(1400), isNull);
    final found = junctionOnTheWay(graph, out, 520)!;
    expect(found.way, closeTo(90, 1));
    expect(found.junction.name, 'Long Road and Side Street');
    expect(junctionOnTheWay(graph, back, 2000 - 480)!.way, closeTo(270, 1));
  });

  test('two people who press at different moments mean one sign', () {
    final [a, b, c] = [for (final along in [485.0, 530.0, 620.0]) junctionOnTheWay(graph, out, along)!.junction];
    expect({a.at, b.at, c.at}, hasLength(1));
    expect(_spots([(RoadSign.light, a, null), (RoadSign.light, c, null)]), hasLength(1));
  });

  test('a light is for every road there, a stop sign for the way it faces', () {
    final junction = junctionAt(graph, _at(490, 10))!;
    final down = _drive(graph, _at(500, 400), _at(500, -400));
    for (final (sign, way, on) in [
      (RoadSign.light, null, [true, true, true]),
      (RoadSign.stop, 90, [true, false, false]),
      (RoadSign.stop, 180, [false, false, true]),
    ]) {
      final added = _spots([(sign, junction, way)]);
      expect([
        for (final track in [out, back, down]) (track..addSigns(added)).signs.any((s) => s.sign == sign),
      ], on, reason: '$sign $way');
    }
    for (final track in [out, back]) {
      track.addSigns(const []);
      expect(track.signs, isEmpty, reason: 'taken back');
    }
  });

  test('the lights of a wide road are for both of its halves, and once', () {
    final wide = junctionAt(graph, _at(1002, 2))!;
    expect(wide.also, hasLength(1));
    final added = _spots([(RoadSign.light, wide, null)]);
    expect(_signs(out..addSigns(added)), [(RoadSign.light, 1000)]);
    expect(_drive(graph, _at(1024, -400), _at(1024, 400))..addSigns(added), hasSigns(1), reason: 'the other half');
    expect(_drive(graph, _at(1000, 400), _at(1000, -400))..addSigns(added), hasSigns(1));
    out.addSigns(const []);
  });

  test('a road on a bridge over it hears nothing', () {
    final b = PackBuilder();
    int v(double east, double north) => b.vertex(_at(east, north).latitude, _at(east, north).longitude);
    final mid = v(500, 0);
    for (final (east, north) in [(0.0, 0.0), (1000.0, 0.0), (500.0, 500.0)]) {
      b.edge(v(east, north), mid, name: 'Low Road');
    }
    b.edge(v(0, -300), v(1000, 300), name: 'High Road', cls: RoadClass.primary);
    final graph = RoutingGraph.decode(b.build());
    final over = _drive(graph, _at(0, -300), _at(1000, 300));
    expect(over.passes(_at(500), 5), isNotEmpty, reason: 'it does pass right over it');
    expect(over..addSigns(_spots([(RoadSign.light, junctionAt(graph, _at(500))!, null)])), hasSigns(0));
  });

  test('what the map has is known, and is not said twice', () {
    final graph = _town(longFlags: EdgeFlags.stopAtEnd), junction = junctionAt(graph, _at(500))!;
    expect(junction.has(RoadSign.stop, way: 92), isTrue);
    expect(junction.has(RoadSign.stop, way: 270), isFalse);
    expect(junction.has(RoadSign.light), isFalse);
    final track = _drive(graph, _at(0), _at(2000));
    expect(track..addSigns(_spots([(RoadSign.stop, junction, 90)])), hasSigns(1));
  });

  test('a press names every way in, and finds nothing between junctions', () {
    final junction = junctionAt(graph, _at(505, -5))!;
    expect(
      [for (final a in junction.approaches) '${a.road} ${a.direction}']..sort(),
      ['Long Road east', 'Long Road west', 'Side Street north', 'Side Street south'],
    );
    expect(junctionAt(graph, _at(1300)), isNull);
    expect(junctionAt(graph, _at(690)), isNotNull, reason: 'the entrance of a car park can have lights');
  });

  test('the same signs stay the same list', () {
    final before = out.signs;
    out.addSigns(_spots([]));
    expect(identical(out.signs, before), isTrue);
  });
}

Matcher hasSigns(int n) => isA<RouteTrack>().having((t) => t.signs.length, 'signs', n);

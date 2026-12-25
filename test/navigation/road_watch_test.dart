import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/navigation/road_watch.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/routing/road_signs.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:latlong2/latlong.dart';

import '../routing/pack_builder.dart';

LatLng _at(double metres) => const Distance().offset(const LatLng(45, -75), metres, 90);

/// A road east: lights at 300 m, a railway at 600 m and a stop sign at 900 m.
RouteTrack _track() {
  final b = PackBuilder();
  final v = [for (final m in [0.0, 300.0, 600.0, 900.0, 1500.0]) b.vertex(_at(m).latitude, _at(m).longitude)];
  b
    ..edge(v[0], v[1], name: 'Long Rd', flags: EdgeFlags.lightAtEnd)
    ..edge(v[1], v[2], name: 'Long Rd', flags: EdgeFlags.railAtEnd)
    ..edge(v[2], v[3], name: 'Long Rd', flags: EdgeFlags.railAtStart | EdgeFlags.stopAtEnd)
    ..edge(v[3], v[4], name: 'Long Rd');
  return RouteTrack(Router(RoutingGraph.decode(b.build())).plan(_at(0), _at(1500), TravelMode.car));
}

void main() {
  test('a railway crossing is on the road from both sides', () {
    expect(_track().signs.map((s) => s.sign), [RoadSign.light, RoadSign.rail, RoadSign.stop]);
    final b = PackBuilder();
    final v = [for (final m in [0.0, 300.0, 600.0]) b.vertex(_at(m).latitude, _at(m).longitude)];
    b
      ..edge(v[0], v[1], name: 'Long Rd', flags: EdgeFlags.railAtEnd)
      ..edge(v[1], v[2], name: 'Long Rd', flags: EdgeFlags.railAtStart);
    final router = Router(RoutingGraph.decode(b.build()));
    for (final (from, to) in [(_at(0), _at(600)), (_at(600), _at(0))]) {
      expect(RouteTrack(router.plan(from, to, TravelMode.car)).signs.map((s) => s.sign), [RoadSign.rail]);
    }
  });

  test('a sign is warned of eight seconds ahead, and stays while you brake for it', () {
    final track = _track(), tracker = NavTracker(track), watch = SignWatch();
    SignAhead? go(double along, double pace) => watch.update(track, tracker.update(track.pointAt(along)), pace);
    expect(go(200, 14), isNull, reason: 'no warning for traffic lights');
    expect(go(450, 14), isNull, reason: 'eleven seconds away');
    expect(go(500, 14)?.sign, RoadSign.rail);
    // Eight seconds are 32 metres now, but the crossing is still coming.
    expect(go(530, 4)?.meters, closeTo(70, 2));
    expect(go(610, 10), isNull, reason: 'over it, and the stop sign is far');
    expect(go(800, 14)?.sign, RoadSign.stop);
    expect(go(899, 1)?.sign, RoadSign.stop);
    expect(go(920, 5), isNull);
  });

  test('being over the limit takes a moment, and so does being under it', () {
    final watch = SpeedWatch(), start = DateTime(2026);
    bool at(int seconds, double? kmh, [int? limit = 50]) =>
        watch.update(kmh, limit == null ? null : SpeedLimit(limit), start.add(Duration(seconds: seconds)));
    expect(at(0, 60), isFalse, reason: 'overtaking is over before it would help');
    expect(at(2, 60), isFalse);
    expect(at(3, 60), isTrue);
    expect(at(4, 51.5), isTrue);
    expect(at(5, 50.5), isFalse, reason: 'close enough');
    expect(at(6, 52), isFalse, reason: 'and no blinking around the limit');
    expect(at(20, 52), isFalse);
    expect(at(21, 90, 80), isFalse);
    expect(at(25, 90, 80), isTrue);
    expect(at(26, 90, null), isFalse, reason: 'no limit known here');
    expect(at(27, null), isFalse);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/navigation/other_ways.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/routing/router.dart';
import 'package:latlong2/latlong.dart';

import '../navigation/bypass.dart';
import 'pack_builder.dart';
import 'router_test.dart' show routerFor;

void main() {
  const east = 90.0, west = 270.0;
  bool uses(RoutePlan plan, String street) => plan.steps.any((s) => s.instruction.contains(street));

  group('other ways there', () {
    test('the best first, then another road', () {
      final ways = routerFor(town()).ways(start, end, TravelMode.car).toList();
      expect(ways, hasLength(2));
      expect(uses(ways.first, 'Side Road'), isFalse);
      expect(uses(ways.last, 'Side Road'), isTrue);
      expect(
        ways.last.duration,
        greaterThan(ways.first.duration),
        reason: 'its own time, not what the search was told',
      );
    });

    test('none where there is one road', () {
      expect(routerFor(town(bypass: false)).ways(start, end, TravelMode.car), hasLength(1));
    });

    test('not one that goes through what the best one keeps out of', () {
      final ways = routerFor(town()).ways(start, end, TravelMode.car, avoid: const [Avoid(middle, 200)]).toList();
      expect(ways, hasLength(1));
      expect(uses(ways.single, 'Side Road'), isTrue);
    });

    test('not one that takes far longer', () {
      final b = PackBuilder();
      final f = b.vertex(45, -74.99), j = b.vertex(45, -74.95);
      b
        ..edge(f, j, name: 'Main St')
        ..edge(f, j, name: 'Long Way', shape: const [LatLng(45.05, -74.97)]);
      expect(routerFor(b).ways(fork, join, TravelMode.car), hasLength(1));
    });

    test('looking for them changes nothing for the next plan', () {
      final router = routerFor(town());
      final before = router.plan(start, end, TravelMode.car);
      router.ways(start, end, TravelMode.car).toList();
      expect(router.plan(start, end, TravelMode.car).points, before.points);
      // Nor does giving up half way.
      router.ways(start, end, TravelMode.car, heading: east).first;
      expect(router.plan(start, end, TravelMode.car).points, before.points);
    });
  });

  group('heading somewhere', () {
    // Just past the fork, on the Main St, with the hazard further along.
    const past = LatLng(45, -74.985), hazard = [Avoid(middle, 200, source: 'tree')];

    test('a way that has to turn round is not one, until nothing else is left', () {
      final router = routerFor(town());
      expect(uses(router.plan(past, end, TravelMode.car, avoid: hazard), 'Side Road'), isTrue);
      final on = router.plan(past, end, TravelMode.car, avoid: hazard, heading: east);
      expect(uses(on, 'Side Road'), isFalse);
      expect(on.through, {'tree'}, reason: 'and it says so');
    });

    test('the other way, there is nothing to turn round for', () {
      final plan = routerFor(town()).plan(past, end, TravelMode.car, avoid: hazard, heading: west);
      expect(uses(plan, 'Side Road'), isTrue);
    });
  });

  group('beside the road being driven', () {
    final [main, side] = routerFor(town()).ways(start, end, TravelMode.car).toList();
    final now = RouteTrack(main);

    test('where it parts, for how long, and at what cost', () {
      final way = OtherWay.beside(now, side, along: 0)!;
      expect(way.forkMeters, closeTo(788, 10));
      expect(way.line.first, fork);
      expect(way.line.last, join);
      expect(way.extra, side.duration - main.duration);
      expect(metersFromLine(way.line, way.labelAt), lessThan(1));
      expect(metersFromLine(way.line, beside), lessThan(1));
    });

    test('from part of the way along, it counts from there', () {
      const here = LatLng(45, -74.995);
      final along = now.snap(here).alongMeters;
      final from = routerFor(town()).ways(here, end, TravelMode.car, heading: east).last;
      final way = OtherWay.beside(now, from, along: along)!;
      expect(way.forkMeters, closeTo(788, 10));
      expect(way.extra.inSeconds, closeTo((side.duration - main.duration).inSeconds, 2));
    });

    test('the same road is no other way', () => expect(OtherWay.beside(now, main, along: 0), isNull));

    test('in words', () {
      expect(extraLabel(const Duration(minutes: 4)), '+4 min');
      expect(extraLabel(const Duration(seconds: -20)), 'Same time');
      expect(extraLabel(const Duration(minutes: -2)), '2 min faster');
      expect(extraWords(const Duration(seconds: 65)), 'takes 1 minute longer');
      expect(extraWords(Duration.zero), 'takes about as long');
      expect(extraWords(const Duration(minutes: -3)), 'is 3 minutes faster');
    });
  });

  test('a quick road is quick and a slow one slow, and together they take the planned time', () {
    final b = PackBuilder();
    final s = b.vertex(45, -75), m = b.vertex(45, -74.97), e = b.vertex(45, -74.94);
    b
      ..edge(s, m, name: 'Lane', maxSpeed: 30)
      ..edge(m, e, name: 'Highway', maxSpeed: 100);
    final plan = routerFor(b).plan(start, end, TravelMode.car), track = RouteTrack(plan);
    final half = track.length / 2;
    expect(track.secondsAt(half), greaterThan((track.totalSeconds - track.secondsAt(half)) * 2));
    expect(track.totalSeconds, closeTo(plan.duration.inSeconds, 1));
  });
}

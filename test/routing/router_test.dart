import 'dart:io';
import 'dart:math' show Random;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/navigation/route_track.dart' show metersFromLine;
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:latlong2/latlong.dart';

import 'pack_builder.dart';

/// A one-block town, about 1.1 km a side:
///
///     NW ──── North St ──── NE
///     │ (West Ave bulges     │
///     │  out a little, so    East Ave
///     │  it is the longer    │
///     │  way round)          │
///     SW ──── South St ──── SE
const sw = LatLng(45.000, -75.000), se = LatLng(45.000, -74.986);
const ne = LatLng(45.010, -74.986), nw = LatLng(45.010, -75.000);

PackBuilder town({int eastOneway = 0}) {
  final b = PackBuilder();
  final vSW = b.vertex(sw.latitude, sw.longitude), vSE = b.vertex(se.latitude, se.longitude);
  final vNE = b.vertex(ne.latitude, ne.longitude), vNW = b.vertex(nw.latitude, nw.longitude);
  b
    ..edge(vSW, vSE, name: 'South St')
    // Drawn north to south, so a one-way flag means "southbound only".
    ..edge(vNE, vSE, name: 'East Ave', flags: eastOneway)
    ..edge(vNW, vNE, name: 'North St')
    ..edge(vSW, vNW, name: 'West Ave', shape: const [LatLng(45.005, -75.002)]);
  return b;
}

Router routerFor(PackBuilder b) => Router(RoutingGraph.decode(b.build()));

void main() {
  group('decoding', () {
    test('round-trips names, positions and shapes', () {
      final graph = RoutingGraph.decode(town().build());
      expect(graph.vertexCount, 4);
      expect(graph.edgeCount, 4);
      expect(graph.nameOf(0), 'South St');
      expect(graph.vertex(2).latitude, closeTo(45.010, 1e-6));
      expect(graph.shape(3).length, 3, reason: 'West Ave keeps its bend');
      expect(graph.lengthMeters(0), closeTo(1100, 15));
    });

    test('rejects files that are not routing packs', () {
      expect(() => RoutingGraph.decode(Uint8List.fromList([1, 2, 3, 4, 5])), throwsA(isA<RoutingFormatException>()));
    });
  });

  group('places set back from the road', () {
    /// An airport north of town: a service road among the runways that no
    /// other road leads to, and the pin right beside it.
    (Router, LatLng) airport({int eastOneway = 0, int islandModes = ModeBits.foot | ModeBits.bike | ModeBits.car}) {
      final b = town(eastOneway: eastOneway);
      final a = b.vertex(45.0140, -74.9930), c = b.vertex(45.0140, -74.9900);
      b.edge(a, c, name: 'Apron', cls: RoadClass.service, modes: islandModes);
      return (routerFor(b), const LatLng(45.0141, -74.9900));
    }

    test('a drive goes to the nearest road that can be reached, and stops there', () {
      final (router, pin) = airport();
      final plan = router.plan(sw, pin, TravelMode.car);
      // North St, right below it: not over the fence to the pin.
      expect(plan.points.last.latitude, closeTo(45.010, 1e-6));
      expect(plan.points.last.longitude, closeTo(-74.990, 1e-6));
      expect(plan.steps.last.at, plan.points.last);
      expect(plan.meters, closeTo(1156 + 786, 20), reason: 'the road only, by West Ave');
    });

    test('setting out from there works too', () {
      final (router, pin) = airport();
      final plan = router.plan(pin, sw, TravelMode.car);
      expect(plan.points.last, sw);
      expect(plan.steps.map((s) => s.instruction), isNot(contains(contains('Apron'))));
    });

    test('within it, its own roads are the way', () {
      final (router, pin) = airport();
      final plan = router.plan(const LatLng(45.0140, -74.9930), pin, TravelMode.car);
      expect(plan.steps.first.instruction, contains('Apron'));
    });

    test('a driveway is no reason to stop short', () {
      const door = LatLng(45.0105, -74.986); // 55 m from the corner
      expect(routerFor(town()).plan(sw, door, TravelMode.car).points.last, door);
    });

    test('a hazard on the only road is not a reason to stop short of it', () {
      final (router, _) = airport();
      final plan = router.plan(sw, ne, TravelMode.car, avoid: const [Avoid(ne, 200)]);
      expect(plan.throughHazard, isTrue);
      expect(plan.points.last, ne);
    });

    test('nor is a one-way street', () {
      final (router, _) = airport(eastOneway: EdgeFlags.carOneway);
      expect(router.plan(sw, ne, TravelMode.car).points.last, ne);
    });

    test('a drive never ends on the motorway', () {
      final b = town();
      final west = b.vertex(45.0120, -75.0100), east = b.vertex(45.0120, -74.9880);
      b
        ..edge(2, east, cls: RoadClass.motorwayLink, modes: ModeBits.car)
        ..edge(west, east, cls: RoadClass.motorway, modes: ModeBits.car, name: 'Highway 402');
      final plan = routerFor(b).plan(sw, const LatLng(45.0122, -74.9880), TravelMode.car);
      expect(plan.points.last.latitude, closeTo(45.010, 1e-6), reason: 'on North St, not the 402');
    });

    test('where nothing connects, it still says so', () {
      final b = town();
      final far = b.vertex(45.10, -74.90), further = b.vertex(45.11, -74.90);
      b.edge(far, further);
      expect(
        () => routerFor(b).plan(sw, const LatLng(45.10, -74.90), TravelMode.car),
        throwsA(isA<NoRouteException>()),
      );
    });
  });

  group('ends along a street', () {
    // Half way along South St, 20 m to the side; and three quarters along.
    const half = LatLng(45.0002, -74.993), most = LatLng(45.0002, -74.9895);

    test('a trip starts and ends beside the house, not at the corner', () {
      final plan = routerFor(town()).plan(half, ne, TravelMode.walk);
      expect(plan.points[1].longitude, closeTo(-74.993, 1e-6));
      expect(plan.meters, closeTo(22 + 550 + 1113, 20));
      expect(plan.steps.map((s) => s.instruction).first, 'Head east on South St');
      final back = routerFor(town()).plan(ne, half, TravelMode.car);
      expect(back.points[back.points.length - 2].longitude, closeTo(-74.993, 1e-6));
      expect(back.meters, closeTo(22 + 550 + 1113, 20));
    });

    test('both on one street: along it, either way', () {
      for (final (from, to, way) in [(half, most, 'east'), (most, half, 'west')]) {
        final plan = routerFor(town()).plan(from, to, TravelMode.car);
        expect(plan.meters, closeTo(275 + 44, 10));
        expect(plan.steps.first.instruction, 'Head $way on South St');
        expect(plan.steps, hasLength(2));
      }
    });

    test('against a one-way street it goes around', () {
      // East Ave is southbound only.
      final router = routerFor(town(eastOneway: EdgeFlags.carOneway));
      const north = LatLng(45.008, -74.986), south = LatLng(45.002, -74.986);
      expect(router.plan(north, south, TravelMode.car).meters, closeTo(668, 10));
      final around = router.plan(south, north, TravelMode.car);
      expect(around.meters, greaterThan(3500));
      expect(around.points, contains(nw));
      expect(router.plan(south, north, TravelMode.walk).meters, closeTo(668, 10));
    });

    test('a street with bends is followed from any of them', () {
      // The bend of West Ave itself, and just beyond it.
      for (final bend in const [LatLng(45.005, -75.002), LatLng(45.0051, -75.002)]) {
        final plan = routerFor(town()).plan(bend, nw, TravelMode.walk);
        expect(plan.steps.first.instruction, 'Head north on West Ave');
        expect(plan.meters, closeTo(578, 15));
      }
    });

    test('a fire at one end of the street is no reason not to leave by the other', () {
      final plan = routerFor(town()).plan(most, ne, TravelMode.walk, avoid: const [Avoid(sw, 200, core: true)]);
      expect(plan.throughHazard, isFalse);
      expect(plan.meters, closeTo(275 + 1113 + 22, 20));
      // Towards the fire is another matter.
      final into = routerFor(town()).plan(ne, sw, TravelMode.walk, avoid: const [Avoid(sw, 200, core: true)]);
      expect(into.throughHazard, isTrue);
    });
  });

  test('walks to one place are as long as the routes to it', () {
    final router = routerFor(town());
    const door = LatLng(45.0002, -74.993), lots = [ne, nw, LatLng(45.0002, -74.9895), LatLng(45.005, -75.0021)];
    final walks = router.walksTo(door, lots, within: 3000);
    for (final (i, lot) in lots.indexed) {
      expect(walks[i], closeTo(router.plan(lot, door, TravelMode.walk).meters, 1), reason: '$lot');
    }
    expect(router.walksTo(door, lots, within: 400).map((walk) => walk != null), [false, false, true, false]);
    expect(router.walksTo(const LatLng(50, 0), lots, within: 3000), everyElement(isNull));
  });

  group('single-mode routes', () {
    test('takes the shorter way round, with readable steps', () {
      final plan = routerFor(town()).plan(sw, ne, TravelMode.walk);
      expect(plan.steps.map((s) => s.instruction), [
        'Head east on South St',
        'Turn left onto East Ave',
        'Arrive at your destination',
      ]);
      expect(plan.meters, closeTo(2210, 30));
      // Walking 2.2 km takes about 27 minutes.
      expect(plan.duration.inMinutes, inInclusiveRange(25, 30));
    });

    test('cars obey one-way streets; people on foot do not', () {
      final router = routerFor(town(eastOneway: EdgeFlags.carOneway));
      final drive = router.plan(sw, ne, TravelMode.car);
      expect(drive.steps.first.instruction, 'Head north on West Ave');
      expect(drive.steps[1].instruction, 'Turn right onto North St');

      final walk = router.plan(sw, ne, TravelMode.walk);
      expect(walk.steps.first.instruction, 'Head east on South St');
    });

    test('a motorway is for cars only', () {
      final b = town();
      b.edge(0, 2, modes: ModeBits.car, cls: RoadClass.motorway, name: 'Highway 402');
      final router = routerFor(b);
      expect(router.plan(sw, ne, TravelMode.car).steps.first.instruction, contains('Highway 402'));
      expect(router.plan(sw, ne, TravelMode.bike).steps.first.instruction, isNot(contains('Highway 402')));
    });

    test('a start far from any road is reported, not guessed', () {
      expect(
        () => routerFor(town()).plan(const LatLng(46, -75), ne, TravelMode.walk),
        throwsA(isA<NoRouteException>().having((e) => e.message, 'message', contains('start'))),
      );
    });
  });

  group('hazards', () {
    test('routes around what lies half way down a street, with no corner near', () {
      const tree = Avoid(LatLng(45.005, -74.986), 40, source: 'tree');
      final router = routerFor(town());
      final plan = router.plan(sw, ne, TravelMode.walk, avoid: const [tree]);
      expect(plan.points.any((p) => p.longitude < -75.001), isTrue, reason: 'by West Ave');
      expect(plan.through, isEmpty);
      // From just past it, it is behind you: the same street is blocked, and
      // the way on is not through anything.
      final past = router.plan(const LatLng(45.007, -74.986), ne, TravelMode.walk, avoid: const [tree]);
      expect(past.throughHazard, isFalse);
      expect(past.meters, lessThan(400));
    });

    test('keeps clear of every one of many hazards, wherever on a street they are', () {
      final b = PackBuilder(), random = Random(7);
      const side = 12, step = 0.004;
      LatLng at(int row, int column) => LatLng(45 + row * step, -75 + column * step);
      final v = [
        for (var row = 0; row < side; row++)
          for (var column = 0; column < side; column++) b.vertex(at(row, column).latitude, at(row, column).longitude),
      ];
      for (var row = 0; row < side; row++) {
        for (var column = 0; column < side; column++) {
          if (column + 1 < side) b.edge(v[row * side + column], v[row * side + column + 1]);
          if (row + 1 < side) b.edge(v[row * side + column], v[(row + 1) * side + column]);
        }
      }
      final router = routerFor(b);
      var clear = 0;
      for (var n = 0; n < 40; n++) {
        final avoid = [
          for (var i = 0; i < 25; i++)
            Avoid(
              LatLng(45 + random.nextDouble() * side * step, -75 + random.nextDouble() * side * step),
              30 + random.nextDouble() * 120,
              source: i,
            ),
        ];
        final plan = router.plan(at(0, 0), at(side - 1, side - 1), TravelMode.walk, avoid: avoid);
        final close = {
          for (final a in avoid)
            if (metersFromLine(plan.points, a.center) < a.radiusMeters - 1) a.source,
        };
        expect(plan.through.containsAll(close), isTrue, reason: 'what it goes through, it says');
        if (plan.throughHazard) continue;
        expect(close, isEmpty);
        clear++;
      }
      expect(clear, greaterThan(10));
    });

    test('routes around an area to avoid', () {
      final plan = routerFor(town()).plan(sw, ne, TravelMode.walk, avoid: [Avoid(se, 150)]);
      expect(plan.steps.first.instruction, 'Head north on West Ave');
      expect(plan.avoided, 1);
      expect(plan.throughHazard, isFalse);
    });
    test('a fire on the other side of the country is not something it keeps clear of', () {
      final plan = routerFor(town()).plan(sw, ne, TravelMode.walk, avoid: const [Avoid(LatLng(60, -120), 30000)]);
      expect(plan.avoided, 0);
      expect(plan.throughHazard, isFalse);
    });


    test('when nothing avoids it, still routes, but says so', () {
      // Both ways into NE pass through this circle.
      final plan = routerFor(town()).plan(sw, ne, TravelMode.walk, avoid: [Avoid(ne, 150)]);
      expect(plan.throughHazard, isTrue);
      expect(plan.meters, greaterThan(2000));
    });

    test('starting inside one, it leaves by the way with least of it', () {
      // The start is in the cloud whichever way it goes, and the cloud lies
      // along South St, the way it would go with nothing about.
      final cloud = [
        for (var i = 0; i <= 4; i++)
          Avoid(LatLng(sw.latitude, sw.longitude + (se.longitude - sw.longitude) * i / 4), 200, source: 'smoke'),
      ];
      final plan = routerFor(town()).plan(sw, ne, TravelMode.walk, avoid: [...cloud, const Avoid(LatLng(45.02, -75), 50)]);
      expect(plan.throughHazard, isTrue);
      expect(plan.steps.first.instruction, 'Head north on West Ave');
      expect(plan.through, {'smoke'});
      expect(plan.avoided, 1, reason: 'the other one is kept clear of');
    });

    test('and rather a long way through the smoke than past the fire', () {
      final plan = routerFor(town()).plan(sw, ne, TravelMode.walk, avoid: [
        Avoid(sw, 5000, source: 'smoke'),
        Avoid(se, 150, source: 'fire', core: true),
      ]);
      expect(plan.steps.first.instruction, 'Head north on West Ave');
      expect(plan.through, {'smoke'});
    });
  });

  group('train', () {
    PackBuilder railTown() {
      final b = town();
      // A rail line north to a second station 11 km away, with a street there.
      final r1 = b.vertex(45.0004, -75.0004), r2 = b.vertex(45.1000, -75.0004);
      b.edge(r1, r2, modes: ModeBits.rail, cls: RoadClass.rail, name: 'Northern Line');
      final o1 = b.vertex(45.1000, -75.000), o2 = b.vertex(45.1010, -75.000);
      b
        ..edge(o1, o2, name: 'Station Rd')
        ..station('Alpha', 45.0003, -75.0003)
        ..station('Omega', 45.1001, -75.0003);
      return b;
    }

    test('walks to a station, rides, and walks on', () {
      final plan = routerFor(railTown()).plan(sw, const LatLng(45.1010, -75.000), TravelMode.train);
      expect(plan.legs.map((l) => l.kind), [LegKind.walk, LegKind.rail, LegKind.walk]);
      final ride = plan.legs[1];
      expect(ride.steps.first.instruction, 'Board at Alpha');
      expect(ride.steps.last.instruction, 'Get off at Omega');
      expect(ride.meters, closeTo(11070, 100));
      // 11 km at 60 km/h is 11 minutes, plus the wait on the platform.
      expect(ride.duration.inMinutes, inInclusiveRange(18, 21));
    });

    test('changes line when two lines share no track', () {
      final b = town();
      // Line A runs north to Junction A; Line B leaves from Junction B,
      // 150 m east, the way Ottawa's O-Train lines meet at Bayview.
      final a1 = b.vertex(45.0004, -75.0004), a2 = b.vertex(45.0500, -75.0004);
      final b1 = b.vertex(45.0500, -74.9985), b2 = b.vertex(45.1000, -74.9985);
      b
        ..edge(a1, a2, modes: ModeBits.rail, cls: RoadClass.rail)
        ..edge(b1, b2, modes: ModeBits.rail, cls: RoadClass.rail);
      // Streets at the change and at the destination.
      final m1 = b.vertex(45.0501, -75.0002), m2 = b.vertex(45.0501, -74.9987);
      final d1 = b.vertex(45.1001, -74.9983), d2 = b.vertex(45.1010, -74.9983);
      b
        ..edge(m1, m2, name: 'Transfer Walk')
        ..edge(d1, d2, name: 'Last St')
        ..station('Alpha', 45.0003, -75.0003)
        ..station('Junction A', 45.0501, -75.0003)
        ..station('Junction B', 45.0501, -74.9986)
        ..station('Omega', 45.1001, -74.9986);

      final plan = routerFor(b).plan(sw, const LatLng(45.1010, -74.9983), TravelMode.train);
      expect(plan.legs.map((l) => l.kind), [LegKind.walk, LegKind.rail, LegKind.walk, LegKind.rail, LegKind.walk]);
      expect(plan.legs[1].steps.last.instruction, 'Get off at Junction A');
      expect(plan.legs[3].steps.first.instruction, 'Board at Junction B');
    });

    test('changes lines inside one station that serves both', () {
      final b = town();
      // Two lines meet at Hub without sharing track (like Bayview): the
      // station sits between them, within reach of both.
      final a1 = b.vertex(45.0004, -75.0004), a2 = b.vertex(45.0500, -75.0010);
      final b1 = b.vertex(45.0500, -74.9990), b2 = b.vertex(45.1000, -74.9990);
      final d1 = b.vertex(45.1001, -74.9987), d2 = b.vertex(45.1010, -74.9987);
      b
        ..edge(a1, a2, modes: ModeBits.rail, cls: RoadClass.rail)
        ..edge(b1, b2, modes: ModeBits.rail, cls: RoadClass.rail)
        ..edge(d1, d2, name: 'Last St')
        ..station('Alpha', 45.0003, -75.0003)
        ..station('Hub', 45.0500, -75.0000)
        ..station('Omega', 45.1001, -74.9990);

      final plan = routerFor(b).plan(sw, const LatLng(45.1010, -74.9987), TravelMode.train);
      expect(plan.legs.where((l) => l.kind == LegKind.rail), hasLength(2));
      expect(plan.steps.map((s) => s.instruction), contains('Change trains at Hub'));
    });

    test('changes as many times as it takes', () {
      final b = town();
      // Four lines, each ending 230 m from where the next one starts.
      for (var line = 0; line < 4; line++) {
        final x = -75.0004 + line * 0.003, south = 45.0004 + line * 0.05;
        b
          ..edge(b.vertex(south, x), b.vertex(south + 0.05, x), modes: ModeBits.rail, cls: RoadClass.rail)
          ..station('Start $line', south, x)
          ..station('End $line', south + 0.05, x)
          // The street from its end to the next line's start.
          ..edge(b.vertex(south + 0.0501, x), b.vertex(south + 0.0501, x + 0.003), name: 'Change $line');
      }
      final plan = routerFor(b).plan(sw, const LatLng(45.2005, -74.9914), TravelMode.train);
      expect(plan.legs.where((l) => l.kind == LegKind.rail), hasLength(4));
      expect(plan.legs[1].steps.first.instruction, 'Board at Start 0');
    });

    test('a map without stations says so', () {
      expect(
        () => routerFor(town()).plan(sw, ne, TravelMode.train),
        throwsA(isA<NoRouteException>().having((e) => e.message, 'message', contains('no train stations'))),
      );
    });
  });

  // Cross-checks the Python writer against this decoder on real data, when
  // a routing pack has been built locally (regions/ is not in git).
  final sarnia = File('regions/sarnia.routing.bin');
  test('real Sarnia pack: decodes and routes across town', () {
    final router = Router(RoutingGraph.decode(sarnia.readAsBytesSync()));
    // Downtown Sarnia to Lambton College, about 4.6 km apart.
    const downtown = LatLng(42.9745, -82.4066), college = LatLng(42.9923, -82.3550);
    for (final mode in [TravelMode.walk, TravelMode.bike, TravelMode.car]) {
      final plan = router.plan(downtown, college, mode);
      expect(plan.meters, inInclusiveRange(4500, 9000), reason: mode.name);
      expect(plan.steps.length, greaterThan(2), reason: mode.name);
    }
  }, skip: sarnia.existsSync() ? false : 'run tool/build_routing.py sarnia first');

  final ottawa = File('regions/ottawa.routing.bin');
  test('real Ottawa pack: the train goes by O-Train between two stations', () {
    final router = Router(RoutingGraph.decode(ottawa.readAsBytesSync()));
    expect(router.graph.stations, isNotEmpty);
    // Tunney's Pasture to Blair, the two ends of Line 1 (about 12 km).
    const tunneys = LatLng(45.4036, -75.7352), blair = LatLng(45.4310, -75.6086);
    final plan = router.plan(tunneys, blair, TravelMode.train);
    expect(plan.legs.map((l) => l.kind), [LegKind.walk, LegKind.rail, LegKind.walk]);
    expect(plan.legs[1].meters, greaterThan(8000));
  }, skip: ottawa.existsSync() ? false : 'run tool/build_routing.py ottawa first');

  test('real Ottawa pack: Line 1 to Line 2 changes trains at Bayview', () {
    final router = Router(RoutingGraph.decode(ottawa.readAsBytesSync()));
    // Blair (east end of Line 1) to Greenboro (Line 2): the lines share no
    // track and meet only at Bayview, one station with two platforms.
    const blair = LatLng(45.4310, -75.6086), greenboro = LatLng(45.3600, -75.6593);
    final plan = router.plan(blair, greenboro, TravelMode.train);
    expect(plan.legs.where((l) => l.kind == LegKind.rail), hasLength(2));
    expect(plan.steps.map((s) => s.instruction), contains('Change trains at Bayview'));
  }, skip: ottawa.existsSync() ? false : 'run tool/build_routing.py ottawa first');
}

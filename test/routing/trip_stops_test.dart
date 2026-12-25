import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/routing/directions.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/trip_stops.dart';
import 'package:latlong2/latlong.dart';

import 'router_test.dart' show ne, nw, routerFor, se, sw, town;

void main() {
  const shop = TripStop(se, 'Shop'), sam = TripStop(ne, "Sam's"), home = TripStop(nw, 'Home');

  group('the quickest order', () {
    const no = double.infinity;

    test('calls where it is quickest, and still ends at the end', () {
      // From the start: 10 to a, 1 to b. Then b to a 1, a to the end 1.
      final best = quickestOrder([
        [10, 1, 50],
        [no, 9, 1],
        [1, no, 30],
        [no, no, no],
      ])!;
      expect(best.order, [1, 0, 2]);
      expect(best.seconds, 3);
    });

    test('may end anywhere when that is asked for', () {
      final seconds = [
        [9.0, 1.0],
        [no, 9.0],
        [1.0, no],
      ];
      expect(quickestOrder(seconds)!.order, [0, 1]);
      expect(quickestOrder(seconds, keepLast: false)!.order, [1, 0]);
    });

    test('is none when a place cannot be reached', () {
      expect(quickestOrder([[1, no], [no, no], [no, no]]), isNull);
    });

    test('agrees with trying every order', () {
      // Something uneven, the same on every run.
      final seconds = [for (var i = 0; i < 7; i++) [for (var j = 0; j < 6; j++) ((i * 37 + j * 53 + i * j * 17) % 41 + 1).toDouble()]];
      double cost(List<int> order) {
        var sum = seconds[0][order.first];
        for (var k = 0; k + 1 < order.length; k++) {
          sum += seconds[order[k] + 1][order[k + 1]];
        }
        return sum;
      }

      Iterable<List<int>> orders(List<int> left) sync* {
        if (left.isEmpty) yield const [];
        for (final first in left) {
          for (final rest in orders([...left]..remove(first))) {
            yield [first, ...rest];
          }
        }
      }

      final least = orders([0, 1, 2, 3, 4, 5]).map(cost).reduce((a, b) => a < b ? a : b);
      final best = quickestOrder(seconds, keepLast: false)!;
      expect(best.seconds, least);
      expect(cost(best.order), least);
    });
  });

  test('a new stop goes where it is the least out of the way', () {
    expect(smallestDetour(se, sw, [sam, home]), 0);
    expect(smallestDetour(ne, sw, [shop, home]), 1);
    // Beyond the end: still before it.
    expect(smallestDetour(nw, sw, [shop, sam]), lessThan(2));
  });

  group('directions with stops', () {
    late Directions d;
    var reads = 0;

    setUp(() async {
      reads = 0;
      d = Directions(
        loadPack: (_) async {
          reads++;
          return town().build();
        },
        mapCenter: () => sw,
        locate: () async => sw,
      );
      await d.open(to: nw, label: 'Home', regionId: 'town', avoid: const [], by: TravelMode.car);
    });

    test('it goes by them, and says which ones', () async {
      final direct = d.plan!;
      await d.addStop(sam);
      await d.addStop(shop);
      expect(d.places, [shop, sam, home]);
      expect(d.plan!.stops.map((s) => s.label), ['Shop', "Sam's"]);
      expect(d.plan!.placeOf(d.plan!.stops.first), se);
      expect(d.plan!.meters, greaterThan(direct.meters));
      final said = [for (final leg in d.plan!.legs) for (final s in leg.steps) s.instruction];
      expect(said.where((s) => s.startsWith('Stop at')), ['Stop at Shop', "Stop at Sam's"]);
      expect(said.where((s) => s.startsWith('Arrive')), hasLength(1));
      expect(reads, 1);
    });

    test('any place can be moved, the end too', () async {
      await d.addStop(shop);
      await d.setPlaces([home, shop]);
      expect(d.destinationLabel, 'Shop');
      expect(d.destination, se);
      expect(d.stops, [home]);
      expect(d.plan!.points.last, se);
    });

    test('one can be taken out, and without its end it stops at the last one left', () async {
      await d.addStop(shop);
      await d.removePlace(1);
      expect(d.places, [shop]);
      await d.removePlace(0);
      expect(d.isOpen, isFalse);
    });

    test('the quickest order is found, and how much it saves', () async {
      await d.setPlaces([sam, shop, home]);
      final before = d.plan!.duration;
      await d.findQuickestOrder();
      expect(d.places, [shop, sam, home]);
      expect(d.saved, before - d.plan!.duration);
      expect(d.busy, isFalse);
      await d.findQuickestOrder();
      expect(d.saved, Duration.zero, reason: 'already the quickest');
      expect(d.places, [shop, sam, home]);
    });

    test('a stop nothing leads to is named', () async {
      const island = TripStop(LatLng(45.2, -75), 'The island');
      await d.setPlaces([island, home]);
      expect(d.plan, isNull);
      expect(d.error, startsWith('The island: '));
    });

    test('a new place starts without the old stops', () async {
      await d.addStop(shop);
      await d.open(to: ne, label: 'Elsewhere', regionId: 'town', avoid: const [], by: TravelMode.car);
      expect(d.stops, isEmpty);
      expect(d.plan!.stops, isEmpty);
    });

    test('a new way from the road goes by the stops that are left', () async {
      await d.setPlaces([shop, sam, home]);
      d.visited(1);
      final again = d.rerouteFrom(se)!;
      expect(again.stops.map((s) => s.label), ["Sam's"]);
      expect(again.points.first, se);
      expect(again.points.last, nw);
    });
  });

  group('guidance', () {
    // Out to the shop and back the same way, then up to Home.
    final router = routerFor(town());
    final plan = joinParts([router.plan(sw, se, TravelMode.car), router.plan(se, nw, TravelMode.car)], ['Shop']);

    test('counts a stop when it is reached, and not before', () {
      final track = RouteTrack(plan), tracker = NavTracker(track);
      expect(track.stops.single.label, 'Shop');
      expect(tracker.update(const LatLng(45, -74.995)).stopsDone, 0);
      expect(tracker.update(const LatLng(45, -74.988)).stopsDone, 0);
      expect(tracker.update(se).stopsDone, 1);
    });

    test('does not take the way back for the way there', () {
      // The same street, there and back.
      final out = joinParts([router.plan(sw, se, TravelMode.walk), router.plan(se, sw, TravelMode.walk)], ['Shop']);
      final track = RouteTrack(out), tracker = NavTracker(track);
      final half = tracker.update(const LatLng(45, -74.993));
      expect(half.alongMeters, lessThan(track.length / 2));
      expect(half.state, NavState.guiding);
      tracker.update(se);
      final back = tracker.update(const LatLng(45, -74.993));
      expect(back.alongMeters, greaterThan(track.length / 2));
      expect(tracker.update(sw).state, NavState.arrived);
    });
  });
}

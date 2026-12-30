import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/effects/danger_zone.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/routing/directions.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:holdfast/routing/trip_stops.dart';
import 'package:latlong2/latlong.dart';

import 'router_test.dart' show ne, nw, se, sw, town;

void main() {
  group('parking', () {
    Poi lot(String name, double lat, double lon) =>
        Poi(id: name, category: PoiCategory.parking, name: name, latitude: lat, longitude: lon);
    // On South St, one 180 m from the south-east corner and one 60 m.
    final far = lot('Far', 45.0, -74.9883), close = lot('Close', 45.0, -74.98676);

    Future<Directions> drive({List<Poi>? lots, List<Avoid> avoid = const [], bool parksFirst = false}) async {
      final d = Directions(
        loadPack: (_) async => town().build(),
        mapCenter: () => sw,
        locate: () async => sw,
        parkingNear: (_) => lots ?? [far, close],
        parksFirst: (_) => parksFirst,
      );
      await d.open(to: se, label: 'The shop', regionId: 'town', avoid: avoid, by: TravelMode.car);
      return d;
    }

    test('a drive offers the shortest walk first, and nobody else is offered any', () async {
      final d = await drive();
      expect(d.parking.map((p) => p.lot.name), ['Close', 'Far']);
      expect(d.parking.first.walkMeters, closeTo(60, 10));
      d.setMode(TravelMode.walk);
      expect(d.parking, isEmpty);
    });

    test('a shop with parking at its door still offers all of it', () async {
      // 12 m away: not the place itself, as it is when the way leads to a lot.
      expect((await drive(lots: [lot('Theirs', 45.0, -74.98615), far])).parking, hasLength(2));
      expect((await drive(lots: [lot('Itself', se.latitude, se.longitude), far])).parking, isEmpty);
    });

    test('it leads there, then on foot to the door', () async {
      final d = await drive();
      d.park(d.parking.last);
      expect(d.plan!.points.last.longitude, closeTo(-74.9883, 1e-4));
      expect(d.destinationLabel, 'Parking for The shop');
      expect(d.doorLabel, 'The shop');
      final walk = d.walkFromParking(d.plan!.points.last)!;
      expect(walk.mode, TravelMode.walk);
      expect(walk.points.last, se);
      expect(d.destinationLabel, 'The shop');
      expect(d.parkedAt, isNull);
    });

    test('the closest can be picked first, and changed', () async {
      final d = await drive(parksFirst: true);
      expect(d.parkedAt!.lot.name, 'Close');
      expect(d.doorLabel, 'The shop');
      expect(d.plan!.points.last.longitude, closeTo(-74.98676, 1e-4));
      expect(d.parking, hasLength(2));
      expect(d.busy, isFalse);
      // To the door after all, and it stays that way.
      d.park(null);
      d.updateAvoid([Avoid(const LatLng(45.2, -74.9), 10)]);
      expect(d.parkedAt, isNull);
      expect(d.destination, se);
      await d.addStop(const TripStop(ne, 'A friend'));
      expect(d.parkedAt, isNull);
      // The next place is a new question, and nobody parks a pair of shoes.
      await d.open(to: se, label: 'Home', regionId: 'town', avoid: const [], by: TravelMode.car);
      expect(d.destinationLabel, 'Parking for Home');
      d.setMode(TravelMode.walk);
      expect(d.destinationLabel, 'Home');
      // On the road it isn't sprung on you.
      d.setMode(TravelMode.walk);
      await d.open(to: se, label: 'Home', regionId: 'town', avoid: const [], by: TravelMode.walk);
      d.rerouteFrom(sw);
      d.setMode(TravelMode.car);
      expect(d.parkedAt, isNull);
      expect((await drive(parksFirst: true, lots: [])).destination, se);
    });

    test('it can be undone, also by going another way', () async {
      final d = await drive();
      d.park(d.parking.first);
      d.park(null);
      expect(d.destination, se);
      expect(d.parking, hasLength(2), reason: 'still there to choose from');
      d.park(d.parking.first);
      d.setMode(TravelMode.bike);
      expect(d.destination, se, reason: 'a bike goes to the door');
      expect(d.destinationLabel, 'The shop');
    });

    test('not one in a danger area, too far off, or the place itself', () async {
      final d = await drive(lots: [close, far, lot('Across town', 45.0, -75.0063)], avoid: [Avoid(const LatLng(45.0, -74.98676), 40)]);
      expect(d.parking.map((p) => p.lot.name), ['Far']);
      expect((await drive(lots: [lot('Shop lot', se.latitude, se.longitude), far])).parking, isEmpty);
    });

    test('and none is left over for the next place', () async {
      final d = await drive();
      d.park(d.parking.first);
      await d.open(to: ne, label: 'Elsewhere', regionId: 'town', avoid: const [], by: TravelMode.walk);
      expect(d.parkedAt, isNull);
      expect(d.destinationLabel, 'Elsewhere');
      expect(d.doorLabel, 'Elsewhere');
    });
  });

  test('an older cloud is avoided further out: it has had longer to travel', () {
    final now = DateTime.utc(2026, 12, 22, 13);
    double reach(Duration age) {
      final fire = Hazard(
        id: 'f',
        type: HazardType.fire,
        severity: HazardSeverity.high,
        latitude: 45.42,
        longitude: -75.69,
        reportedBy: 'a',
        reportedAt: now.subtract(age),
        details: hazardDetails(wind: const Wind(fromDegrees: 270, speedKmh: 5)),
      );
      const distance = Distance();
      return avoidAreas([fire], now: now)
          .map((a) => distance(const LatLng(45.42, -75.69), a.center))
          .reduce((a, b) => a > b ? a : b);
    }

    expect(reach(Duration.zero), closeTo(15000, 3500));
    expect(reach(const Duration(hours: 2)), closeTo(25000, 5500));
    expect(reach(const Duration(days: 2)), lessThanOrEqualTo(30000), reason: 'no further than the last band drawn');
  });

  test('leadsOut: from inside a hazard area to clear ground, and only that', () {
    const spill = Avoid(LatLng(45.42, -75.69), 500);
    const inside = LatLng(45.421, -75.69), alsoInside = LatLng(45.419, -75.69), clear = LatLng(45.44, -75.69);
    expect(leadsOut(inside, clear, const [spill]), isTrue);
    expect(leadsOut(inside, alsoInside, const [spill]), isFalse);
    expect(leadsOut(clear, inside, const [spill]), isFalse);
    expect(leadsOut(inside, clear, const [spill, Avoid(clear, 100)]), isFalse, reason: 'out of one, into another');
  });

  test('plans from the device location when it has one', () async {
    final d = Directions(loadPack: (_) async => town().build(), mapCenter: () => ne, locate: () async => sw);
    await d.open(to: ne, label: 'NE corner', regionId: 'town', avoid: const []);
    expect(d.fromMyLocation, isTrue);
    expect(d.plan, isNotNull);
    expect(d.plan!.steps.first.instruction, 'Head east on South St');
  });

  test('falls back to the map centre without a location', () async {
    final d = Directions(loadPack: (_) async => town().build(), mapCenter: () => se, locate: () async => null);
    await d.open(to: ne, label: 'NE corner', regionId: 'town', avoid: const []);
    expect(d.fromMyLocation, isFalse);
    expect(d.origin, se);
    expect(d.plan!.steps.first.instruction, 'Head north on East Ave');
  });

  group('swapping the ends', () {
    late LatLng? here;
    // Down East Ave cars may go, and not up it.
    Future<Directions> trip({TravelMode by = TravelMode.car, bool parksFirst = false}) async {
      here = se;
      final d = Directions(
        loadPack: (_) async => town(eastOneway: EdgeFlags.carOneway).build(),
        mapCenter: () => sw,
        locate: () async => here,
        parkingNear: (at) => [
          Poi(id: 'lot', category: PoiCategory.parking, name: 'Lot', latitude: 45.0, longitude: -74.9883),
        ],
        parksFirst: (_) => parksFirst,
      );
      await d.open(to: ne, label: 'The mill', regionId: 'town', avoid: const [], by: by);
      return d;
    }

    test('the way back is a way of its own, and the first comes back', () async {
      final d = await trip();
      final there = d.plan!.meters;
      expect(there, greaterThan(3000), reason: 'round the block, for the one-way street');
      await d.swapEnds();
      expect((d.start!.label, d.destinationLabel), ('The mill', 'My location'));
      expect(d.plan!.meters, closeTo(1112, 20));
      expect(d.plan!.points.first.latitude, closeTo(ne.latitude, 1e-5));
      expect(d.plan!.points.last.latitude, closeTo(se.latitude, 1e-5));
      expect(d.fromMyLocation, isFalse);

      here = null; // Lost for a moment: from where you were, then.
      await d.swapEnds();
      expect((d.start, d.destinationLabel, d.fromMyLocation), (null, 'The mill', true));
      expect(d.plan!.meters, there);
    });

    test('you can set off once you are there', () async {
      final d = await trip();
      expect(d.startsAt(null), isTrue);
      await d.swapEnds();
      expect(d.startsAt(null), isFalse);
      expect(d.startsAt(se), isFalse);
      expect(d.startsAt(const Distance().offset(ne, 120, 270)), isTrue);
      here = ne;
      await d.useMyLocation(true);
      expect((d.start, d.fromMyLocation), (null, true));
      expect(d.destinationLabel, 'Where you set out', reason: 'it is not your location any more');
      expect(d.plan!.meters, closeTo(1112, 20));
    });

    test('stops are called at the other way round', () async {
      final d = await trip(by: TravelMode.walk);
      await d.setPlaces([const TripStop(sw, 'One'), const TripStop(nw, 'Two'), const TripStop(ne, 'The mill')]);
      await d.swapEnds();
      expect([for (final p in d.places) p.label], ['Two', 'One', 'My location']);
      await d.swapEnds();
      expect([for (final p in d.places) p.label], ['One', 'Two', 'The mill']);
    });

    test('with parking picked it starts at the place itself, and home needs none', () async {
      final d = await trip(parksFirst: true);
      expect(d.parkedAt, isNotNull);
      await d.swapEnds();
      expect((d.start!.at, d.start!.label), (ne, 'The mill'));
      expect((d.parkedAt, d.destination), (null, se));
      expect(d.parking, isNotEmpty, reason: 'offered, not chosen');
      await d.swapEnds();
      expect((d.door, d.parkedAt?.lot.id), (ne, 'lot'));
    });

    test('swapped back, it goes where you had chosen to park, or to the door', () async {
      final lot = (await trip(parksFirst: true)).parking.first;
      final d = await trip();
      d.park(lot);
      await d.swapEnds();
      await d.swapEnds();
      expect((d.parkedAt?.lot.id, d.door), ('lot', ne));
      expect(d.parking, isNotEmpty);

      final door = await trip(parksFirst: true);
      door.park(null);
      await door.swapEnds();
      await door.swapEnds();
      expect((door.parkedAt, door.destination), (null, ne));
    });

    test('without a position it says why you can\'t go', () async {
      final d = await trip();
      await d.swapEnds();
      here = null;
      await d.useMyLocation(true);
      expect(d.notice, 'This device isn\'t sharing a location, and Go needs one.');
      expect(d.start!.label, 'The mill');
    });

    test('with another destination since, the two of them swap', () async {
      final d = await trip(by: TravelMode.walk);
      await d.swapEnds();
      await d.setPlaces([const TripStop(sw, 'The dam')]);
      await d.swapEnds();
      expect((d.start!.label, d.destinationLabel, d.fromMyLocation), ('The dam', 'The mill', false));
    });

    test('from the map centre, and never into the next trip', () async {
      final d = await trip();
      await d.useMyLocation(false);
      await d.swapEnds();
      expect(d.destinationLabel, 'The map centre');
      await d.swapEnds();
      expect((d.start, d.fromMyLocation, d.origin), (null, false, sw));
      await d.swapEnds();
      await d.open(to: nw, label: 'Else', regionId: 'town', avoid: const []);
      expect((d.start, d.fromMyLocation), (null, true));
      await d.swapEnds();
      d.close();
      expect(d.start, isNull);
    });
  });

  test('switching mode replans, and explains a mode that cannot work here', () async {
    final d = Directions(loadPack: (_) async => town().build(), mapCenter: () => sw, locate: () async => sw);
    await d.open(to: ne, label: 'NE corner', regionId: 'town', avoid: const []);
    d.setMode(TravelMode.train);
    expect(d.plan, isNull);
    expect(d.error, contains('no train stations'));
    d.setMode(TravelMode.car);
    expect(d.plan?.mode, TravelMode.car);
  });

  test('a location outside the map starts from the map view, and says so', () async {
    final d = Directions(
      loadPack: (_) async => town().build(),
      mapCenter: () => sw,
      locate: () async => const LatLng(37.42, -122.08), // the emulator's default: California
    );
    await d.open(to: ne, label: 'NE corner', regionId: 'town', avoid: const []);
    expect(d.fromMyLocation, isFalse);
    expect(d.origin, sw);
    expect(d.notice, contains('outside this map'));
    expect(d.plan, isNotNull);
  });

  test('where you are counts only on this map: way out must not start in another city', () async {
    Future<LatLng?> whereAt(LatLng? position) => Directions(
      loadPack: (_) async => town().build(),
      mapCenter: () => ne,
      locate: () async => position,
    ).whereYouAre('town');
    expect(await whereAt(sw), sw);
    expect(await whereAt(const LatLng(37.42, -122.08)), isNull, reason: 'a real position, but off this map');
    expect(await whereAt(null), isNull);
  });

  test('a map without a routing pack says how to get directions', () async {
    final d = Directions(loadPack: (_) async => null, mapCenter: () => sw, locate: () async => sw);
    await d.open(to: ne, label: 'NE corner', regionId: 'ontario', avoid: const []);
    expect(d.plan, isNull);
    expect(d.error, contains('no streets'));
  });

  test('hazards are avoided at a radius that suits their type', () {
    expect(avoidRadiusMeters(HazardType.flood), greaterThan(avoidRadiusMeters(HazardType.roadBlocked)));
    expect(avoidRadiusMeters(HazardType.contaminatedWater), 0, reason: 'bad water does not block a road');
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/routing/directions.dart';
import 'package:holdfast/routing/old_map.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:holdfast/routing/trip_stops.dart';
import 'package:latlong2/latlong.dart';

import 'pack_builder.dart';

/// A road of so many short blocks, with [flags] on the last of them.
PackBuilder _road(int blocks, {int flags = 0}) {
  final pack = PackBuilder();
  var from = pack.vertex(45, -75);
  for (var i = 1; i <= blocks; i++) {
    final to = pack.vertex(45 + i * 0.0001, -75);
    pack.edge(from, to, name: 'Long Road', flags: i == blocks ? flags : 0);
    from = to;
  }
  return pack;
}

void main() {
  test('only a map made before there were signs is too old for them', () {
    bool signs(int flags) => RoutingGraph.decode(_road(20, flags: flags).build()).hasSigns;
    for (final sign in [EdgeFlags.lightAtEnd, EdgeFlags.stopAtStart, EdgeFlags.railAtStart]) {
      expect(signs(sign), isTrue);
    }
    // One-way streets and miles were there before.
    expect(signs(EdgeFlags.carOneway | EdgeFlags.miles), isFalse);

    expect(OldMap.predatesSigns(DateTime.utc(2026, 12, 24)), isTrue);
    expect(OldMap.predatesSigns(DateTime.utc(2026, 12, 26)), isFalse, reason: 'the place has none');
    expect(OldMap.predatesSigns(null), isFalse, reason: 'nobody knows');
  });

  test('a map from before there were toll roads says so to whoever keeps off them', () {
    expect(OldMap.predatesTolls(DateTime.utc(2026, 12, 30)), isTrue);
    expect(OldMap.predatesTolls(DateTime.utc(2027, 1, 2)), isFalse);
    expect(OldMap.predatesTolls(null), isFalse, reason: 'nobody knows');
    expect(const OldMap(tolls: true, newer: NewerMap.waiting).says(), 'This map is too old to show toll roads.');
    expect(const OldMap(tolls: true, newer: NewerMap.none).says(), isNotNull, reason: 'the bill comes later');
  });

  test('it says what is missing, and why it can not be had now', () {
    String? says(NewerMap newer, {bool parking = false, bool signs = true, bool found = false}) =>
        OldMap(parking: parking, signs: signs, newer: newer).says(parking: !found);
    expect(says(NewerMap.waiting), 'This map is too old to show traffic lights and stop signs.');
    expect(says(NewerMap.unreachable), endsWith('The map server can\'t be reached to update it.'));
    expect(says(NewerMap.offline), endsWith('Turn off offline mode to update it.'));
    expect(says(NewerMap.coming), endsWith('The new one is on its way.'));
    expect(says(NewerMap.waiting, parking: true), contains('parking, traffic lights and stop signs'));
    expect(says(NewerMap.waiting, parking: true, found: true), isNot(contains('parking')));
    expect(says(NewerMap.waiting, signs: false), isNull);
    expect(says(NewerMap.none), isNull, reason: 'the newest map has none either');
    expect(says(NewerMap.none, parking: true, found: true), isNull);
    expect(const OldMap(hotels: true, newer: NewerMap.waiting).says(), 'This map is too old to show hotels.');
  });

  test('a trip that is being set up goes on with the new streets', () async {
    var pack = _road(40);
    final trip = Directions(
      loadPack: (_) async => pack.build(),
      mapCenter: () => const LatLng(45, -75),
      locate: () async => const LatLng(45, -75),
    );
    addTearDown(trip.dispose);
    const shop = LatLng(45.004, -75), stop = LatLng(45.002, -75);
    await trip.open(to: shop, label: 'Shop', regionId: 'town#0', avoid: const [], by: TravelMode.car);
    await trip.setPlaces([const TripStop(stop, 'Stop'), const TripStop(shop, 'Shop')]);
    expect(trip.mapWithoutSigns, 'town#0');
    expect((trip.error, trip.busy), (null, false));
    expect(trip.plan!.legs.expand((l) => l.signs), isEmpty);

    pack = _road(40, flags: EdgeFlags.lightAtEnd);
    await trip.readAgain('town#0');
    expect(trip.mapWithoutSigns, 'town#0', reason: 'it is the same map');
    await trip.readAgain('town#1');
    expect(trip.busy, isFalse);
    expect(trip.error, isNull);
    expect(trip.mapWithoutSigns, isNull);
    expect(trip.stops.single.label, 'Stop');
    expect(trip.plan!.legs.expand((l) => l.signs), hasLength(1));

    trip.close();
    await trip.readAgain('town#2');
    expect(trip.isOpen, isFalse);
    expect(trip.plan, isNull);
  });
}

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/routing/area_streets.dart';
import 'package:holdfast/routing/directions.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:holdfast/routing/trip_streets.dart';
import 'package:latlong2/latlong.dart';

import 'pack_builder.dart';

const _square = '9-454-201';
const _a = LatLng(35.70, 139.30), _b = LatLng(35.70, 139.80), _between = LatLng(35.70, 139.55);

/// A main road between two ends, a track-like side road around its middle,
/// and lanes at the ends and halfway.
Uint8List _pack({bool gap = false}) {
  final p = PackBuilder()..shared = {};
  final a = p.vertex(_a.latitude, _a.longitude), b = p.vertex(_b.latitude, _b.longitude);
  final m1 = p.vertex(35.70, 139.50), m2 = p.vertex(35.70, 139.60);
  p
    ..edge(a, m1, cls: RoadClass.primary, name: 'Main Road')
    ..edge(m2, b, cls: RoadClass.primary, name: 'Main Road')
    ..edge(m1, m2, cls: RoadClass.unclassified, name: 'Side Road', shape: const [LatLng(35.75, 139.55)]);
  if (!gap) {
    final middle = p.vertex(_between.latitude, _between.longitude);
    p
      ..edge(m1, middle, cls: RoadClass.primary, name: 'Main Road')
      ..edge(middle, m2, cls: RoadClass.primary, name: 'Main Road');
  }
  p.edge(m1, p.vertex(35.71, 139.50), name: 'Halfway Lane');
  return p.build();
}

/// Streets from memory, that come when they are told to.
class _Streets extends AreaStreets {
  _Streets(this.pack) : super(const {_square: 'here'});
  final Uint8List pack;
  final asked = <({List<LatLng> ends, bool wide, bool changes})>[];
  Completer<void>? hold;

  @override
  Future<TripStreets> between(List<LatLng> ends, {StreetLimits limits = const StreetLimits()}) async {
    asked.add((ends: ends, wide: limits.sideRoads, changes: limits.changes));
    await hold?.future;
    return TripStreets.join(
      [_square],
      (_) => pack,
      ends,
      limits: StreetLimits(whole: 0, around: 0, sideRoads: limits.sideRoads, changes: limits.changes, detour: limits.detour),
    );
  }
}

void main() {
  late _Streets streets;

  Directions directions({LatLng? me = _a, bool gap = false}) {
    streets = _Streets(_pack(gap: gap));
    final d = Directions(
      loadPack: (_) => fail('an area has no pack of its own'),
      areaStreets: (_) async => streets,
      mapCenter: () => _a,
      locate: () async => me,
    );
    addTearDown(d.dispose);
    return d;
  }

  Future<void> open(Directions d, {LatLng to = _b, List<Avoid> avoid = const [], TravelMode by = TravelMode.car}) =>
      d.open(to: to, label: 'B', regionId: 'area', avoid: avoid, by: by);

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 5));

  test('a trip reads the streets it needs, once', () async {
    final d = directions();
    await open(d);
    expect(d.plan!.steps.first.instruction, 'Head east on Main Road');
    expect(streets.asked, hasLength(1));
    d.setMode(TravelMode.walk);
    expect(d.plan!.mode, TravelMode.walk);
    d.updateAvoid(const []);
    expect(streets.asked, hasLength(1));
  });

  test('a trip by train also needs the streets where it may change', () async {
    final d = directions();
    await open(d);
    d.setMode(TravelMode.train);
    expect(d.busy, isTrue, reason: 'this takes a second or two, and shows');
    await settle();
    expect(d.busy, isFalse);
    expect(streets.asked.map((a) => a.changes), [false, true]);
    d.setMode(TravelMode.car);
    await settle();
    expect(streets.asked, hasLength(2), reason: 'a car can use what is there');
    expect(d.plan!.mode, TravelMode.car);
  });

  test('where a trip can start is known without reading anything', () async {
    expect(await directions().whereYouAre('area'), _a);
    expect(await directions(me: const LatLng(43, -82)).whereYouAre('area'), isNull);
    expect(streets.asked, isEmpty);
  });

  test('no way over main roads: it looks among the side roads', () async {
    final d = directions(gap: true);
    await open(d);
    expect(d.busy, isTrue);
    expect(d.error, isNull, reason: 'not before it has looked');
    await settle();
    expect(streets.asked.map((a) => a.wide), [false, true]);
    expect(d.busy, isFalse);
    expect(d.plan!.steps.map((s) => s.instruction).join(), contains('Side Road'));
  });

  test('a way only through danger: a side road may lead around it', () async {
    final d = directions();
    await open(d, avoid: const [Avoid(_between, 2000)]);
    expect(d.busy, isTrue);
    await settle();
    expect(d.plan!.throughHazard, isFalse);
    expect(d.plan!.steps.map((s) => s.instruction).join(), contains('Side Road'));
  });

  test('when more roads do not help either, it says so and stops looking', () async {
    final d = directions(gap: true);
    // The far end of nothing: no street within reach.
    await open(d, to: const LatLng(35.95, 139.55));
    await settle();
    expect(d.plan, isNull);
    expect(d.busy, isFalse);
    expect(d.error, contains('destination'));
    expect(streets.asked, hasLength(2));
  });

  test('while driving, the streets go along, so a new route is there at once', () async {
    final d = directions();
    await open(d);
    final plan = d.plan;
    d.follow(const LatLng(35.70, 139.301));
    expect(streets.asked, hasLength(1), reason: 'still among the streets it has');

    const here = LatLng(35.7001, 139.50);
    d.follow(here);
    d.follow(here);
    await settle();
    expect(streets.asked.skip(1).map((a) => a.ends.first), [here]);
    expect(d.plan, same(plan), reason: 'reading them changes nothing');
    expect(d.rerouteFrom(here), isNotNull);
    expect(d.origin, here);
  });

  test('it reads them before the edge of what it has, not after', () async {
    final d = directions();
    await open(d);
    // Of the 4 km around the start, 3 are behind.
    const here = LatLng(35.70, 139.333);
    d.follow(here);
    expect(streets.asked, hasLength(2));
    expect(d.rerouteFrom(here), isNotNull, reason: 'what it had still serves meanwhile');
    await settle();
    d.follow(here);
    expect(streets.asked, hasLength(2));
  });

  test('off the route before they are there: it waits, and keeps the route', () async {
    final d = directions();
    await open(d);
    final plan = d.plan;
    streets.hold = Completer();
    const here = LatLng(35.7001, 139.50);
    expect(d.rerouteFrom(here), isNull);
    expect(d.plan, same(plan));
    streets.hold!.complete();
    await settle();
    expect(d.rerouteFrom(here), isNotNull);
  });

  test('after guidance has moved on, a new question reads what it needs again', () async {
    final d = directions();
    await open(d);
    d.follow(const LatLng(35.7001, 139.50));
    await settle();
    d.setMode(TravelMode.bike);
    await settle();
    expect(d.plan!.mode, TravelMode.bike);
    expect(streets.asked.last.ends.first, _a);
  });

  test('closed or asked anew while reading: the last question counts', () async {
    final d = directions();
    streets.hold = Completer();
    final first = open(d);
    await settle();
    final second = open(d, to: _between);
    await settle();
    streets.hold!.complete();
    await Future.wait([first, second]);
    await settle();
    expect(d.plan!.points.last.longitude, closeTo(_between.longitude, 0.01));

    streets.hold = Completer();
    final third = open(d);
    await settle();
    d.close();
    streets.hold!.complete();
    await third;
    expect(d.plan, isNull);
    expect(d.busy, isFalse);
  });

  test('closing lets go of the streets', () async {
    final d = directions();
    await open(d);
    d.close();
    await open(d);
    expect(streets.asked, hasLength(2));
    expect(d.plan, isNotNull);
  });

  test('the car gets the streets around you, with or without a trip', () async {
    final d = directions();
    expect((await d.streets('area', near: _between))!.edgeCount, greaterThan(0));
    expect(streets.asked.single.ends, [_between]);
    await d.streets('area', near: _between);
    expect(streets.asked, hasLength(1));
  });

  test('streets that cannot be read are said to be so', () async {
    final d = Directions(
      loadPack: (_) async => null,
      areaStreets: (_) async => _Broken(),
      mapCenter: () => _a,
      locate: () async => _a,
    );
    await open(d);
    expect(d.busy, isFalse);
    expect(d.error, contains('could not be read'));
  });
}

class _Broken extends AreaStreets {
  _Broken() : super(const {_square: 'here'});
  @override
  Future<TripStreets> between(List<LatLng> ends, {StreetLimits limits = const StreetLimits()}) async =>
      throw const RoutingFormatException('Routing pack is truncated');
}

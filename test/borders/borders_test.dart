import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/borders/border_reader.dart';
import 'package:holdfast/borders/border_side.dart';
import 'package:holdfast/borders/border_watch.dart';
import 'package:holdfast/borders/borders.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/pois/poi_index.dart';
import 'package:holdfast/routing/router.dart';
import 'package:latlong2/latlong.dart';

import '../routing/pack_builder.dart';
import '../routing/router_test.dart' show ne, routerFor, se, sw, town;
import 'border_tiles.dart';

/// Lines joined end to end, closed into a ring.
Borders _ring(List<LatLng> corners) => Borders(
  lines: Float64List.fromList([
    for (final (i, a) in corners.indexed)
      for (final p in [a, corners[(i + 1) % corners.length]]) ...[p.longitude, p.latitude],
  ]),
  disputed: Float64List(0),
);

/// Another country's corner, around the south-east of the test town.
final _corner = _ring(const [
  LatLng(44.99, -74.99),
  LatLng(45.003, -74.99),
  LatLng(45.003, -74.98),
  LatLng(44.99, -74.98),
]);

Poi _water(String id, double lat, double lon) =>
    Poi(id: id, name: id, category: PoiCategory.water, latitude: lat, longitude: lon);

void main() {
  group('sides', () {
    test('an odd number of crossings is another country, an even one is not', () {
      expect(_corner.between(sw, se), isTrue);
      expect(_corner.between(sw, ne), isFalse);
      // Straight through the corner and out on the other side.
      const beyond = LatLng(45.0, -74.97);
      expect(_corner.between(sw, beyond), isFalse);
      expect(_corner.crosses(sw, beyond), isTrue);
      expect(Borders.none.between(sw, se), isFalse);
    });

    test('a line through the corner of a border counts once', () {
      final bent = _ring(const [LatLng(0, 1), LatLng(5, 2), LatLng(0, 9), LatLng(-5, 2)]);
      expect(bent.between(const LatLng(0, 0), const LatLng(0, 4)), isTrue);
      expect(bent.between(const LatLng(5, 0), const LatLng(5, 4)), isFalse);
    });
  });

  group('reading the map', () {
    // Ten steps into a tile: the one before it draws this border as well.
    final edge = -82.96875 + 10 / 4096 * 360 / 256;

    test('a border two tiles draw is counted once', () async {
      for (final margin in [2000.0, 60000.0, 400000.0]) {
        final borders = await bordersAround(BorderTiles(edge), [LatLng(42.9, edge)], margin: margin);
        expect(borders.between(LatLng(42.9, edge - 0.01), LatLng(42.9, edge + 0.01)), isTrue, reason: '$margin m');
        expect(borders.between(LatLng(42.9, edge + 0.01), LatLng(42.905, edge + 0.02)), isFalse);
      }
    });

    test('other lines on the map are no borders', () async {
      final borders = await bordersAround(BorderTiles(edge, kind: 'region'), [LatLng(42.9, edge)], margin: 2000);
      expect(borders.isEmpty, isTrue);
    });

    test('a contested line is one to ask about', () async {
      final borders = await bordersAround(BorderTiles(edge, disputed: true), [LatLng(42.9, edge)], margin: 2000);
      expect(borders.lines, isEmpty);
      expect(borders.between(LatLng(42.9, edge - 0.01), LatLng(42.9, edge + 0.01)), isTrue);
    });

    test('is read once for one area, and a map that can\'t be read has none', () async {
      final map = BorderTiles(edge), watch = BorderWatch(() async => map);
      final at = LatLng(42.9, edge);
      await watch.around(at, 5000);
      final reads = map.reads;
      await watch.around(LatLng(42.91, edge), 4000);
      expect(map.reads, reads);
      map.fails = true;
      expect((await watch.around(const LatLng(10, 10), 5000)).isEmpty, isTrue);
      expect((await BorderWatch(() async => null).around(at, 5000)).isEmpty, isTrue);
    });
  });

  test('places on this side are found however far they are', () async {
    const border = -82.42;
    final places = PoiIndex([
      _water('across', 42.98, border - 0.01),
      _water('across too', 42.99, border - 0.02),
      _water('here', 43.6, border + 0.9),
    ]);
    const me = LatLng(42.98, border + 0.01);
    final sides = await bothSides(
      BorderWatch(() async => BorderTiles(border)),
      me,
      (where) => places.nearest(me.latitude, me.longitude, limit: 2, where: where),
      (hits) => hits.map((hit) => hit.poi),
    );
    expect(sides.anywhere.map((h) => h.poi.id), ['across', 'across too']);
    expect(sides.here.map((h) => h.poi.id), ['here']);
    expect(
      places.nearestPerCategory(me.latitude, me.longitude, where: (p) => !sides.isAcross(p)).single.poi.id,
      'here',
    );
  });

  group('routes', () {
    bool viaCorner(RoutePlan plan) => plan.legs.expand((l) => l.points).any((p) => p == se);

    test('stay on this side, even the longer way round', () {
      final router = routerFor(town());
      expect(viaCorner(router.plan(sw, ne, TravelMode.car)), isTrue);
      final plan = router.plan(sw, ne, TravelMode.car, borders: _corner);
      expect(viaCorner(plan), isFalse);
      expect(plan.crossesBorder, isFalse);
    });

    test('go over when you may, and say so', () {
      final plan = routerFor(town()).plan(sw, ne, TravelMode.car, borders: _corner, mayCross: true);
      expect(viaCorner(plan), isTrue);
      expect(plan.crossesBorder, isTrue);
    });

    test('reach a place in the other country', () {
      expect(routerFor(town()).plan(sw, se, TravelMode.car, borders: _corner).crossesBorder, isTrue);
    });

    test('go over, and say so, when no road stays on this side', () {
      final b = PackBuilder();
      final from = b.vertex(sw.latitude, sw.longitude), corner = b.vertex(se.latitude, se.longitude);
      final to = b.vertex(ne.latitude, ne.longitude);
      b
        ..edge(from, corner, name: 'South St')
        ..edge(corner, to, name: 'East Ave');
      final plan = routerFor(b).plan(sw, ne, TravelMode.car, borders: _corner);
      expect(plan.crossesBorder, isTrue);
    });
  });
}

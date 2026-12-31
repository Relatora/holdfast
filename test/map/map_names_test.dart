import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/map/map_names.dart';
import 'package:holdfast/map/resilient_tile_provider.dart';
import 'package:vector_map_tiles/vector_map_tiles.dart' show ProviderException, TileIdentity;
import 'package:vector_tile/raw/raw_vector_tile.dart' as raw;

const _zoom = 15.0;
final _world = 256 * math.pow(2, _zoom);

/// A name along the line through [points], in pixels from the middle of the world.
MapName _line(String text, List<Offset> points, {NameKind kind = NameKind.street}) => MapName(
  kind,
  text,
  0,
  Float64List.fromList([
    for (final p in points) ...[0.5 + p.dx / _world, 0.5 + p.dy / _world],
  ]),
);

MapName _spot(String text, Offset at, {NameKind kind = NameKind.town, int rank = 0}) =>
    MapName(kind, text, rank, Float64List.fromList([0.5 + at.dx / _world, 0.5 + at.dy / _world]));

List<PlacedName> _place(
  List<MapName> names, {
  double zoom = _zoom,
  double rotation = 0,
  Rect? within,
  List<PlacedName> before = const [],
}) => placeNames(
  names,
  zoom: zoom,
  rotation: rotation,
  within: within ?? Rect.fromCenter(center: const Offset(0.5, 0.5), width: 1200 / _world, height: 1200 / _world),
  before: before,
  measure: (n) => Size(n.text.length * 7, 16),
);

double _degrees(double radians) => (radians * 180 / math.pi + 180) % 360 - 180;

void main() {
  test('whichever way the map is turned, a name reads left to right or from the bottom up', () {
    for (var street = 0; street < 360; street += 15) {
      final way = Offset.fromDirection(street * math.pi / 180, 300);
      for (var map = 0; map < 360; map += 15) {
        final placed = _place([
          _line('Russell St', [-way, way]),
        ]).single;
        final onScreen = _degrees(placed.angle(map * math.pi / 180) + map * math.pi / 180);
        expect(onScreen, inInclusiveRange(-100.01, 80.01), reason: 'street $street, map $map');
        // Still along its street.
        expect((onScreen - street - map).abs() % 180, anyOf(closeTo(0, 0.01), closeTo(180, 0.01)));
      }
    }
  });

  test('a town is level on a turned map', () {
    final town = _place([_spot('Sarnia', Offset.zero)]).single;
    expect(_degrees(town.angle(3) + 3), closeTo(0, 0.01));
  });

  test('a name on a road straight ahead doesn’t flip with every sway of the car', () {
    final street = _place([
      _line('Russell St', const [Offset(0, 300), Offset(0, -300)]),
    ]).single;
    final first = street.angle(0);
    for (final sway in [2, -3, 5, -6, 0]) {
      expect(street.angle(sway * math.pi / 180), first);
    }
    expect(street.angle(math.pi), isNot(first), reason: 'driving the other way');
  });

  test('nor when the names are worked out again on the way', () {
    final road = _line('Russell St', const [Offset(0, 300), Offset(0, -300)]);
    final back = _line('Russell St', const [Offset(0, -300), Offset(0, 300)]);
    final before = _place([road]), first = before.single.angle(0);
    const sway = -14 * math.pi / 180;
    expect(_degrees(before.single.angle(sway) - first), closeTo(0, 0.01));
    // The next tile may have the same street drawn the other way.
    for (final again in [road, back]) {
      expect(_degrees(_place([again], before: before).single.angle(sway) - first), closeTo(0, 0.01));
    }
    expect(_degrees(_place([road]).single.angle(sway) - first).abs(), closeTo(180, 0.01), reason: 'on its own');
  });

  test('names keep out of each other’s way, the important ones first', () {
    final placed = _place([
      _line('Side St', const [Offset(-200, 0), Offset(200, 0)]),
      _spot('Village', const Offset(4, 3), kind: NameKind.village),
      _spot('Sarnia', Offset.zero),
      _spot('Hamlet', const Offset(300, 0), rank: 5),
      _spot('Port Huron', const Offset(300, 5), rank: 1),
    ]);
    // The street moves aside, along itself, to where there is room.
    expect(placed.map((p) => p.name.text), ['Sarnia', 'Port Huron', 'Side St']);
    expect(placed.last.at.dx, isNot(closeTo(0.5, 40 / _world)));
  });

  test('a long road is named again and again, and not twice in one place', () {
    final road = _line('London Rd', const [Offset(-3000, 0), Offset(3000, 0)], kind: NameKind.mainRoad);
    final twin = _line('London Rd', const [Offset(-3000, 12), Offset(3000, 12)], kind: NameKind.mainRoad);
    final placed = _place([road, twin]);
    expect(placed.length, inInclusiveRange(2, 3), reason: 'on the 1200 pixels that are looked at');
    for (final a in placed) {
      for (final b in placed) {
        if (!identical(a, b)) expect((a.at - b.at).distance * _world, greaterThan(300));
      }
    }
  });

  test('no name on a street too short for it, nor across a corner', () {
    expect(
      _place([
        _line('Wellington Street', const [Offset.zero, Offset(30, 0)]),
      ]),
      isEmpty,
    );
    final hairpin = _line('Hairpin', const [Offset(0, 0), Offset(60, 0), Offset(60, 6), Offset(0, 6)]);
    for (final p in _place([hairpin])) {
      expect(p.at.dy * _world - 0.5 * _world, inInclusiveRange(-9, 15));
    }
  });

  test('streets only from close by', () {
    final street = _line('Side St', const [Offset(-4000, 0), Offset(4000, 0)]);
    expect(_place([street], zoom: 14), isEmpty);
    expect(_place([street]), isNotEmpty);
  });

  test('a map across the date line has the names of both sides', () {
    final fiji = MapName(NameKind.region, 'Fiji', 0, Float64List.fromList([0.995, 0.55]));
    final samoa = MapName(NameKind.region, 'Samoa', 0, Float64List.fromList([0.02, 0.54]));
    final placed = _place([fiji, samoa], zoom: 5, within: const Rect.fromLTRB(0.95, 0.5, 1.05, 0.6));
    expect(
      {for (final p in placed) p.name.text: p.at.dx},
      {'Fiji': closeTo(0.995, 1e-9), 'Samoa': closeTo(1.02, 1e-9)},
    );
  });

  test('a street has its last word as it is on the sign', () {
    expect(shortened('Russell Street'), 'Russell St');
    expect(shortened('Street'), 'Street');
    expect(shortened('Rue de la Montagne'), 'Rue de la Montagne');
    expect(shortened('中央通り'), '中央通り');
  });

  test('is read out of a tile: what it is, and where', () {
    raw.VectorTile_Layer layer(String name, List<(Map<String, Object>, raw.VectorTile_GeomType, List<int>)> features) {
      final keys = <String>[], values = <raw.VectorTile_Value>[];
      return raw.VectorTile_Layer(
        name: name,
        extent: 4096,
        version: 2,
        features: [
          for (final (about, type, shape) in features)
            raw.VectorTile_Feature(
              type: type,
              geometry: shape,
              tags: [
                for (final MapEntry(:key, :value) in about.entries) ...[
                  (keys..add(key)).length - 1,
                  (values..add(
                            value is int
                                ? raw.VectorTile_Value(doubleValue: value.toDouble())
                                : raw.VectorTile_Value(stringValue: '$value'),
                          ))
                          .length -
                      1,
                ],
              ],
            ),
        ],
        keys: keys,
        values: values,
      );
    }

    int zig(int v) => v << 1 ^ v >> 31;
    List<int> point(int x, int y) => [9, zig(x), zig(y)];
    final names = readNames((
      z: 1,
      x: 1,
      y: 0,
      bytes: raw.VectorTile(
        layers: [
          layer('places', [
            (
              {'kind': 'locality', 'name': '東京', 'population_rank': 14},
              raw.VectorTile_GeomType.POINT,
              point(2048, 1024),
            ),
            ({'kind': 'locality', 'name': 'Duthill', 'population_rank': 3}, raw.VectorTile_GeomType.POINT, point(0, 0)),
            ({'kind': 'locality', 'name': 'Next door'}, raw.VectorTile_GeomType.POINT, point(4100, 0)),
            ({'kind': 'locality'}, raw.VectorTile_GeomType.POINT, point(5, 5)),
          ]),
          layer('roads', [
            (
              {'kind': 'minor_road', 'name': 'Russell Street'},
              raw.VectorTile_GeomType.LINESTRING,
              [...point(0, 0), 10, zig(4096), zig(0)],
            ),
            (
              {'kind': 'path', 'name': 'Trail'},
              raw.VectorTile_GeomType.LINESTRING,
              [...point(0, 0), 10, zig(9), zig(0)],
            ),
          ]),
        ],
      ).writeToBuffer(),
    ));
    expect(names.map((n) => (n.kind, n.text)), [
      (NameKind.town, '東京'),
      (NameKind.village, 'Duthill'),
      (NameKind.street, 'Russell St'),
    ]);
    expect(names.first.path, [0.75, 0.125]);
    expect(names.last.length, 0.5);
  });

  test('a tile is read once for the map and its names together', () async {
    final archive = _Tiles();
    final provider = await ResilientTileProvider.open(() async => archive);
    final both = await Future.wait([provider.provide(TileIdentity(3, 1, 2)), provider.shared(3, 1, 2)]);
    expect((archive.reads, both.first), (1, both.last));
    expect(provider.requestCount, 1, reason: 'the layer waits for the map to ask, not for the names');
    archive.missing = true;
    await expectLater(provider.shared(4, 1, 2), throwsA(isA<ProviderException>()));
    archive.missing = false;
    expect(await provider.provide(TileIdentity(4, 1, 2)), isNotEmpty, reason: 'a failure is not handed on for good');
  });
}

class _Tiles implements TileArchive {
  int reads = 0;
  bool missing = false;

  @override
  int get minZoom => 0;

  @override
  int get maxZoom => 14;

  @override
  Future<List<int>> tileBytes(int z, int x, int y) async {
    reads++;
    if (missing) throw const MissingTileException();
    return [1, 2, 3];
  }
}

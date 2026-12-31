import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/car_water.dart';
import 'package:holdfast/map/resilient_tile_provider.dart';
import 'package:latlong2/latlong.dart';
import 'package:vector_tile/raw/raw_vector_tile.dart' as raw;

/// A basemap with the same tile everywhere (or only at [only]): a lake with
/// an island, a river, and things the car leaves out.
class WaterTile implements TileArchive {
  WaterTile({this.only, this.damaged = false});

  final ({int x, int y})? only;
  final bool damaged;
  int reads = 0;

  @override
  int get minZoom => 0;
  @override
  int get maxZoom => 14;

  @override
  Future<List<int>> tileBytes(int z, int x, int y) async {
    reads++;
    if (damaged) throw StateError('damaged');
    if (only != null && only != (x: x, y: y)) throw const MissingTileException();
    return _tile;
  }

  static const _kinds = ['water', 'river', 'stream', 'swimming_pool', 'park', 'industrial'];

  static final Uint8List _tile = raw.VectorTile(
    layers: [
      raw.VectorTile_Layer(
        name: 'water',
        version: 2,
        extent: 4096,
        keys: ['kind'],
        values: [for (final kind in _kinds) raw.VectorTile_Value(stringValue: kind)],
        features: [
          _feature('water', raw.VectorTile_GeomType.POLYGON, [
            [(0, 0), (4096, 0), (4096, 4096), (0, 4096)],
            [(1000, 1000), (1000, 2000), (2000, 2000), (2000, 1000)],
          ]),
          _feature('river', raw.VectorTile_GeomType.LINESTRING, [
            [(0, 2048), (4096, 2048)],
          ]),
          _feature('stream', raw.VectorTile_GeomType.LINESTRING, [
            [(5, 5), (9, 9)],
          ]),
          _feature('swimming_pool', raw.VectorTile_GeomType.POLYGON, [
            [(5, 5), (9, 5), (9, 9)],
          ]),
        ],
      ),
      raw.VectorTile_Layer(
        name: 'landuse',
        version: 2,
        extent: 4096,
        keys: ['kind'],
        values: [for (final kind in _kinds) raw.VectorTile_Value(stringValue: kind)],
        features: [
          for (final kind in ['park', 'industrial'])
            _feature(kind, raw.VectorTile_GeomType.POLYGON, [
              [(3000, 3000), (3500, 3000), (3500, 3500)],
            ]),
        ],
      ),
    ],
  ).writeToBuffer();

  /// Shapes as the tile format has them: commands, and steps from the last
  /// point.
  static raw.VectorTile_Feature _feature(String kind, raw.VectorTile_GeomType type, List<List<(int, int)>> shapes) {
    final geometry = <int>[];
    var (x, y) = (0, 0);
    int zigzag(int v) => v < 0 ? -v * 2 - 1 : v * 2;
    for (final shape in shapes) {
      for (final (i, (px, py)) in shape.indexed) {
        if (i == 0) geometry.add(1 << 3 | 1);
        if (i == 1) geometry.add((shape.length - 1) << 3 | 2);
        geometry
          ..add(zigzag(px - x))
          ..add(zigzag(py - y));
        (x, y) = (px, py);
      }
      if (type == raw.VectorTile_GeomType.POLYGON) geometry.add(1 << 3 | 7);
    }
    return raw.VectorTile_Feature(tags: [0, _kinds.indexOf(kind)], type: type, geometry: geometry);
  }
}

/// Twice the ground inside, positive one way round and negative the other.
double _turn(List<LatLng> ring) {
  var sum = 0.0;
  for (var i = 0; i < ring.length; i++) {
    final a = ring[i], b = ring[(i + 1) % ring.length];
    sum += a.longitude * b.latitude - b.longitude * a.latitude;
  }
  return sum;
}

List<List<LatLng>> _shapes(Object? sent) {
  final {'points': Float64List points, 'ends': Int32List ends} = sent! as Map;
  var start = 0;
  return [
    for (final end in ends)
      [for (; start < end; start++) LatLng(points[start * 2], points[start * 2 + 1])],
  ];
}

void main() {
  const sarnia = LatLng(42.97, -82.395);

  test('the tiles reach as far as the main roads on every side', () {
    final area = waterTilesAround(sarnia);
    // Sarnia is in tile 1110, 1505 of zoom 12.
    expect(area.left, lessThan(1110));
    expect(area.right, greaterThanOrEqualTo(1110));
    expect(area.top, lessThanOrEqualTo(1505));
    expect(area.bottom, greaterThanOrEqualTo(1505));
    expect((area.right - area.left + 1) * (area.bottom - area.top + 1), inInclusiveRange(4, 16));
    // The ends of the earth must not ask for tiles there are none of.
    final pole = waterTilesAround(const LatLng(89.9, 179.99));
    expect(pole.top, 0);
    expect(pole.right, lessThan(1 << carWaterZoom));
  });

  test('lakes, their islands and rivers come out where they are', () async {
    final water = await carWater(WaterTile(only: (x: 1110, y: 1505)), waterTilesAround(sarnia));
    final areas = _shapes(water['areas']), lines = _shapes(water['lines']);
    expect(areas, hasLength(2), reason: 'the lake and its island, not the pool');
    expect(lines, hasLength(1), reason: 'the river, not the stream');
    expect(_turn(areas[0]).sign, -_turn(areas[1]).sign, reason: 'what keeps the island dry');

    expect(_shapes(water['green']), hasLength(1), reason: 'the park, not the factory');

    // The tile's own corners, by the usual web map sums.
    final lake = areas[0];
    final lats = lake.map((p) => p.latitude), lons = lake.map((p) => p.longitude);
    expect(lons.reduce((a, b) => a < b ? a : b), closeTo(1110 / 4096 * 360 - 180, 1e-9));
    expect(lons.reduce((a, b) => a > b ? a : b), closeTo(1111 / 4096 * 360 - 180, 1e-9));
    expect(lats.reduce((a, b) => a > b ? a : b), inInclusiveRange(42.97, 43.07));
    expect(lines.single.first.latitude, inExclusiveRange(lats.reduce((a, b) => a < b ? a : b), lats.reduce((a, b) => a > b ? a : b)));
  });

  test('past the edge of the maps there is no water, and no error', () async {
    final water = await carWater(WaterTile(only: (x: 0, y: 0)), waterTilesAround(sarnia));
    expect(_shapes(water['areas']), isEmpty);
    expect(_shapes(water['lines']), isEmpty);
  });
}

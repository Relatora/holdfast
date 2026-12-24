import 'dart:math' as math;

import 'package:holdfast/map/resilient_tile_provider.dart';
import 'package:vector_tile/raw/raw_vector_tile.dart' as raw;

/// A line on [RoadTiles]: its layer, kind and flags, and its points as
/// longitude and latitude.
typedef Drawn = ({String layer, String kind, Set<String> flags, List<(double, double)> points});

Drawn road(String kind, List<(double, double)> points, {Set<String> flags = const {}}) =>
    (layer: 'roads', kind: kind, flags: flags, points: points);

Drawn water(List<(double, double)> shore) => (layer: 'water', kind: 'lake', flags: const {}, points: shore);

/// A basemap with just these roads and lakes on it.
class RoadTiles implements TileArchive {
  RoadTiles(this.drawn);
  final List<Drawn> drawn;

  static const _extent = 4096;

  @override
  int get minZoom => 0;
  @override
  int get maxZoom => 15;

  @override
  Future<List<int>> tileBytes(int z, int x, int y) async {
    int zigzag(int v) => v < 0 ? -v * 2 - 1 : v * 2;
    final size = math.pow(2, z);
    (int, int) at((double, double) p) {
      final lat = p.$2 * math.pi / 180;
      final down = (1 - math.log(math.tan(lat) + 1 / math.cos(lat)) / math.pi) / 2;
      return ((((p.$1 + 180) / 360 * size - x) * _extent).round(), ((down * size - y) * _extent).round());
    }

    raw.VectorTile_Layer layer(String name) {
      final keys = ['kind'], values = <raw.VectorTile_Value>[], features = <raw.VectorTile_Feature>[];
      for (final d in drawn.where((d) => d.layer == name)) {
        int value(raw.VectorTile_Value v) {
          values.add(v);
          return values.length - 1;
        }

        int key(String k) {
          if (!keys.contains(k)) keys.add(k);
          return keys.indexOf(k);
        }

        final points = [for (final p in d.points) at(p)];
        final steps = [
          for (var i = 1; i < points.length; i++) ...[
            zigzag(points[i].$1 - points[i - 1].$1),
            zigzag(points[i].$2 - points[i - 1].$2),
          ],
        ];
        features.add(
          raw.VectorTile_Feature(
            type: name == 'water' ? raw.VectorTile_GeomType.POLYGON : raw.VectorTile_GeomType.LINESTRING,
            tags: [
              0, value(raw.VectorTile_Value(stringValue: d.kind)), //
              for (final flag in d.flags) ...[key(flag), value(raw.VectorTile_Value(boolValue: true))],
            ],
            geometry: [
              9, zigzag(points.first.$1), zigzag(points.first.$2), //
              (points.length - 1) << 3 | 2, ...steps,
              if (name == 'water') 15,
            ],
          ),
        );
      }
      return raw.VectorTile_Layer(
        name: name,
        version: 2,
        extent: _extent,
        keys: keys,
        values: values,
        features: features,
      );
    }

    return raw.VectorTile(layers: [layer('roads'), layer('water')]).writeToBuffer();
  }
}

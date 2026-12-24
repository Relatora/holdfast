import 'dart:math' as math;

import 'package:holdfast/map/resilient_tile_provider.dart';
import 'package:vector_tile/raw/raw_vector_tile.dart' as raw;

/// A basemap with one border on it, running north to south along
/// [longitude]. Like real tiles, each draws a little past its own edges.
class BorderTiles implements TileArchive {
  BorderTiles(this.longitude, {this.kind = 'country', this.disputed = false, this.fails = false});

  final double longitude;
  final String kind;
  final bool disputed;
  bool fails;
  int reads = 0;

  static const _extent = 4096, _overlap = 80;

  @override
  int get minZoom => 0;
  @override
  int get maxZoom => 14;

  @override
  Future<List<int>> tileBytes(int z, int x, int y) async {
    reads++;
    if (fails) throw const FormatException('damaged');
    final at = (((longitude + 180) / 360 * math.pow(2, z) - x) * _extent).round();
    int zigzag(int v) => v < 0 ? -v * 2 - 1 : v * 2;
    return raw.VectorTile(
      layers: [
        raw.VectorTile_Layer(
          name: 'boundaries',
          version: 2,
          extent: _extent,
          keys: ['kind', if (disputed) 'disputed'],
          values: [
            raw.VectorTile_Value(stringValue: kind),
            if (disputed) raw.VectorTile_Value(boolValue: true),
          ],
          features: [
            if (at >= -_overlap && at <= _extent + _overlap)
              raw.VectorTile_Feature(
                type: raw.VectorTile_GeomType.LINESTRING,
                tags: [
                  0,
                  0,
                  if (disputed) ...[1, 1],
                ],
                geometry: [
                  9, zigzag(at), zigzag(-_overlap), //
                  10, zigzag(0), zigzag(_extent + 2 * _overlap),
                ],
              ),
          ],
        ),
      ],
    ).writeToBuffer();
  }
}

/// Reads pieces of the basemap as data: what is a border, a road or water
/// around here, rather than how to draw it.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:latlong2/latlong.dart';

import 'resilient_tile_provider.dart';

/// Web maps are square, which cuts them off here.
const _mapEnd = 85.0511;

/// More tiles than this and a coarser zoom does.
const _mostTiles = 16;

/// One tile of the basemap, still packed, so it can be sent to an isolate.
typedef MapTile = ({int z, int x, int y, Uint8List bytes});

/// The tiles for the box around [points] and [margin] metres outside it, at
/// zoom [finest] or as close to it as a handful of tiles allows. Those past
/// the edge of the downloaded maps are left out.
Future<List<MapTile>> tilesAround(
  TileArchive archive,
  Iterable<LatLng> points, {
  double margin = 0,
  required int finest,
}) async {
  if (points.isEmpty) return const [];
  final north = margin / 111320;
  var south = 90.0, west = 180.0, top = -90.0, east = -180.0;
  for (final p in points) {
    final aside = north / math.max(0.01, math.cos(p.latitudeInRad));
    south = math.min(south, p.latitude - north);
    top = math.max(top, p.latitude + north);
    west = math.min(west, p.longitude - aside);
    east = math.max(east, p.longitude + aside);
  }
  for (var z = math.min(finest, archive.maxZoom); ; z--) {
    final size = 1 << z;
    int column(double longitude) => ((longitude + 180) / 360 * size).floor().clamp(0, size - 1);
    int row(double latitude) {
      final y = math.log(math.tan(math.pi / 4 + latitude.clamp(-_mapEnd, _mapEnd) * math.pi / 360));
      return ((1 - y / math.pi) / 2 * size).floor().clamp(0, size - 1);
    }

    final left = column(west), right = column(east), upper = row(top), lower = row(south);
    if ((right - left + 1) * (lower - upper + 1) > _mostTiles && z > math.max(0, archive.minZoom)) continue;
    final tiles = <MapTile>[];
    for (var x = left; x <= right; x++) {
      for (var y = upper; y <= lower; y++) {
        try {
          tiles.add((z: z, x: x, y: y, bytes: Uint8List.fromList(await archive.tileBytes(z, x, y))));
        } on MissingTileException {
          continue;
        }
      }
    }
    return tiles;
  }
}

/// Turns a position inside a tile into one on Earth.
class TileFrame {
  TileFrame(MapTile tile, this.extent) : _x = tile.x, _y = tile.y, _across = extent * (1 << tile.z);

  /// How many units a tile's side has.
  final int extent;
  final int _x, _y, _across;

  double longitude(double px) => (_x * extent + px) / _across * 360 - 180;

  double latitude(double py) =>
      (2 * math.atan(math.exp(math.pi * (1 - 2 * (_y * extent + py) / _across))) - math.pi / 2) * 180 / math.pi;
}

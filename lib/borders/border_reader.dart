/// Reads the borders out of the downloaded basemaps.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:vector_tile/vector_tile.dart';

import '../map/resilient_tile_provider.dart';
import 'borders.dart';

/// Web maps are square, which cuts them off here.
const _mapEnd = 85.0511;

/// More tiles than this and a coarser zoom does. The border is still true to
/// about thirty metres at zoom 8.
const _mostTiles = 16;

/// The borders in the box around [points] and [margin] metres outside it, as
/// finely drawn as a handful of tiles allows.
Future<Borders> bordersAround(TileArchive archive, Iterable<LatLng> points, {double margin = 0}) async {
  if (points.isEmpty) return Borders.none;
  final north = margin / 111320;
  var south = 90.0, west = 180.0, top = -90.0, east = -180.0;
  for (final p in points) {
    final aside = north / math.max(0.01, math.cos(p.latitudeInRad));
    south = math.min(south, p.latitude - north);
    top = math.max(top, p.latitude + north);
    west = math.min(west, p.longitude - aside);
    east = math.max(east, p.longitude + aside);
  }
  for (var z = math.min(12, archive.maxZoom); ; z--) {
    final size = 1 << z;
    int column(double longitude) => ((longitude + 180) / 360 * size).floor().clamp(0, size - 1);
    int row(double latitude) {
      final y = math.log(math.tan(math.pi / 4 + latitude.clamp(-_mapEnd, _mapEnd) * math.pi / 360));
      return ((1 - y / math.pi) / 2 * size).floor().clamp(0, size - 1);
    }

    final left = column(west), right = column(east), upper = row(top), lower = row(south);
    if ((right - left + 1) * (lower - upper + 1) > _mostTiles && z > math.max(0, archive.minZoom)) continue;
    final tiles = <_Tile>[];
    for (var x = left; x <= right; x++) {
      for (var y = upper; y <= lower; y++) {
        try {
          tiles.add((z: z, x: x, y: y, bytes: Uint8List.fromList(await archive.tileBytes(z, x, y))));
        } on MissingTileException {
          continue; // Past the edge of the downloaded maps.
        }
      }
    }
    if (tiles.isEmpty) return Borders.none;
    final (lines, disputed) = await compute(_bordersIn, tiles);
    return Borders(lines: lines, disputed: disputed);
  }
}

typedef _Tile = ({int z, int x, int y, Uint8List bytes});

(Float64List, Float64List) _bordersIn(List<_Tile> tiles) {
  final lines = <double>[], disputed = <double>[];
  for (final (:z, :x, :y, :bytes) in tiles) {
    for (final layer in VectorTile.fromBytes(bytes: bytes).layers.where((l) => l.name == 'boundaries')) {
      final across = layer.extent * (1 << z), extent = layer.extent.toDouble();
      double longitude(double px) => (x * layer.extent + px) / across * 360 - 180;
      double latitude(double py) =>
          (2 * math.atan(math.exp(math.pi * (1 - 2 * (y * layer.extent + py) / across))) - math.pi / 2) * 180 / math.pi;

      for (final feature in layer.features) {
        if (feature.type != VectorTileGeomType.LINESTRING || (feature.geometryList ?? const []).isEmpty) continue;
        final about = feature.decodeProperties();
        if (about['kind']?.stringValue != 'country') continue;
        final contested = about['disputed'];
        final to = contested != null && contested.boolValue != false ? disputed : lines;
        for (final line in feature.decodeLineString()) {
          for (var i = 1; i < line.length; i++) {
            // Tiles overlap a little. Each keeps only its own part, or a
            // border along an edge would be counted twice.
            final part = _within(
              extent,
              line[i - 1][0].toDouble(),
              line[i - 1][1].toDouble(),
              line[i][0].toDouble(),
              line[i][1].toDouble(),
            );
            if (part == null) continue;
            to.addAll([longitude(part.$1), latitude(part.$2), longitude(part.$3), latitude(part.$4)]);
          }
        }
      }
    }
  }
  return (Float64List.fromList(lines), Float64List.fromList(disputed));
}

/// The part of a line inside a tile, or null when none is (Liang-Barsky).
(double, double, double, double)? _within(double extent, double ax, double ay, double bx, double by) {
  final dx = bx - ax, dy = by - ay;
  var from = 0.0, to = 1.0;
  for (final (p, q) in [(-dx, ax), (dx, extent - ax), (-dy, ay), (dy, extent - ay)]) {
    if (p == 0) {
      if (q < 0) return null;
    } else if (p < 0) {
      from = math.max(from, q / p);
    } else {
      to = math.min(to, q / p);
    }
  }
  if (from >= to) return null;
  return (ax + dx * from, ay + dy * from, ax + dx * to, ay + dy * to);
}

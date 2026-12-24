/// Reads the borders out of the downloaded basemaps.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:vector_tile/vector_tile.dart';

import '../map/map_tiles.dart';
import '../map/resilient_tile_provider.dart' show TileArchive;
import 'borders.dart';

/// The finest zoom to read. The border is still true to about thirty metres
/// at zoom 8, when the box is too large for this one.
const _finest = 12;

/// The borders in the box around [points] and [margin] metres outside it, as
/// finely drawn as a handful of tiles allows.
Future<Borders> bordersAround(TileArchive archive, Iterable<LatLng> points, {double margin = 0}) async {
  final tiles = await tilesAround(archive, points, margin: margin, finest: _finest);
  if (tiles.isEmpty) return Borders.none;
  final (lines, disputed) = await compute(_bordersIn, tiles);
  return Borders(lines: lines, disputed: disputed);
}

(Float64List, Float64List) _bordersIn(List<MapTile> tiles) {
  final lines = <double>[], disputed = <double>[];
  for (final tile in tiles) {
    for (final layer in VectorTile.fromBytes(bytes: tile.bytes).layers.where((l) => l.name == 'boundaries')) {
      final frame = TileFrame(tile, layer.extent), extent = layer.extent.toDouble();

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
            to.addAll([
              frame.longitude(part.$1),
              frame.latitude(part.$2),
              frame.longitude(part.$3),
              frame.latitude(part.$4),
            ]);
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

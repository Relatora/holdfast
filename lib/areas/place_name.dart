/// What to call an area: the town or city its middle is in.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:vector_tile/vector_tile.dart';

import '../map/map_tiles.dart';
import '../map/resilient_tile_provider.dart' show TileArchive;
import '../pois/poi.dart' show distanceMeters;

/// How far from the middle a name is still about the same place.
const _reach = 40000.0;

/// The best-known place around [at] on the basemap, or null when nothing
/// there has a name.
Future<String?> placeNameAt(TileArchive archive, LatLng at) async {
  final tiles = await tilesAround(archive, [at], margin: 15000, finest: 8);
  return tiles.isEmpty ? null : compute(_bestName, (tiles, at.latitude, at.longitude));
}

String? _bestName((List<MapTile>, double, double) of) {
  final (tiles, lat, lon) = of;
  String? best;
  var least = double.infinity;
  for (final tile in tiles) {
    for (final layer in VectorTile.fromBytes(bytes: tile.bytes).layers.where((l) => l.name == 'places')) {
      final frame = TileFrame(tile, layer.extent);
      for (final feature in layer.features) {
        if (feature.type != VectorTileGeomType.POINT || (feature.geometryList ?? const []).isEmpty) continue;
        final about = feature.decodeProperties();
        if (about['kind']?.stringValue != 'locality') continue;
        final name = about['name:en']?.stringValue ?? about['name']?.stringValue;
        if (name == null || name.isEmpty) continue;
        final [x, y] = feature.decodePoint().first;
        final meters = distanceMeters(lat, lon, frame.latitude(y.toDouble()), frame.longitude(x.toDouble()));
        if (meters > _reach) continue;
        // One step up in population, roughly half as many people again to
        // twice as many, is worth being a good deal further away.
        final rank = about['population_rank'];
        final people = (rank?.intValue ?? rank?.uintValue ?? rank?.sintValue)?.toInt() ?? 0;
        final score = (meters + 2000) / math.pow(1.5, people);
        if (score < least) {
          least = score;
          best = name;
        }
      }
    }
  }
  return best;
}

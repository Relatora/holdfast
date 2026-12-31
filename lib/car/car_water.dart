/// The rivers, lakes, parks and woods for the car's map, out of the
/// downloaded basemaps.
///
/// The directions data the car's streets come from has none of them in it. The
/// basemap the phone draws does, so its tiles are read once more here, only
/// for that. Nothing is fetched: the car's map needs no signal.
library;

import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:latlong2/latlong.dart';
import 'package:vector_tile/vector_tile.dart';

import '../map/resilient_tile_provider.dart';
import 'car_frame.dart' show carRoadMeters;

/// Fine enough for a shore a few hundred metres away, and still few points.
const carWaterZoom = 12;

/// The tiles that hold the ground the car has main roads for. Moving within
/// them changes nothing, which is how the car knows not to ask again.
typedef WaterTiles = ({int left, int top, int right, int bottom});

/// Web maps are square, which cuts them off here.
const _mapEnd = 85.0511;

WaterTiles waterTilesAround(LatLng at) {
  const tiles = 1 << carWaterZoom, metersPerDegree = 111320.0;
  final north = carRoadMeters / metersPerDegree;
  final east = north / math.max(0.01, math.cos(at.latitudeInRad));
  int column(double longitude) => ((longitude + 180) / 360 * tiles).floor().clamp(0, tiles - 1);
  int row(double latitude) {
    final y = math.log(math.tan(math.pi / 4 + latitude.clamp(-_mapEnd, _mapEnd) * math.pi / 360));
    return ((1 - y / math.pi) / 2 * tiles).floor().clamp(0, tiles - 1);
  }

  return (
    left: column(at.longitude - east),
    top: row(at.latitude + north),
    right: column(at.longitude + east),
    bottom: row(at.latitude - north),
  );
}

/// The water in [area]: `areas` are shores to fill, `lines` are rivers too
/// narrow to have two banks, and `green` is parks and woods. In the same form as the streets: points in one
/// list, and where each shore or line ends.
Future<Map<String, Object?>> carWater(TileArchive archive, WaterTiles area) async {
  final tiles = <({int x, int y, Uint8List bytes})>[];
  for (var x = area.left; x <= area.right; x++) {
    for (var y = area.top; y <= area.bottom; y++) {
      try {
        final bytes = await archive.tileBytes(carWaterZoom, x, y);
        tiles.add((x: x, y: y, bytes: Uint8List.fromList(bytes)));
      } on MissingTileException {
        continue; // Past the edge of the downloaded maps.
      }
    }
  }
  // Reading a city's tiles takes longer than a frame of the phone's map.
  return Isolate.run(() => _waterIn(tiles));
}

/// Pools and fountains are no help in finding your way, and a reef is
/// already under the water around it.
const _ignored = {'swimming_pool', 'fountain', 'reef'};

/// Narrow water a driver would notice crossing. Streams would only clutter.
const _drawnAsLines = {'river', 'canal'};

/// What is green on the phone's map as well (see basemap_style.dart).
const _green = {
  'national_park', 'park', 'cemetery', 'protected_area', 'nature_reserve', 'forest', //
  'wood', 'golf_course', 'village_green', 'playground', 'zoo', 'grassland',
};

Map<String, Object?> _waterIn(List<({int x, int y, Uint8List bytes})> tiles) {
  final areas = (points: <double>[], ends: <int>[]), lines = (points: <double>[], ends: <int>[]);
  final green = (points: <double>[], ends: <int>[]);
  for (final (:x, :y, :bytes) in tiles) {
    for (final layer in VectorTile.fromBytes(bytes: bytes).layers.where((l) => l.name == 'water' || l.name == 'landuse')) {
      final wet = layer.name == 'water';
      final across = layer.extent * (1 << carWaterZoom);
      void add(({List<double> points, List<int> ends}) to, Iterable<List<double>> shape) {
        for (final point in shape) {
          final mercator = math.pi * (1 - 2 * (y * layer.extent + point[1]) / across);
          to.points
            ..add((2 * math.atan(math.exp(mercator)) - math.pi / 2) * 180 / math.pi)
            ..add((x * layer.extent + point[0]) / across * 360 - 180);
        }
        to.ends.add(to.points.length ~/ 2);
      }

      for (final feature in layer.features) {
        final kind = feature.decodeProperties()['kind']?.stringValue;
        if ((wet ? _ignored.contains(kind) : !_green.contains(kind)) || (feature.geometryList ?? const []).isEmpty) continue;
        // The rings keep their order and direction: a shore runs one way
        // and an island's the other, which is what keeps islands dry.
        switch (feature.type) {
          case VectorTileGeomType.POLYGON:
            for (final ring in feature.decodePolygon().expand((polygon) => polygon)) {
              add(wet ? areas : green, ring.map(_toDoubles));
            }
          case VectorTileGeomType.LINESTRING when wet && _drawnAsLines.contains(kind):
            for (final line in feature.decodeLineString()) {
              add(lines, line.map(_toDoubles));
            }
          default:
            break;
        }
      }
    }
  }
  Map<String, Object> flat(({List<double> points, List<int> ends}) l) => {
    'points': Float64List.fromList(l.points),
    'ends': Int32List.fromList(l.ends),
  };
  return {'areas': flat(areas), 'lines': flat(lines), 'green': flat(green)};
}

List<double> _toDoubles(List<int> point) => [point[0].toDouble(), point[1].toDouble()];

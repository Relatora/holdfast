/// The pretend hazards that show what the map does, and where on a real map
/// each of them could be.
///
/// The places are read from the basemap itself, so it works the same for a
/// downloaded city, a village on the streamed world map and any country: on
/// a road, never on the water, a bridge or in a tunnel.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:vector_tile/vector_tile.dart';

import '../map/map_tiles.dart';
import '../map/resilient_tile_provider.dart' show TileArchive;
import 'hazard.dart';

/// What a pretend hazard needs around it.
enum DemoSetting { byWater, mainRoad, street }

/// A pretend hazard, before it has a place.
@immutable
class DemoHazard {
  const DemoHazard(this.type, this.severity, this.text, this.setting, {this.confirmed = true});

  final HazardType type;
  final HazardSeverity severity;
  final String text;
  final DemoSetting setting;

  /// One is left unconfirmed, so its marker shows too.
  final bool confirmed;
}

/// The pickiest first: there may be little water, or few main roads.
const demoHazards = [
  DemoHazard(HazardType.flood, HazardSeverity.high, 'Water over the road, about knee deep.', DemoSetting.byWater),
  DemoHazard(HazardType.roadBlocked, HazardSeverity.moderate, 'Trees down across the road.', DemoSetting.mainRoad),
  DemoHazard(HazardType.fire, HazardSeverity.extreme, 'Thick smoke, seen from the road.', DemoSetting.street),
  DemoHazard(HazardType.powerLines, HazardSeverity.high, 'Lines down and sparking.', DemoSetting.street),
  DemoHazard(HazardType.gasLeak, HazardSeverity.moderate, 'Strong smell of gas.', DemoSetting.street, confirmed: false),
];

/// How far from the middle of the map they go.
const demoReachMeters = 4500.0;

/// The zoom at which the map has every street, in tiles a few km across.
const _streetZoom = 13;

/// Closer to water than this counts as beside it.
const _besideWaterMeters = 300.0;

/// Closer than this, a marker on the road looks as if it stood in the water.
const _dryMeters = 30.0;

/// Enough places to choose from. Measuring how far each is from the water
/// takes the time.
const _mostPlaces = 500;

/// A place for each of [demoHazards] within [demoReachMeters] of [center].
/// Fewer when the map has too few roads there for all of them to stand
/// apart, and none at sea or where there is no map.
Future<List<(DemoHazard, LatLng)>> placeDemoHazards(TileArchive archive, LatLng center, {math.Random? random}) async {
  final dice = random ?? math.Random();
  final tiles = await tilesAround(archive, [center], margin: demoReachMeters, finest: _streetZoom);
  if (tiles.isEmpty) return const [];
  final places = await compute(_roadsides, (
    tiles: tiles,
    latitude: center.latitude,
    longitude: center.longitude,
    seed: dice.nextInt(1 << 31),
  ));
  return _choose(places, center, dice);
}

/// Somewhere along a road, on dry land.
typedef _Place = ({double latitude, double longitude, double away, bool main, double toWater});

List<(DemoHazard, LatLng)> _choose(List<_Place> places, LatLng center, math.Random dice) {
  final chosen = <(DemoHazard, LatLng)>[];
  for (final hazard in demoHazards) {
    bool suits(_Place place) => switch (hazard.setting) {
      DemoSetting.byWater => place.toWater < _besideWaterMeters,
      DemoSetting.mainRoad => place.main,
      DemoSetting.street => !place.main,
    };
    // Out of each other's way, and not on top of the middle of the map. In a
    // village both have to give, before the hazard does.
    LatLng? at;
    for (final (apart, off) in const [(1200.0, 1000.0), (600.0, 600.0), (250.0, 250.0)]) {
      final free = [
        for (final p in places)
          if (p.away >= off &&
              chosen.every((c) => _meters(c.$2.latitude, c.$2.longitude, p.latitude, p.longitude) >= apart))
            p,
      ];
      final suited = free.where(suits).toList();
      final from = suited.isEmpty ? free : suited;
      if (from.isEmpty) continue;
      final pick = from[dice.nextInt(from.length)];
      at = LatLng(pick.latitude, pick.longitude);
      break;
    }
    if (at != null) chosen.add((hazard, at));
  }
  return chosen;
}

/// Close enough over a few kilometres.
double _meters(double latitude, double longitude, double toLatitude, double toLongitude) {
  final north = (toLatitude - latitude) * 111320;
  final east = (toLongitude - longitude) * 111320 * math.cos(latitude * math.pi / 180);
  return math.sqrt(north * north + east * east);
}

List<_Place> _roadsides(({List<MapTile> tiles, double latitude, double longitude, int seed}) ask) {
  final places = <_Place>[];
  final perTile = _mostPlaces ~/ ask.tiles.length;
  final dice = math.Random(ask.seed);
  for (final packed in ask.tiles) {
    final layers = {for (final layer in VectorTile.fromBytes(bytes: packed.bytes).layers) layer.name: layer};
    final roads = layers['roads'];
    if (roads == null) continue;
    final frame = TileFrame(packed, roads.extent), extent = roads.extent.toDouble();
    // How many metres one of the tile's units is.
    final unit = _meters(frame.latitude(0), 0, frame.latitude(extent), 0) / extent;

    final spots = <({double x, double y, bool main})>[];
    for (final road in roads.features) {
      if (road.type != VectorTileGeomType.LINESTRING || (road.geometryList ?? const []).isEmpty) continue;
      final about = road.decodeProperties();
      final kind = about['kind']?.stringValue;
      final main = kind == 'highway' || kind == 'major_road';
      // Not railways, ferries, runways or paths, nor driveways and car parks.
      if (!main && kind != 'minor_road' || about['kind_detail']?.stringValue == 'service') continue;
      if (_isSet(about['is_bridge']) || _isSet(about['is_tunnel'])) continue;
      for (final line in road.decodeLineString()) {
        // The middle of each stretch: its ends are where bridges begin.
        for (var i = 1; i < line.length; i++) {
          final x = (line[i - 1][0] + line[i][0]) / 2, y = (line[i - 1][1] + line[i][1]) / 2;
          // Tiles overlap a little. Each keeps only its own part.
          if (x < 0 || y < 0 || x >= extent || y >= extent) continue;
          final away = _meters(ask.latitude, ask.longitude, frame.latitude(y), frame.longitude(x));
          if (away <= demoReachMeters) spots.add((x: x, y: y, main: main));
        }
      }
    }
    if (spots.isEmpty) continue;

    final water = _waterIn(layers['water'], extent);
    spots.shuffle(dice);
    for (final spot in spots.take(perTile)) {
      final toWater = _toWater(water, spot.x, spot.y) * unit;
      if (toWater < _dryMeters) continue;
      final latitude = frame.latitude(spot.y), longitude = frame.longitude(spot.x);
      places.add((
        latitude: latitude,
        longitude: longitude,
        away: _meters(ask.latitude, ask.longitude, latitude, longitude),
        main: spot.main,
        toWater: toWater,
      ));
    }
  }
  return places;
}

bool _isSet(VectorTileValue? value) => value != null && value.boolValue != false;

/// The lakes, rivers and sea in a tile, each as its shores, in the units of
/// the roads.
List<List<List<List<double>>>> _waterIn(VectorTileLayer? layer, double extent) {
  if (layer == null) return const [];
  final scale = extent / layer.extent;
  return [
    for (final feature in layer.features)
      if (feature.type == VectorTileGeomType.POLYGON && (feature.geometryList ?? const []).isNotEmpty)
        for (final polygon in feature.decodePolygon())
          [
            for (final ring in polygon)
              [
                for (final p in ring) [p[0] * scale, p[1] * scale],
              ],
          ],
  ];
}

/// How far the nearest shore is, or 0 in the water.
double _toWater(List<List<List<List<double>>>> water, double x, double y) {
  var nearest = double.infinity;
  for (final rings in water) {
    // An odd number of shores to one side is in the water. An island's own
    // shore makes it even again.
    var inside = false;
    for (final ring in rings) {
      for (var i = 0; i < ring.length; i++) {
        final [ax, ay] = ring[i];
        final [bx, by] = ring[(i + 1) % ring.length];
        if ((ay > y) != (by > y) && x < (bx - ax) * (y - ay) / (by - ay) + ax) inside = !inside;
        final dx = bx - ax, dy = by - ay, long = dx * dx + dy * dy;
        final along = long == 0 ? 0.0 : (((x - ax) * dx + (y - ay) * dy) / long).clamp(0.0, 1.0);
        final ox = ax + dx * along - x, oy = ay + dy * along - y;
        nearest = math.min(nearest, ox * ox + oy * oy);
      }
    }
    if (inside) return 0;
  }
  return math.sqrt(nearest);
}

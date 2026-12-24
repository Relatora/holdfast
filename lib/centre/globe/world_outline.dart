/// The shapes a globe is drawn from: land, lakes and borders, bundled with
/// the app (tool/world_outline.py makes the file), so the world is there
/// with no map downloaded and no network.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';

const _degree = math.pi / 180;

/// One line of places: a coast, all the way round, or a border.
class OutlineLine {
  OutlineLine._(this.lon, this.lat, this.x, this.y, this.z, this.west, this.east, this.south, this.north);

  /// From longitudes and latitudes in degrees. Long straight stretches (the
  /// edges where the world was cut, the way down to the South Pole) get
  /// points in between, or they would cut corners across a globe.
  factory OutlineLine(List<double> degrees) {
    final lon = <double>[], lat = <double>[];
    for (var i = 0; i < degrees.length; i += 2) {
      final toLon = degrees[i], toLat = degrees[i + 1];
      if (i > 0) {
        final fromLon = degrees[i - 2], fromLat = degrees[i - 1];
        final steps = (math.max((toLon - fromLon).abs(), (toLat - fromLat).abs()) / 2).ceil();
        for (var s = 1; s < steps; s++) {
          lon.add(fromLon + (toLon - fromLon) * s / steps);
          lat.add(fromLat + (toLat - fromLat) * s / steps);
        }
      }
      lon.add(toLon);
      lat.add(toLat);
    }
    final n = lon.length;
    final x = Float64List(n), y = Float64List(n), z = Float64List(n);
    for (var i = 0; i < n; i++) {
      final a = lon[i] * _degree, b = lat[i] * _degree, flat = math.cos(b);
      x[i] = flat * math.cos(a);
      y[i] = flat * math.sin(a);
      z[i] = math.sin(b);
    }
    return OutlineLine._(
      Float64List.fromList(lon),
      Float64List.fromList(lat),
      x,
      y,
      z,
      lon.reduce(math.min),
      lon.reduce(math.max),
      lat.reduce(math.min),
      lat.reduce(math.max),
    );
  }

  /// In degrees.
  final Float64List lon, lat;

  /// The same places as points on a ball of radius one.
  final Float64List x, y, z;

  final double west, east, south, north;

  int get length => lon.length;

  /// The world was cut open at 180 degrees and along the bottom. Those
  /// stretches bound the land, and are no coast.
  bool isCut(int i) {
    final j = i + 1 == length ? 0 : i + 1;
    return (lon[i].abs() > 179.9 && lon[j].abs() > 179.9) || (lat[i] < -89 && lat[j] < -89);
  }

  /// Whether the place is inside, for a line that goes all the way round.
  bool contains(double atLon, double atLat) {
    if (atLon < west || atLon > east || atLat < south || atLat > north) return false;
    var inside = false;
    for (var i = 0, j = length - 1; i < length; j = i++) {
      if ((lat[i] > atLat) != (lat[j] > atLat) &&
          atLon < (lon[j] - lon[i]) * (atLat - lat[i]) / (lat[j] - lat[i]) + lon[i]) {
        inside = !inside;
      }
    }
    return inside;
  }

  /// How far the place is from the line, in degrees on the flat map.
  double distanceTo(double atLon, double atLat) {
    var least = double.infinity;
    for (var i = 0, j = length - 1; i < length; j = i++) {
      final dx = lon[i] - lon[j], dy = lat[i] - lat[j], size = dx * dx + dy * dy;
      final t = size == 0 ? 0.0 : (((atLon - lon[j]) * dx + (atLat - lat[j]) * dy) / size).clamp(0.0, 1.0);
      final ox = atLon - lon[j] - t * dx, oy = atLat - lat[j] - t * dy;
      least = math.min(least, ox * ox + oy * oy);
    }
    return math.sqrt(least);
  }
}

class WorldOutline {
  const WorldOutline({required this.land, required this.lakes, required this.borders});

  /// Reads the bundled file.
  factory WorldOutline.decode(ByteData data) {
    if (data.lengthInBytes < 10 || data.getUint32(0) != 0x48465731) throw const FormatException('Not a world outline');
    var at = 4;
    int next() => data.getUint16((at += 2) - 2, Endian.little);
    List<OutlineLine> group() {
      final sizes = [for (var n = next(); n > 0; n--) next()];
      return [
        for (final size in sizes)
          OutlineLine([for (var i = 0; i < size * 2; i++) data.getInt16((at += 2) - 2, Endian.little) / 100]),
      ];
    }

    return WorldOutline(land: group(), lakes: group(), borders: group());
  }

  static Future<WorldOutline>? _bundled;

  /// The bundled outline, read once.
  static Future<WorldOutline> load() =>
      _bundled ??= rootBundle.load('assets/world/outline.bin').then(WorldOutline.decode);

  final List<OutlineLine> land, lakes, borders;

  Iterable<OutlineLine> get shores => land.followedBy(lakes);

  bool isLand(double lon, double lat) => shores.where((s) => s.contains(lon, lat)).length.isOdd;
}

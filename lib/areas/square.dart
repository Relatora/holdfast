/// The grid that places are prepared in: the squares of a web map at one
/// zoom, the same for everybody. See `server/osm/square.go`.
library;

import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../map/distance.dart';

/// One square of the grid, by its web map position.
///
/// The zoom is part of the id, so squares of another size could be used one
/// day next to the ones people already have.
class Square {
  const Square(this.z, this.x, this.y);

  final int z, x, y;

  /// Reads "9-454-201", or gives null for anything else.
  static Square? parse(String id) {
    final parts = _form.firstMatch(id);
    if (parts == null) return null;
    final [z, x, y] = [for (var i = 1; i <= 3; i++) int.parse(parts.group(i)!)];
    return z > 14 || x >= 1 << z || y >= 1 << z ? null : Square(z, x, y);
  }

  static final _form = RegExp(r'^(\d{1,2})-(\d{1,5})-(\d{1,5})$');

  /// What its files are called, here and on the server.
  String get id => '$z-$x-$y';

  /// Whether the map tile [tz]/[tx]/[ty] is in this square's file: it lies
  /// inside the square, or is one of the coarser ones around it.
  bool hasTile(int tz, int tx, int ty) =>
      tz >= z ? tx >> (tz - z) == x && ty >> (tz - z) == y : x >> (z - tz) == tx && y >> (z - tz) == ty;

  double get west => x * 360 / (1 << z) - 180;
  double get east => west + 360 / (1 << z);
  double get north => _latitude(y);
  double get south => _latitude(y + 1);

  double _latitude(int row) {
    final n = math.pi * (1 - 2 * row / (1 << z));
    return math.atan((math.exp(n) - math.exp(-n)) / 2) * 180 / math.pi;
  }

  /// How far it is from [point] to this square; 0 inside it.
  double metersFrom(LatLng point) {
    // From whichever side of the date line is nearer.
    final middle = (west + east) / 2;
    final lon = point.longitude + 360 * ((middle - point.longitude) / 360).round();
    return distanceMeters(point.latitude, lon, point.latitude.clamp(south, north), lon.clamp(west, east));
  }

  @override
  bool operator ==(Object other) => other is Square && other.z == z && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(z, x, y);

  @override
  String toString() => id;
}

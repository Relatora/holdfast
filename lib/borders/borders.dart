/// Which side of a border places are on.
///
/// A clinic one kilometre away across a river may as well not exist for
/// somebody who can't cross: no papers, a closed bridge, a country that
/// won't have them. The basemap on the device draws every border between
/// countries, so its lines are what this counts: go from one place to
/// another, and an odd number of crossings leaves you in another country.
/// No list of countries is needed, and no signal.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:latlong2/latlong.dart';

/// The borders between countries in one part of the map.
class Borders {
  /// [lines] and [disputed] hold four numbers a piece: longitude and latitude
  /// of one end, then of the other.
  Borders({required this.lines, required this.disputed});

  static final none = Borders(lines: Float64List(0), disputed: Float64List(0));

  final Float64List lines;

  /// Lines somebody contests. Two claims make two lines, so counting them
  /// tells nothing about sides; going over any of them is a crossing.
  final Float64List disputed;

  bool get isEmpty => lines.isEmpty && disputed.isEmpty;

  /// Whether [a] and [b] are in different countries.
  ///
  /// Asked three times, by different ways round, and settled by majority:
  /// tiles are cut and rounded, so one straight line in a million slips
  /// through where two pieces of a border meet.
  bool between(LatLng a, LatLng b) {
    if (isEmpty) return false;
    if (_crossings(disputed, a, b, first: true) > 0) return true;
    if (lines.isEmpty) return false;
    var odd = _crossings(lines, a, b).isOdd ? 1 : 0;
    final dLat = b.latitude - a.latitude, dLon = b.longitude - a.longitude;
    for (final side in const [0.13, -0.17]) {
      final by = LatLng(
        (a.latitude + dLat * 0.45 + dLon * side).clamp(-85.0, 85.0),
        (a.longitude + dLon * 0.45 - dLat * side).clamp(-180.0, 180.0),
      );
      if ((_crossings(lines, a, by) + _crossings(lines, by, b)).isOdd) odd++;
    }
    return odd >= 2;
  }

  /// Whether the way along [points] goes over a border anywhere, even if it
  /// comes back.
  bool crossedBy(List<LatLng> points) {
    if (isEmpty) return false;
    for (var i = 1; i < points.length; i++) {
      if (crosses(points[i - 1], points[i])) return true;
    }
    return false;
  }

  bool crosses(LatLng a, LatLng b) =>
      _crossings(lines, a, b, first: true) > 0 || _crossings(disputed, a, b, first: true) > 0;

  /// The corners of everything here, to rule out most of a map at once.
  late final ({double south, double west, double north, double east}) box = () {
    var south = 90.0, west = 180.0, north = -90.0, east = -180.0;
    for (final list in [lines, disputed]) {
      for (var i = 0; i < list.length; i += 2) {
        west = math.min(west, list[i]);
        east = math.max(east, list[i]);
        south = math.min(south, list[i + 1]);
        north = math.max(north, list[i + 1]);
      }
    }
    return (south: south, west: west, north: north, east: east);
  }();

  /// How often the straight line from [a] to [b] goes over [list]; with
  /// [first], one is enough to know.
  static int _crossings(Float64List list, LatLng a, LatLng b, {bool first = false}) {
    final ax = a.longitude, ay = a.latitude, bx = b.longitude, by = b.latitude;
    final west = math.min(ax, bx), east = math.max(ax, bx), south = math.min(ay, by), north = math.max(ay, by);
    var count = 0;
    for (var i = 0; i < list.length; i += 4) {
      final cx = list[i], cy = list[i + 1], dx = list[i + 2], dy = list[i + 3];
      if ((cx < west && dx < west) || (cx > east && dx > east)) continue;
      if ((cy < south && dy < south) || (cy > north && dy > north)) continue;
      // A point exactly on a line belongs to one side of it, always the
      // same, so passing through a corner counts once and not twice.
      final c = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax) > 0;
      final d = (bx - ax) * (dy - ay) - (by - ay) * (dx - ax) > 0;
      if (c == d) continue;
      final from = (dx - cx) * (ay - cy) - (dy - cy) * (ax - cx) > 0;
      final to = (dx - cx) * (by - cy) - (dy - cy) * (bx - cx) > 0;
      if (from == to) continue;
      if (first) return 1;
      count++;
    }
    return count;
  }
}

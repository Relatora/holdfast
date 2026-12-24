import 'dart:math' as math;
import 'dart:typed_data';

import 'package:latlong2/latlong.dart';

/// Heights above sea level, in metres, for one square of the map: 256 by
/// 256 of them, the way map tiles are numbered.
class HeightTile {
  const HeightTile(this.meters);

  static const side = 256;

  /// The closest zoom worth asking for. A step on it is some 30 m on the
  /// ground, as fine as the surveys behind most of the world.
  static const finest = 12;

  final Float32List meters;

  /// From the pixels of a "terrarium" picture, which keeps the height in its
  /// red, green and blue.
  factory HeightTile.fromPixels(Uint8List rgba) {
    final out = Float32List(side * side);
    for (var i = 0, p = 0; i < out.length; i++, p += 4) {
      out[i] = rgba[p] * 256.0 + rgba[p + 1] + rgba[p + 2] / 256 - 32768;
    }
    return HeightTile(out);
  }

  double at(int column, int row) => meters[row * side + column];

  /// Between the four nearest heights. [u] and [v] are pixels from the
  /// tile's corner.
  double between(double u, double v) {
    final x = (u - 0.5).clamp(0.0, side - 1.0), y = (v - 0.5).clamp(0.0, side - 1.0);
    final c = math.min(x.floor(), side - 2), r = math.min(y.floor(), side - 2);
    final fx = x - c, fy = y - r;
    final top = at(c, r) * (1 - fx) + at(c + 1, r) * fx;
    final bottom = at(c, r + 1) * (1 - fx) + at(c + 1, r + 1) * fx;
    return top * (1 - fy) + bottom * fy;
  }
}

/// Where a point is on the map at [zoom], in tiles.
({double x, double y}) tileSpot(LatLng point, int zoom) {
  final n = math.pow(2, zoom).toDouble();
  final lat = point.latitude.clamp(-85.05, 85.05) * math.pi / 180;
  return (
    x: (point.longitude + 180) / 360 * n,
    y: (1 - math.log(math.tan(lat) + 1 / math.cos(lat)) / math.pi) / 2 * n,
  );
}

/// How much a way goes up and down in all.
class Climb {
  const Climb({required this.up, required this.down, required this.heights});

  final double up, down;

  /// Along the way, evenly spaced.
  final List<double> heights;

  /// Small ups and downs are the survey's noise, not hills: a change counts
  /// once it is more than this.
  static const _noise = 4.0;

  factory Climb.over(List<double> heights) {
    var up = 0.0, down = 0.0;
    if (heights.isEmpty) return const Climb(up: 0, down: 0, heights: []);
    // The last height that counted, and the furthest reached since.
    var from = heights.first, peak = heights.first;
    var rising = 0;
    for (final h in heights) {
      if (rising >= 0 && h > peak || rising <= 0 && h < peak) {
        peak = h;
        if ((peak - from).abs() > _noise) rising = peak > from ? 1 : -1;
      } else if (rising != 0 && (h - peak).abs() > _noise) {
        rising > 0 ? up += peak - from : down += from - peak;
        from = peak;
        peak = h;
        rising = -rising;
      }
    }
    if (rising > 0) up += peak - from;
    if (rising < 0) down += from - peak;
    return Climb(up: up, down: down, heights: heights);
  }

  bool get flat => up < 5 && down < 5;

  /// "Climbs about 45 m and drops 10 m."
  String get words {
    String m(double v) => '${v < 20 ? v.round() : (v / 5).round() * 5} m';
    if (flat) return 'Flat all the way';
    if (down < 5) return 'Climbs about ${m(up)}';
    if (up < 5) return 'Drops about ${m(down)}';
    return 'Climbs about ${m(up)}, drops ${m(down)}';
  }
}

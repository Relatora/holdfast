/// Which part of the world is on screen, and where on it each place falls:
/// for a globe, for the flat map, and for everything in between while one
/// turns into the other.
library;

import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/animation.dart';
import 'package:latlong2/latlong.dart' show LatLng;

const _degree = math.pi / 180;

/// [lon] as degrees east or west of [of], -180 to 180.
double lonFrom(double lon, double of) => (lon - of + 540) % 360 - 180;

/// The angle between two places as seen from the middle of the Earth, in
/// degrees.
double degreesBetween(double lon1, double lat1, double lon2, double lat2) {
  final a = lat1 * _degree, b = lat2 * _degree;
  final h =
      math.pow(math.sin((a - b) / 2), 2) +
      math.cos(a) * math.cos(b) * math.pow(math.sin((lon1 - lon2) * _degree / 2), 2);
  return 2 * math.asin(math.min(1, math.sqrt(h))) / _degree;
}

/// Where a place falls on screen, and how the ground lies there.
class Spot {
  const Spot(this.at, {required this.facing, required this.tilt, required this.angle, required this.up});

  final Offset at;

  /// 1 in sight, 0 round the back, and in between while going over the edge.
  final double facing;

  /// How foreshortened the ground is, 1 seen from straight above, along
  /// [angle].
  final double tilt, angle;

  /// Which way flames and smoke rise: up the screen, and a little outwards
  /// near the edge. Never lying on their side.
  final Offset up;
}

class GlobeView {
  GlobeView({
    required this.size,
    this.lon = 0,
    this.lat = 0,
    this.zoom = 1,
    this.flat = 0,
    this.grown = 1,
    this.covered = 0,
  }) {
    final height = math.max(80.0, size.height - covered);
    middle = Offset(size.width / 2, height / 2);
    radius =
        math.max(1, math.min(size.width, height) * 0.455 * (0.55 + 0.45 * Curves.easeOutCubic.transform(grown)) * zoom);
    // The whole width of the screen, so that there is never a gap beside it.
    perDegree = math.max(size.width, height * 1.3) / 360 * zoom;
    final a = lon * _degree, b = lat * _degree;
    _ex = -math.sin(a);
    _ey = math.cos(a);
    _nx = -math.sin(b) * math.cos(a);
    _ny = -math.sin(b) * math.sin(a);
    _nz = math.cos(b);
    _ux = math.cos(b) * math.cos(a);
    _uy = math.cos(b) * math.sin(a);
    _uz = math.sin(b);
  }

  final Size size;

  /// The place in the middle.
  final double lon, lat;
  final double zoom;

  /// 0 is a globe, 1 the flat map.
  final double flat;

  /// 0 to 1 as the globe arrives.
  final double grown;

  /// How much of the bottom is under something else.
  final double covered;

  late final Offset middle;

  /// Of the globe, in pixels, and of the flat map, pixels to a degree.
  late final double radius, perDegree;

  late final double _ex, _ey, _nx, _ny, _nz, _ux, _uy, _uz;

  bool get isGlobe => flat <= 0;
  bool get isFlat => flat >= 1;

  /// Seen from the globe's middle: right, down and towards you, -1 to 1.
  double right(double x, double y, double z) => x * _ex + y * _ey;
  double down(double x, double y, double z) => -(x * _nx + y * _ny + z * _nz);
  double towards(double x, double y, double z) => x * _ux + y * _uy + z * _uz;

  Offset onFlat(double lon, double lat) =>
      middle + Offset(lonFrom(lon, this.lon) * perDegree, (this.lat - lat) * perDegree);

  /// Where the place is, with how far it is turned towards you: 1 in the
  /// middle, less than 0 round the back.
  ///
  /// In between a globe and a map, the world is a patch on a ball that keeps
  /// growing. It covers less and less of the ball, which bulges less and
  /// less, until the patch is flat; a sheet of paper unrolls like that.
  (Offset, double) project(double lon, double lat) {
    if (isFlat) return (onFlat(lon, lat), 1);
    final patch = math.max(1e-3, 1 - flat), size = lerpDouble(radius, perDegree / _degree, flat)! / patch;
    final a = lonFrom(lon, this.lon) * _degree * patch, b = lat * _degree * patch, m = this.lat * _degree * patch;
    final cos = math.cos(b), up = math.cos(m) * math.sin(b) - math.sin(m) * cos * math.cos(a);
    return (
      middle + Offset(cos * math.sin(a), -up) * size,
      math.sin(m) * math.sin(b) + math.cos(m) * cos * math.cos(a),
    );
  }

  Spot spot(double lon, double lat) {
    final (at, front) = project(lon, lat);
    final out = isFlat ? Offset.zero : (at - middle) / radius * (1 - flat);
    final up = Offset(out.dx.clamp(-1.0, 1.0) * 0.5, -1);
    return Spot(
      at,
      facing: ((front - 0.03) / 0.14).clamp(0.0, 1.0),
      tilt: math.max(0.05, front),
      angle: out.direction,
      up: up / up.distance,
    );
  }

  /// The place under a point of the screen, or null off the world.
  LatLng? placeAt(Offset point) {
    final p = point - middle;
    if (flat > 0.5) {
      final at = lat - p.dy / perDegree;
      if (at.abs() > 90 || (p.dx / perDegree).abs() > 180) return null;
      return LatLng(at, (lon + p.dx / perDegree + 540) % 360 - 180);
    }
    final a = p.dx / radius, b = -p.dy / radius, left = 1 - a * a - b * b;
    if (left < 0) return null;
    final c = math.sqrt(left);
    final x = a * _ex + b * _nx + c * _ux, y = a * _ey + b * _ny + c * _uy, z = b * _nz + c * _uz;
    return LatLng(math.asin(z.clamp(-1.0, 1.0)) / _degree, math.atan2(y, x) / _degree);
  }
}

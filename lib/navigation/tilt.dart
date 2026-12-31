/// The driving view's tilt: the map leans away from you, so the road runs
/// towards a horizon and more of what's ahead fits than what's behind.
///
/// The map package only draws flat maps, so the tilt is a perspective
/// transform around the whole map. Two things follow from that:
/// * the far edge of a tilted sheet is narrower than the screen, so the map
///   is laid out larger than the screen ([TiltGeometry.boxSize]);
/// * anything drawn *on* the map lies flat on the road. Signs you need to
///   read (your arrow, hazards, the destination) are drawn over it instead,
///   upright, where [TiltGeometry.project] says their spot is.
library;

import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

/// Where everything goes for one screen size and one amount of tilt.
///
/// [pivot] is the spot on the screen the map tilts around, and where your
/// arrow sits: it stays put and keeps its scale at any [tilt], from 0 (flat)
/// to 1 (fully tilted).
@immutable
class TiltGeometry {
  const TiltGeometry({required this.viewport, required this.pivot, required this.tilt});

  final Size viewport;
  final Offset pivot;
  final double tilt;

  /// Fully tilted. Steeper looks more dramatic, but the road ends lower on
  /// the screen, under a lot of empty sky.
  static const maxAngle = 46 * math.pi / 180;

  /// The camera's distance, in pixels: smaller exaggerates the perspective.
  static const depth = 860.0;

  /// How much road ahead is laid out, in map pixels. Beyond it is haze.
  static const reach = 1300.0;

  double get _angle => maxAngle * tilt;

  /// How far the map leans, in radians.
  double get lean => _angle;

  static final double _fullCos = math.cos(maxAngle);
  static final double _fullShrink = math.sin(maxAngle) / depth;

  // The box is sized for the full tilt whatever [tilt] is, so the map isn't
  // laid out again on every frame while it leans over.
  double get _ahead => math.max(reach, pivot.dy);
  double get _behind {
    final below = viewport.height - pivot.dy;
    return math.max(below, below / (_fullCos + below * _fullShrink));
  }

  double get _halfWidth => math.max(pivot.dx, viewport.width - pivot.dx) * (1 + _ahead * _fullShrink);

  /// The size to lay the map out at.
  Size get boxSize => Size(_halfWidth * 2, _ahead + _behind);

  /// [pivot] in the map's own coordinates.
  Offset get pivotInBox => Offset(_halfWidth, _ahead);

  /// How far ahead of you the map must be centred, in map pixels, for you
  /// to sit on [pivot].
  double get lookAheadPixels => (_ahead - _behind) / 2;

  /// How high above [pivot] the laid-out road ends: where the haze closes.
  double get horizonRise {
    final shrink = 1 + _ahead * math.sin(_angle) / depth;
    return _ahead * math.cos(_angle) / shrink;
  }

  /// Takes the map's coordinates to the screen's.
  Matrix4 get matrix {
    final inBox = pivotInBox;
    return Matrix4.translationValues(pivot.dx, pivot.dy, 0)
      ..multiply(Matrix4.identity()..setEntry(3, 2, 1 / depth))
      ..rotateX(-_angle)
      ..multiply(Matrix4.translationValues(-inBox.dx, -inBox.dy, 0));
  }

  /// Where a point of the map lands on the screen, and how large things
  /// there look (1 at [pivot], smaller further away). Null for a point
  /// behind the viewer or past the laid-out road.
  ({Offset at, double scale})? project(Offset inBox) {
    final fromPivot = inBox - pivotInBox;
    final forward = -fromPivot.dy;
    final w = 1 + forward * math.sin(_angle) / depth;
    if (w < 0.35 || forward > _ahead) return null;
    return (at: pivot + Offset(fromPivot.dx / w, -forward * math.cos(_angle) / w), scale: 1 / w);
  }

  @override
  bool operator ==(Object other) =>
      other is TiltGeometry && other.viewport == viewport && other.pivot == pivot && other.tilt == tilt;

  @override
  int get hashCode => Object.hash(viewport, pivot, tilt);
}

/// Holds the map, flat or tilted. The widgets around [child] are the same
/// either way, so the map keeps its state (and its loaded tiles) when a
/// trip starts and ends.
class TiltedMap extends StatelessWidget {
  const TiltedMap({super.key, required this.geometry, required this.child});

  /// Null outside a trip: the map simply fills the screen.
  final TiltGeometry? geometry;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final g = geometry;
      final box = g?.boxSize ?? constraints.biggest;
      return ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: box.width,
          maxWidth: box.width,
          minHeight: box.height,
          maxHeight: box.height,
          child: Transform(
            transform: g?.matrix ?? Matrix4.identity(),
            // Smooths the tiles where they shrink with distance.
            filterQuality: null,
            child: child,
          ),
        ),
      );
    },
  );
}

/// Something standing upright on the tilted map.
class StandingSign {
  const StandingSign({required this.at, required this.size, required this.child, this.onGround = false, this.yields = false});

  final LatLng at;
  final Size size;
  final Widget child;

  /// Centred on its spot (your arrow) rather than standing on it.
  final bool onGround;

  /// One of many alike: left out where it can't be seen, or where a nearer
  /// one of them stands in front of it.
  final bool yields;
}

/// Draws [signs] over the tilted map: nearest in front, each shrinking with
/// distance, none so small it can't be made out.
class StandingSigns extends StatelessWidget {
  const StandingSigns({super.key, required this.camera, required this.geometry, required this.signs});

  final MapCamera camera;
  final TiltGeometry geometry;
  final List<StandingSign> signs;

  @override
  Widget build(BuildContext context) {
    final placed = _withRoom([
      for (final sign in signs)
        if (geometry.project(camera.latLngToScreenOffset(sign.at)) case final spot?) (sign: sign, spot: spot),
    ]..sort((a, b) => b.spot.scale.compareTo(a.spot.scale)), Offset.zero & geometry.viewport);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (final (:sign, :spot) in placed)
          Positioned(
            left: spot.at.dx - sign.size.width / 2,
            top: spot.at.dy - (sign.onGround ? sign.size.height / 2 : sign.size.height),
            width: sign.size.width,
            height: sign.size.height,
            child: Transform.scale(
              scale: _scale(spot),
              alignment: sign.onGround ? Alignment.center : Alignment.bottomCenter,
              child: sign.child,
            ),
          ),
      ],
    );
  }
}

typedef _Spot = ({Offset at, double scale});

double _scale(_Spot spot) => spot.scale.clamp(0.55, 1.15);

/// [placed], nearest first, without those that yield; the furthest first,
/// which is the order to draw them in.
Iterable<({StandingSign sign, _Spot spot})> _withRoom(List<({StandingSign sign, _Spot spot})> placed, Rect screen) {
  final taken = <Rect>[];
  bool hasRoom(StandingSign sign, _Spot spot) {
    if (!sign.yields) return true;
    final size = sign.size * _scale(spot);
    final box = Rect.fromLTWH(spot.at.dx - size.width / 2, spot.at.dy - size.height, size.width, size.height);
    if (!box.overlaps(screen)) return false;
    for (final other in taken) {
      final both = box.intersect(other);
      if (both.width > 0 && both.height > 0 && both.width * both.height > 0.3 * size.width * size.height) return false;
    }
    taken.add(box);
    return true;
  }

  return [for (final one in placed) if (hasRoom(one.sign, one.spot)) one].reversed;
}

/// The far end of the road melting into the sky.
class HorizonHaze extends StatelessWidget {
  const HorizonHaze({super.key, required this.geometry, required this.color});

  final TiltGeometry geometry;
  final Color color;

  @override
  Widget build(BuildContext context) {
    if (geometry.tilt <= 0) return const SizedBox.shrink();
    final end = geometry.pivot.dy - geometry.horizonRise;
    final height = math.max(end + 110, 1.0);
    return IgnorePointer(
      child: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: double.infinity,
          height: height,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [color, color, color.withValues(alpha: 0)],
                stops: [0, ((end + 14) / height).clamp(0.0, 1.0), 1],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

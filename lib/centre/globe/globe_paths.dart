/// The outlines of the world as paths on screen, for one view of it.
///
/// Half of a globe is out of sight, and a coast that goes round the back has
/// to be closed along the edge, on the right side. Here every point at the
/// back is moved straight outwards to the edge. The shape that makes is
/// right, except when the land includes the very back of the globe: then the
/// line has gone round the other way, and what is filled is exactly what
/// should not be. Adding the whole disc turns that inside out.
library;

import 'dart:math' as math;
import 'dart:ui';

import 'globe_view.dart';
import 'world_outline.dart';

/// All the land in sight, with the lakes left out of it.
Path landPath(WorldOutline world, GlobeView view) =>
    view.isFlat ? _flatLand(world, view) : _globeLand(world, view);

/// Coasts, or [borders], as lines.
Path linePath(Iterable<OutlineLine> lines, GlobeView view, {required bool closed}) {
  final path = Path();
  for (final line in lines) {
    view.isFlat ? _flatLine(path, line, view, closed: closed) : _globeLine(path, line, view, closed: closed);
  }
  return path;
}

Path _globeLand(WorldOutline world, GlobeView view) {
  final path = Path()..fillType = PathFillType.evenOdd;
  final cx = view.middle.dx, cy = view.middle.dy, r = view.radius, edge = r * 1.01;
  final backLon = lonFrom(view.lon + 180, 0), backLat = -view.lat;
  // Whether the path so far goes round the middle, and whether the land is
  // in the middle and at the very back.
  var roundMiddle = false, landInMiddle = false, landAtBack = false;

  for (final line in world.shores) {
    final n = line.length;
    // Skip what is out of sight altogether, unless it goes round the back.
    var seen = false;
    for (var i = 0; i < n && !seen; i++) {
      seen = view.towards(line.x[i], line.y[i], line.z[i]) > 0;
    }
    if (line.contains(view.lon, view.lat)) landInMiddle = !landInMiddle;
    final atBack = line.contains(backLon, backLat);
    if (!seen) continue;
    if (atBack) landAtBack = !landAtBack;

    // The last point put in the path, from the middle, and whether it is on
    // the edge.
    double lastX = 0, lastY = 0, firstX = 0, firstY = 0;
    var lastHidden = false, firstHidden = false;
    void lineTo(double x, double y) {
      if ((lastY > 0) != (y > 0) && lastX + (x - lastX) * lastY / (lastY - y) > 0) roundMiddle = !roundMiddle;
      path.lineTo(cx + x, cy + y);
      lastX = x;
      lastY = y;
    }

    void go(double x, double y, bool hidden) {
      if (hidden && lastHidden) {
        // Along the edge, the short way, in steps small enough to stay
        // outside the globe.
        final from = math.atan2(lastY, lastX);
        final turn = math.atan2(lastX * y - lastY * x, lastX * x + lastY * y);
        final steps = (turn.abs() / 0.2).ceil();
        for (var s = 1; s < steps; s++) {
          final a = from + turn * s / steps;
          lineTo(edge * math.cos(a), edge * math.sin(a));
        }
      }
      lineTo(x, y);
      lastHidden = hidden;
    }

    for (var i = 0; i < n; i++) {
      final px = line.x[i], py = line.y[i], pz = line.z[i];
      var x = view.right(px, py, pz), y = view.down(px, py, pz);
      final hidden = view.towards(px, py, pz) <= 0;
      if (hidden) {
        final far = math.sqrt(x * x + y * y);
        // At the very back every way is outwards; any one will do.
        x = far < 1e-9 ? edge : x / far * edge;
        y = far < 1e-9 ? 0 : y / far * edge;
      } else {
        x *= r;
        y *= r;
      }
      if (i == 0) {
        path.moveTo(cx + x, cy + y);
        lastX = firstX = x;
        lastY = firstY = y;
        lastHidden = firstHidden = hidden;
      } else {
        go(x, y, hidden);
      }
    }
    go(firstX, firstY, firstHidden);
    path.close();
  }

  // Two ways to tell whether it came out inside out. They only disagree when
  // a coast runs through the middle or the very back to within a hair; the
  // one that is not on a coast is right.
  var inside = landAtBack;
  if (inside != (roundMiddle != landInMiddle)) {
    double nearest(double lon, double lat) => world.shores.map((s) => s.distanceTo(lon, lat)).reduce(math.min);
    if (nearest(backLon, backLat) < nearest(view.lon, view.lat)) inside = !inside;
  }
  if (inside) path.addOval(Rect.fromCircle(center: view.middle, radius: edge));
  return path;
}

void _globeLine(Path path, OutlineLine line, GlobeView view, {required bool closed}) {
  final cx = view.middle.dx, cy = view.middle.dy, r = view.radius, n = line.length;
  var pen = false;
  for (var i = 0; i < (closed ? n + 1 : n); i++) {
    final k = i % n, px = line.x[k], py = line.y[k], pz = line.z[k];
    if (view.towards(px, py, pz) <= 0) {
      pen = false;
      continue;
    }
    final x = cx + view.right(px, py, pz) * r, y = cy + view.down(px, py, pz) * r;
    pen && !(closed && line.isCut(i - 1)) ? path.lineTo(x, y) : path.moveTo(x, y);
    pen = true;
  }
}

/// How many whole worlds to the side the copies of [line] are that show.
Iterable<int> _copies(OutlineLine line, GlobeView view) sync* {
  final half = view.size.width / 2 / view.perDegree;
  for (var k = -2; k <= 2; k++) {
    if (line.east + k * 360 >= view.lon - half && line.west + k * 360 <= view.lon + half) yield k;
  }
}

Path _flatLand(WorldOutline world, GlobeView view) {
  final path = Path()..fillType = PathFillType.evenOdd;
  for (final line in world.shores) {
    for (final k in _copies(line, view)) {
      for (var i = 0; i < line.length; i++) {
        final x = view.middle.dx + (line.lon[i] + k * 360 - view.lon) * view.perDegree;
        final y = view.middle.dy + (view.lat - line.lat[i]) * view.perDegree;
        i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      path.close();
    }
  }
  return path;
}

void _flatLine(Path path, OutlineLine line, GlobeView view, {required bool closed}) {
  for (final k in _copies(line, view)) {
    for (var i = 0; i < line.length + (closed ? 1 : 0); i++) {
      final n = i % line.length;
      final x = view.middle.dx + (line.lon[n] + k * 360 - view.lon) * view.perDegree;
      final y = view.middle.dy + (view.lat - line.lat[n]) * view.perDegree;
      i > 0 && !(closed && line.isCut(i - 1)) ? path.lineTo(x, y) : path.moveTo(x, y);
    }
  }
}

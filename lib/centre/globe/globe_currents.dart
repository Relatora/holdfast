/// Draws how the sea flows as short lines that move the way the water does:
/// longer, wider and brighter where it is fast. Where nothing may move, each
/// is a small arrow instead.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../sea_currents.dart';
import 'globe_view.dart';

/// How far apart the lines can be, in degrees. The first that leaves them no
/// more than [_roomy] pixels from each other is taken, so that coming closer
/// brings out the smaller currents.
const _spacings = [7.0, 5.0, 3.5, 2.5, 1.7, 1.1];
const _roomy = 21.0;

/// Slower water than this has thin lines, in metres a second.
const _fast = 0.3;

/// How much of its way a line covers at once.
const _tail = 0.6;

/// How many times a second it goes along it.
const _pace = 0.28;

/// How long a frame may spend on lines that it didn't have yet, in
/// milliseconds.
const _patience = 4;

/// The parts of the world that can be seen some of.
Iterable<({int west, int south})> _inSight(GlobeView view) sync* {
  const half = SeaCurrents.part / 2, degree = math.pi / 180;
  // From the middle of a part to its corner.
  const reach = half * 1.42;
  final wide = view.size.width / 2, high = view.size.height, out = math.sqrt(wide * wide + high * high) / view.radius;
  final angle = out >= 1 ? 90.0 : math.asin(out) / degree;
  for (var south = -90; south < 90; south += SeaCurrents.part) {
    for (var west = -180; west < 180; west += SeaCurrents.part) {
      final lon = west + half, lat = south + half, east = lonFrom(lon, view.lon).abs();
      if (view.isGlobe) {
        final turned =
            math.sin(lat * degree) * math.sin(view.lat * degree) +
            math.cos(lat * degree) * math.cos(view.lat * degree) * math.cos(east * degree);
        if (math.acos(turned.clamp(-1, 1)) / degree > angle + reach) continue;
      } else if (view.isFlat &&
          (east > wide / view.perDegree + half || (lat - view.lat).abs() > high / view.perDegree + half)) {
        continue;
      }
      yield (west: west, south: south);
    }
  }
}

/// Lines of one look, kept from frame to frame so that nothing has to be made
/// anew for each.
class _Stroke {
  var _points = Float32List(1024);
  int _length = 0;

  bool get isEmpty => _length == 0;
  Float32List get points => Float32List.sublistView(_points, 0, _length);
  void clear() => _length = 0;

  void line(double fromX, double fromY, double toX, double toY) {
    if (_length + 4 > _points.length) _points = Float32List(_points.length * 2)..setAll(0, _points);
    _points[_length] = fromX;
    _points[_length + 1] = fromY;
    _points[_length + 2] = toX;
    _points[_length + 3] = toY;
    _length += 4;
  }
}

/// Three from the tail to the head of slow water, and three of fast.
final _strokes = List.generate(6, (_) => _Stroke());

void paintCurrents(Canvas canvas, SeaCurrents sea, GlobeView view, {required Color color, required double seconds, required bool moving}) {
  final perDegree = lerpDouble(view.radius * math.pi / 180, view.perDegree, view.flat)!;
  final apart = _spacings.firstWhere((s) => s * perDegree <= _roomy, orElse: () => _spacings.last);
  final sight = (Offset.zero & view.size).inflate(20);

  // Each line fades towards its end in three parts. All of the same look are
  // drawn at once: one call for each would be a thousand a frame.
  for (final stroke in _strokes) {
    stroke.clear();
  }
  final x = Float64List(16), y = Float64List(16), middle = view.middle, radius = view.radius;
  final spent = Stopwatch()..start();
  final parts = [
    for (final (:west, :south) in _inSight(view))
      // What is new comes in over a few frames, or the first would be late. With
      // nothing moving there may be no next frame, so then all of it at once.
      if (!moving || sea.hasLines(apart, west, south) || spent.elapsedMilliseconds < _patience)
        sea.lines(apart, west, south),
  ];
  for (final line in parts.expand((lines) => lines)) {
    final n = line.length;

    /// Puts a point of it on the screen, and says how far it is turned
    /// towards you.
    double place(int i) {
      if (!view.isGlobe) {
        final (at, turned) = view.project(line.points[i * 2], line.points[i * 2 + 1]);
        x[i] = at.dx;
        y[i] = at.dy;
        return turned;
      }
      final a = line.ball[i * 3], b = line.ball[i * 3 + 1], c = line.ball[i * 3 + 2];
      x[i] = middle.dx + view.right(a, b, c) * radius;
      y[i] = middle.dy + view.down(a, b, c) * radius;
      return view.towards(a, b, c);
    }

    // At the edge of the globe they would only lie on each other.
    if (place(0) < 0.12 || !sight.contains(Offset(x[0], y[0]))) continue;
    var whole = true;
    for (var i = 1; i < n && whole; i++) {
      // Over the edge of a flat map, it comes in again at the other side.
      whole = place(i) > 0.05 && (x[i] - x[i - 1]).abs() < view.size.width / 2;
    }
    if (!whole) continue;
    final wide = line.speed >= _fast ? 3 : 0;

    /// The part of the line from [a] to [b], both 0 to 1.
    void draw(double a, double b, _Stroke to) {
      a = a.clamp(0, 1) * (n - 1);
      b = b.clamp(0, 1) * (n - 1);
      if (b - a < 1e-3) return;
      var i = math.min(a.floor(), n - 2), px = x[i] + (x[i + 1] - x[i]) * (a - i), py = y[i] + (y[i + 1] - y[i]) * (a - i);
      while (a < b) {
        final next = math.min(b, i + 1.0);
        final qx = x[i] + (x[i + 1] - x[i]) * (next - i), qy = y[i] + (y[i + 1] - y[i]) * (next - i);
        to.line(px, py, qx, qy);
        (px, py, a) = (qx, qy, next);
        i++;
      }
    }

    if (moving) {
      final head = (seconds * _pace + line.phase) % 1 * (1 + _tail);
      for (var part = 0; part < 3; part++) {
        draw(head - _tail * (3 - part) / 3, head - _tail * (2 - part) / 3, _strokes[wide + part]);
      }
    } else {
      draw(0, 0.5, _strokes[wide + 1]);
      draw(0.5, 1, _strokes[wide + 2]);
      final dx = x[n - 1] - x[n - 2], dy = y[n - 1] - y[n - 2], long = math.sqrt(dx * dx + dy * dy);
      if (long < 0.01) continue;
      final ux = dx / long * 3.5, uy = dy / long * 3.5;
      _strokes[wide + 2]
        ..line(x[n - 1], y[n - 1], x[n - 1] - ux - uy * 0.7, y[n - 1] - uy + ux * 0.7)
        ..line(x[n - 1], y[n - 1], x[n - 1] - ux + uy * 0.7, y[n - 1] - uy - ux * 0.7);
    }
  }

  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;
  for (final (i, stroke) in _strokes.indexed) {
    if (stroke.isEmpty) continue;
    final fast = i >= 3;
    canvas.drawRawPoints(
      PointMode.lines,
      stroke.points,
      paint
        ..strokeWidth = fast ? 2.3 : 1.4
        ..color = color.withValues(alpha: color.a * const [0.25, 0.6, 1.0][i % 3] * (fast ? 1 : 0.75)),
    );
  }
}

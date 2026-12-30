/// What is on the globe besides the scenes that stand on it
/// (globe_marks.dart): the pins of people's reports, the small earthquakes of
/// every day, and the lights of a solar storm around both poles.
///
/// All worked out from the time alone, with nothing to keep between frames.
library;

import 'dart:math' as math;
import 'dart:ui';

import '../../weather/solar_storm.dart' show placeAtGeomagnetic;
import '../world_event.dart';
import 'globe_look.dart';
import 'globe_view.dart';

/// The moment shown when nothing may move.
const stillGlobe = 0.8;

/// Draws [event], a report or a small earthquake, at [spot], [s] pixels
/// large, [t] seconds in. [age] is how long ago it happened, in hours.
void paintWorldEvent(Canvas canvas, Spot spot, double s, double t, WorldEvent event, GlobeLook look, double age) {
  _Scene(canvas, spot, s, t, event, look, age).paint();
}

class _Scene {
  _Scene(this.canvas, this.spot, this.s, this.t, this.event, this.look, this.age)
    : color = look.colorOf(event.kind),
      seed = (event.id.hashCode & 0xFFFF) / 0x10000;

  final Canvas canvas;
  final Spot spot;
  final double s, t, seed, age;
  final WorldEvent event;
  final GlobeLook look;
  final Color color;

  Offset get at => spot.at;

  Paint fill([double alpha = 1, Color? c]) => Paint()..color = (c ?? color).withValues(alpha: _on(alpha));
  Paint line(double width, [double alpha = 1, Color? c]) => Paint()
    ..color = (c ?? color).withValues(alpha: _on(alpha))
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  double _on(double alpha) => (alpha * spot.facing).clamp(0.0, 1.0);

  void paint() => event.kind == WorldKind.people ? _report() : _tremor();

  /// One small earthquake of the dozen there are every day.
  void _tremor() {
    final fresh = (1 - age / 48).clamp(0.25, 1.0), f = (t * 0.45 + seed) % 1;
    onGround(canvas, spot, () => canvas.drawCircle(Offset.zero, s * (0.4 + f * 1.3), line(2, (1 - f) * fresh * 0.6)));
    canvas.drawCircle(at, 2.6, fill(0.8));
  }

  /// A pin: open and broken until others have seen it too, whole with a tick
  /// after.
  void _report() {
    final r = s * 0.95, head = at + spot.up * (r * 1.7);
    canvas.drawLine(at, head, line(2.4));
    if (event.confirmed) {
      canvas
        ..drawCircle(head, r, fill())
        ..drawPath(
          Path()
            ..moveTo(head.dx - r * 0.42, head.dy)
            ..lineTo(head.dx - r * 0.1, head.dy + r * 0.35)
            ..lineTo(head.dx + r * 0.45, head.dy - r * 0.35),
          line(2.4, 1, look.halo),
        );
      return;
    }
    canvas.drawCircle(head, r, fill(1, look.halo));
    for (var i = 0; i < 8; i++) {
      canvas.drawArc(
        Rect.fromCircle(center: head, radius: r),
        i * math.pi / 4 + t * 0.3,
        math.pi / 7,
        false,
        line(2.4)..strokeCap = StrokeCap.butt,
      );
    }
    canvas
      ..drawCircle(head.translate(0, r * 0.45), r * 0.13, fill())
      ..drawPath(
        Path()
          ..moveTo(head.dx - r * 0.28, head.dy - r * 0.25)
          ..cubicTo(head.dx - r * 0.25, head.dy - r * 0.7, head.dx + r * 0.45, head.dy - r * 0.6, head.dx + r * 0.25,
              head.dy - r * 0.15)
          ..quadraticBezierTo(head.dx, head.dy, head.dx, head.dy + r * 0.15),
        line(math.max(1.6, r * 0.18)),
      );
  }
}

/// How many places around each pole the lights stand at.
const _curtains = 240;

/// Draws the lights of a solar storm around both magnetic poles: a curtain of
/// light that stands where it [reaches], in degrees from the magnetic
/// equator, brighter here and there and never still. Gives back the spots of
/// it in sight.
List<Spot> paintAurora(
  Canvas canvas,
  GlobeView view,
  GlobeLook look, {
  required double reaches,
  required double strength,
  required double t,
}) {
  final seen = <Spot>[], color = look.colorOf(WorldKind.solar);
  // Greener higher up, where the look has more than one colour.
  final high = look == GlobeLook.night ? color : Color.lerp(color, look.air, 0.55)!;
  // A pixel on the ground, so that the curtain is as high from near as from
  // far.
  final degree = view.isFlat ? view.perDegree : view.radius * math.pi / 180;
  // Four points at each place: under its foot, the foot, the middle, the top.
  final points = <Offset>[], colors = <Color>[], cells = <int>[];
  for (final side in const [1, -1]) {
    Spot? last;
    for (var i = 0; i <= _curtains; i++) {
      final round = i / _curtains * 2 * math.pi;
      // The hem of the curtain hangs in folds.
      final fold = math.sin(round * 9 + t * 0.35) * 0.5 + math.sin(round * 23 - t * 0.5) * 0.25;
      final place = placeAtGeomagnetic(side * (reaches + 2 + fold), i * 360 / _curtains);
      final spot = view.spot(place.longitude, place.latitude);
      if (spot.facing <= 0) {
        last = null;
        continue;
      }
      // Slow bright patches go round one way and fine rays the other.
      final patch = 0.5 + 0.5 * math.sin(round * 4 + t * 0.6 + side) * math.sin(round * 7 - t * 0.35);
      final ray = 0.5 + 0.5 * math.sin(round * 47 - t * 1.1) * math.sin(round * 71 + t * 0.7);
      final bright = (0.35 + 0.45 * patch + 0.2 * ray) * strength * spot.facing;
      final tall = degree * (4 + 5 * patch + 2.5 * ray), n = points.length;
      points
        ..add(spot.at - spot.up * (degree * 1.6))
        ..add(spot.at)
        ..add(spot.at + spot.up * (tall * 0.38))
        ..add(spot.at + spot.up * tall);
      colors
        ..add(color.withValues(alpha: 0))
        ..add(color.withValues(alpha: math.min(1, bright * 1.15)))
        ..add(high.withValues(alpha: math.min(1, bright * 0.62)))
        ..add(high.withValues(alpha: 0));
      // Not across a flat map, from one side to the other.
      if (last != null && (spot.at - last.at).distance < degree * 40) {
        for (var k = 0; k < 3; k++) {
          cells.addAll([n - 4 + k, n - 3 + k, n + k, n - 3 + k, n + k, n + 1 + k]);
        }
      }
      last = spot;
      if (i % 4 == 0 && i < _curtains) seen.add(spot);
    }
  }
  if (cells.isNotEmpty) {
    final sheet = Vertices(VertexMode.triangles, points, colors: colors, indices: cells);
    canvas.drawVertices(sheet, BlendMode.dst, Paint());
    sheet.dispose();
  }
  return seen;
}

/// Runs [draw] on the ground at [spot], with the middle at zero.
void onGround(Canvas canvas, Spot spot, VoidCallback draw) {
  canvas
    ..save()
    ..translate(spot.at.dx, spot.at.dy)
    ..rotate(spot.angle)
    ..scale(spot.tilt, 1)
    ..rotate(-spot.angle);
  draw();
  canvas.restore();
}

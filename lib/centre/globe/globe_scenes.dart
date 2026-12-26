/// A moving picture for each kind of event on the globe, lying on the ground
/// or rising from it: waves of shaking, a plume of ash, a storm that turns
/// the way storms turn on its side of the equator.
///
/// Like the map's own (hazard_scene.dart) they are worked out from the time
/// alone, with nothing to keep between frames. Those are badges in a circle;
/// these belong to a globe and foreshorten with it.
library;

import 'dart:math' as math;
import 'dart:ui';

import '../../weather/solar_storm.dart' show placeAtGeomagnetic;
import '../world_event.dart';
import 'globe_look.dart';
import 'globe_view.dart';

/// A steady random number for [seed], 0 to 1.
double _noise(num seed, [int n = 1]) {
  final v = math.sin(seed * 127.1 + n * 311.7) * 43758.5453;
  return v - v.floorToDouble();
}

/// The moment shown when nothing may move.
const stillGlobe = 0.8;

/// Draws [event] at [spot], [s] pixels large, [t] seconds in. [age] is how
/// long ago it happened, in hours.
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

  void paint() => switch (event.kind) {
    WorldKind.quake => _quake(),
    WorldKind.eruption => _eruption(),
    WorldKind.tsunami => _tsunami(),
    WorldKind.storm => _ground(_storm),
    WorldKind.flood => _ground(_flood),
    WorldKind.fire => _fire(),
    WorldKind.drought => _ground(_drought),
    WorldKind.outage => _ground(_outage),
    WorldKind.weather => _weather(),
    WorldKind.solar => null, // not on one spot: see paintAurora
    WorldKind.people => _report(),
  };

  /// Draws lying on the ground: a circle there is an ellipse near the edge.
  void _ground(VoidCallback draw) => onGround(canvas, spot, draw);

  void _quake() {
    final large = event.level > 1, fresh = (1 - age / 48).clamp(0.25, 1.0);
    _ground(() {
      for (var i = 0; i < (large ? 3 : 1); i++) {
        final f = (t * 0.45 + i / 3 + seed) % 1;
        canvas.drawCircle(
          Offset.zero,
          s * (0.4 + f * (large ? 2.2 : 1.3)),
          line(2, (1 - f) * fresh * (large ? 1 : 0.6)),
        );
      }
    });
    canvas.drawCircle(at, large ? s * 0.34 : 2.6, fill(large ? 1 : 0.8));
  }

  void _eruption() {
    final height = s * (event.level > 1 ? 4.4 : 3), up = spot.up, side = Offset(-up.dy, up.dx);
    for (var i = 0; i < 9; i++) {
      final f = (t * 0.28 + i / 9 + seed) % 1;
      final sway = math.sin(f * 5 + t + i) * s * 0.3 * f + f * f * s * 0.9;
      canvas.drawCircle(
        at + up * (height * f) + side * sway,
        s * (0.16 + f * 0.5),
        fill((1 - f) * 0.6, f < 0.16 ? color : look.smoke),
      );
    }
    final b = s * 0.62;
    canvas.drawPath(
      Path()..addPolygon([
        at + side * b,
        at + up * (s * 0.8) + side * (b * 0.3),
        at + up * (s * 0.8) - side * (b * 0.3),
        at - side * b,
      ], true),
      fill(),
    );
  }

  void _storm() {
    // Clockwise south of the equator.
    final way = event.lat < 0 ? 1 : -1;
    canvas.rotate(way * t * 1.1);
    final arms = Path();
    for (var a = 0; a < 5; a++) {
      for (var i = 0; i <= 22; i++) {
        final f = i / 22, r = s * (0.35 + f * 2.5), q = a / 5 * 2 * math.pi - way * f * 2.5;
        final p = Offset(math.cos(q), math.sin(q)) * r;
        i == 0 ? arms.moveTo(p.dx, p.dy) : arms.lineTo(p.dx, p.dy);
      }
    }
    canvas
      ..drawPath(arms, line(s * 0.26, 0.75))
      ..drawCircle(Offset.zero, s * 0.34, line(2.5));
  }

  /// Walls of water going out over the sea, one behind the other, each with
  /// a bright crest; and a breaking wave where they come from.
  void _tsunami() {
    _ground(() {
      for (var i = 0; i < 4; i++) {
        final f = (t * 0.16 + i / 4 + seed) % 1, r = s * (0.7 + f * 2.6);
        final shown = math.sin(math.pi * math.min(1, f * 1.15 + 0.08));
        canvas
          ..drawCircle(Offset.zero, r - s * 0.2, line(s * 0.42, shown * 0.28))
          ..drawCircle(Offset.zero, r, line(2.6, shown));
      }
    });
    // Upright, as a sign: a wave that curls over.
    final b = s * 0.85, up = spot.up, side = Offset(-up.dy, up.dx), nod = math.sin(t * 1.8 + seed * 6) * 0.08;
    Offset p(double x, double y) => at + side * (x * b) + up * (y * b);
    final wave = Path()..moveTo(p(-1.15, -0.55).dx, p(-1.15, -0.55).dy);
    void curve(double ax, double ay, double bx, double by, double x, double y) {
      final a = p(ax, ay), c = p(bx, by), e = p(x, y);
      wave.cubicTo(a.dx, a.dy, c.dx, c.dy, e.dx, e.dy);
    }

    curve(-0.75, -0.4, -0.55, 0.95 + nod, 0.25, 1.05 + nod);
    curve(0.75, 1.1 + nod, 1.05, 0.7, 0.95, 0.35);
    curve(0.75, 0.75, 0.2, 0.7, 0.12, 0.2);
    curve(0.05, -0.2, 0.5, -0.5, 1.15, -0.55);
    wave.close();
    canvas
      ..drawPath(wave, line(4, 0.9, look.halo))
      ..drawPath(wave, fill());
  }

  void _flood() {
    canvas.drawCircle(Offset.zero, s * 1.15, fill(0.22));
    for (var k = -1; k < 2; k++) {
      final wave = Path();
      for (var i = 0; i <= 14; i++) {
        final x = (i / 14 - 0.5) * s * (k == 0 ? 1.8 : 1.4);
        final y = k * s * 0.45 + math.sin(i * 0.9 + t * 2.4 + seed * 6) * s * 0.13;
        i == 0 ? wave.moveTo(x, y) : wave.lineTo(x, y);
      }
      canvas.drawPath(wave, line(2));
    }
  }

  /// A thundercloud with rain under it, and now and then a flash.
  void _weather() {
    // There are twenty of them over one continent on a winter's day.
    final up = spot.up, side = Offset(-up.dy, up.dx), b = s * 0.72;
    Offset p(double x, double y) => at + side * (x * b) + up * (y * b);
    // Under the graver ones the ground is wet.
    _ground(() => canvas.drawCircle(Offset.zero, s * (event.level > 1 ? 1.15 : 0.8), fill(0.16)));
    for (var i = 0; i < 5; i++) {
      final f = (t * 0.9 + i * 0.37 + seed) % 1, x = -0.8 + i * 0.4;
      canvas.drawLine(p(x - f * 0.12, 0.55 - f * 0.75), p(x - f * 0.12 - 0.05, 0.28 - f * 0.75), line(1.8, 0.85 * (1 - f)));
    }
    final flash = math.sin(t * 1.1 + seed * 40) > 0.86;
    final cloud = Path()
      ..addOval(Rect.fromCircle(center: p(-0.55, 0.95), radius: b * 0.5))
      ..addOval(Rect.fromCircle(center: p(0.08, 1.25), radius: b * 0.62))
      ..addOval(Rect.fromCircle(center: p(0.68, 0.95), radius: b * 0.46))
      ..addPolygon([p(-0.6, 0.45), p(-0.6, 1), p(0.7, 1), p(0.7, 0.49)], true);
    canvas
      ..drawPath(cloud, line(3, 0.8, look.halo))
      ..drawPath(cloud, fill());
    if (event.level > 1 || flash) {
      final bolt = Path()..addPolygon([p(0.18, 0.72), p(-0.22, 0.02), p(0.06, 0.06), p(-0.1, -0.6), p(0.42, 0.24), p(0.12, 0.2)], true);
      final lit = look == GlobeLook.night ? color : const Color(0xFFFFC52E);
      canvas
        ..drawPath(bolt, line(2.4, 0.8, look.halo))
        ..drawPath(bolt, fill(flash ? 1 : 0.8, lit));
    }
  }

  /// A signal spreading out in broken rings that never arrive, and a stroke
  /// through where it comes from.
  void _outage() {
    canvas.drawCircle(Offset.zero, s * 1.9, fill(0.13));
    for (var i = 0; i < 3; i++) {
      final f = (t * 0.22 + i / 3 + seed) % 1, r = s * (0.5 + f * 1.6);
      for (var k = 0; k < 6; k++) {
        canvas.drawArc(
          Rect.fromCircle(center: Offset.zero, radius: r),
          k * math.pi / 3 + f * 0.5,
          math.pi / 3 * (0.62 - f * 0.4),
          false,
          line(2.2, math.sin(math.pi * f)),
        );
      }
    }
    canvas
      ..drawCircle(Offset.zero, s * 0.4, fill())
      ..drawLine(Offset(-s * 0.62, -s * 0.62), Offset(s * 0.62, s * 0.62), line(s * 0.2));
  }

  /// Three round-bellied flames, the middle one with a bright heart.
  void _fire() {
    final up = spot.up, side = Offset(-up.dy, up.dx);
    void flame(double off, double high, double b, double lean, Paint paint) {
      Offset p(double u, double v) => at + side * (off + u) + up * v;
      final a = p(0, -s * 0.12), c = p(b * 1.5, 0), d = p(b * 1.1, high * 0.5), top = p(lean, high);
      final e = p(-b * 0.5, high * 0.62), f = p(-b * 1.7, high * 0.2);
      canvas.drawPath(
        Path()
          ..moveTo(a.dx, a.dy)
          ..cubicTo(c.dx, c.dy, d.dx, d.dy, top.dx, top.dy)
          ..cubicTo(e.dx, e.dy, f.dx, f.dy, a.dx, a.dy),
        paint,
      );
    }

    for (final i in const [-1, 1, 0]) {
      final high = s * (i == 0 ? 2.2 : 1.3) * (0.88 + 0.16 * math.sin(t * 9 + i * 2 + seed * 6));
      flame(i * s * 0.62, high, s * (i == 0 ? 0.62 : 0.42), math.sin(t * 6 + i) * s * 0.2, fill(i == 0 ? 1 : 0.8));
    }
    if (look != GlobeLook.night) {
      flame(0, s * (1 + 0.12 * math.sin(t * 11 + seed * 6)), s * 0.3, 0, fill(1, const Color(0xFFFFD76A)));
    }
  }

  void _drought() {
    final r = s * 2.1;
    canvas
      ..drawCircle(Offset.zero, r, fill(0.2))
      ..clipPath(Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: r)))
      ..scale(r)
      ..drawPath(_cracks, line(1.7 / r, 0.7 + 0.15 * math.sin(t * 0.8)));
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

/// Dry, cracked ground in a circle of one: a honeycomb gone crooked.
final _cracks = () {
  const cell = 0.36;
  Offset corner(int column, int row) {
    final shift = (column + row).isEven ? cell * 0.3 : -cell * 0.3, seed = column * 17.0 + row * 5;
    return Offset(
      column * cell * 0.87 + (_noise(seed) - 0.5) * cell * 0.5,
      row * cell * 1.5 + shift + (_noise(seed, 2) - 0.5) * cell * 0.5,
    );
  }

  final path = Path();
  void crack(Offset a, Offset b) => path
    ..moveTo(a.dx, a.dy)
    ..lineTo(b.dx, b.dy);
  for (var row = -3; row <= 3; row++) {
    for (var column = -5; column <= 5; column++) {
      crack(corner(column, row), corner(column + 1, row));
      if ((column + row).isEven) crack(corner(column, row), corner(column, row + 1));
    }
  }
  return path;
}();

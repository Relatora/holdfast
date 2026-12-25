/// A little moving picture for every kind of hazard: flames that lick, water
/// that rolls, a volcano that throws up lava.
///
/// Each is a few paths worked out from the time alone, so there is no
/// picture file and nothing to keep between frames. It loops without a seam:
/// everything moves a whole number of times a loop. It stays sharp at any
/// size, from a marker to the big warning. For hundreds of fires at once,
/// see crowd_layer.dart, which draws one flame and stamps it.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../hazards/hazard.dart';
import '../hazard_marker.dart' show HazardTypeStyle;
import 'scene_clock.dart';

/// How long the scenes take to come round again.
const sceneLoop = Duration(milliseconds: 2400);

/// The moment shown when nothing may move: chosen so that every scene reads
/// as what it is (the wave stands, the lava is in the air).
const stillScene = 0.3;

/// Paints [type]'s scene at [t] (0 to 1, round and round) in a circle of
/// [radius] around [center]. Without its [disc] only the thing itself is
/// drawn, on the bare map.
void paintHazardScene(
  Canvas canvas,
  Offset center,
  double radius,
  HazardType type,
  double t, {
  bool night = false,
  bool disc = true,
}) {
  canvas
    ..save()
    ..translate(center.dx, center.dy)
    ..scale(radius);
  final scene = _Scene(canvas, t, night: night, bare: !disc);
  if (disc) {
    canvas.clipPath(Path()..addOval(_unit));
    // Dark in every view, so the bright scene stands out from it; in night
    // vision nearly black.
    final sky = Color.lerp(type.color, const Color(0xFF05090C), night ? 0.94 : 0.74)!;
    final glow = Color.lerp(type.color, const Color(0xFF05090C), night ? 0.8 : 0.4)!;
    canvas.drawRect(
      _unit,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, 0.35),
          colors: [scene.tint(glow), scene.tint(sky)],
        ).createShader(_unit),
    );
  }
  scene.paint(type);
  if (disc) {
    // A bright rim parts the dark disc from a dark map; the disc itself
    // stands out from a light one.
    canvas.drawCircle(Offset.zero, 0.95, scene._line(Color.lerp(type.color, const Color(0xFFFFFFFF), 0.4)!, 0.1));
  }
  canvas.restore();
}

final _unit = Rect.fromCircle(center: Offset.zero, radius: 1);

/// [paintHazardScene] as a widget. It holds still unless told to be
/// [moving]; [phase] sets it apart from others like it.
class HazardScene extends StatelessWidget {
  const HazardScene(
    this.type, {
    super.key,
    required this.size,
    this.moving = false,
    this.phase = 0,
    this.night = false,
  });

  final HazardType type;
  final double size, phase;
  final bool moving, night;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _ScenePainter(type, phase, moving: moving && TickerMode.valuesOf(context).enabled, night: night),
  );
}

class _ScenePainter extends CustomPainter {
  _ScenePainter(this.type, this.phase, {required this.moving, required this.night})
    : super(repaint: moving ? SceneClock.instance : null);

  final HazardType type;
  final double phase;
  final bool moving, night;

  @override
  void paint(Canvas canvas, Size size) => paintHazardScene(
    canvas,
    size.center(Offset.zero),
    size.shortestSide / 2,
    type,
    moving ? SceneClock.instance.turn(sceneLoop, phase) : stillScene,
    night: night,
  );

  @override
  bool shouldRepaint(_ScenePainter old) =>
      old.type != type || old.phase != phase || old.moving != moving || old.night != night;
}

/// The drawing itself. The circle's radius is 1, and down is positive.
class _Scene {
  _Scene(this.canvas, this.t, {required this.night, required this.bare});

  final Canvas canvas;
  final double t;
  final bool night;

  /// Drawn on the bare map, without a disc behind it.
  final bool bare;

  static const _white = Color(0xFFF7FBF9), _ink = Color(0xFF0B1418);

  /// Night vision has one colour, so the picture has to stand out by
  /// brightness alone. How bright the eye finds a colour isn't enough: that
  /// makes pure red dim, and a flame would fade into its own disc. So half
  /// of it is how strong the colour is.
  Color tint(Color c) {
    if (!night) return c;
    final strong = math.max(c.r, math.max(c.g, c.b));
    final bright = math.pow(c.computeLuminance(), 1 / 2.2);
    final v = math.pow((strong + bright) / 2, 1.4).toDouble();
    return Color.from(alpha: c.a, red: v, green: v * 0.07, blue: 0);
  }

  Paint _fill(Color c, [double alpha = 1]) => Paint()..color = tint(c.withValues(alpha: c.a * alpha.clamp(0.0, 1.0)));

  Paint _line(Color c, double width, [double alpha = 1]) => _fill(c, alpha)
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  /// Swings between -1 and 1, [times] a loop.
  double _swing(int times, [double phase = 0]) => math.sin(2 * math.pi * (t * times + phase));

  /// Runs from 0 to 1, [times] a loop.
  double _run(double phase, [int times = 1]) => (t * times + phase) % 1.0;

  /// Fades in and out over a run, so nothing pops up or vanishes.
  static double _breath(double run) => math.sin(math.pi * run);

  /// For a ring that spreads and is gone: in quickly, out slowly.
  static double _ripple(double run) => math.min(1, run * 8) * (1 - run);

  void _dot(double x, double y, double r, Color c, [double alpha = 1]) =>
      canvas.drawCircle(Offset(x, y), r, _fill(c, alpha));

  void _box(double left, double top, double right, double bottom, Color c, [double corner = 0]) =>
      canvas.drawRRect(RRect.fromLTRBR(left, top, right, bottom, Radius.circular(corner)), _fill(c));

  void _shape(List<Offset> points, Color c, [double alpha = 1]) =>
      canvas.drawPath(Path()..addPolygon(points, true), _fill(c, alpha));

  void paint(HazardType type) => switch (type) {
    HazardType.fire => _fire(),
    HazardType.flood => _flood(),
    HazardType.roadBlocked => _roadBlocked(),
    HazardType.powerLines => _powerLines(),
    HazardType.gasLeak => _gasLeak(),
    HazardType.chemicalSpill => _chemicalSpill(),
    HazardType.structuralCollapse => _collapse(),
    HazardType.unrest => _unrest(),
    HazardType.contaminatedWater => _badWater(),
    HazardType.police => _police(),
    HazardType.peopleHurt => _peopleHurt(),
    HazardType.volcanicAsh => _ash(),
    HazardType.volcanicEruption => _eruption(),
    HazardType.earthquake => _earthquake(),
    HazardType.lava => _lava(),
    HazardType.tsunami => _tsunami(),
    HazardType.nuclearDetonation => _detonation(),
    HazardType.radiation => _radiation(),
    HazardType.leadDust => _leadDust(),
    HazardType.emp => _pulse(),
    HazardType.noInternet => _noInternet(),
    HazardType.trafficJam => _trafficJam(),
    HazardType.crash => _crash(),
    HazardType.stoppedVehicle => _stoppedVehicle(),
    HazardType.roadObject => _roadObject(),
    HazardType.roadworks => _roadworks(),
    HazardType.roadWeather => _roadWeather(),
    HazardType.other => _other(),
  };

  // ---- Fire ------------------------------------------------------------------

  static const _red = Color(0xFFFF4A12), _amber = Color(0xFFFF9A1F), _yellow = Color(0xFFFFE27A);

  /// One tongue of flame standing on ([x], [y]), its tip blown by [lean].
  void _flame(double x, double y, double w, double h, double lean, Color c, [double alpha = 1]) {
    final tip = Offset(x + lean, y - h);
    canvas.drawPath(
      Path()
        ..moveTo(x, y)
        ..cubicTo(x - w * 1.15, y, x - w * 1.2, y - h * 0.42, x - w * 0.42 + lean * 0.35, y - h * 0.64)
        ..quadraticBezierTo(x - w * 0.12 + lean * 0.6, y - h * 0.8, tip.dx, tip.dy)
        ..cubicTo(x + w * 0.3 + lean * 0.7, y - h * 0.74, x + w * 1.3, y - h * 0.5, x + w, y - h * 0.24)
        ..cubicTo(x + w * 0.88, y - h * 0.04, x + w * 0.4, y, x, y),
      _fill(c, alpha),
    );
  }

  void _fire() {
    if (bare) {
      // On the bare map: a dark edge, for pale ground.
      for (final (x, y, w, h) in const [(-0.36, 0.74, 0.27, 0.78), (0.38, 0.74, 0.25, 0.7), (0.0, 0.78, 0.47, 1.42)]) {
        _flame(x, y + 0.05, w + 0.07, h + 0.14, 0.12 * _swing(1) * (x == 0 ? 1 : 0), const Color(0xFF3B0A00), 0.6);
      }
    }
    for (final (x, phase) in const [(-0.34, 0.1), (0.36, 0.55), (0.04, 0.8)]) {
      final up = _run(phase);
      _dot(x + 0.09 * _swing(2, phase), 0.1 - up, 0.055 * (1 - up) + 0.02, _yellow, _breath(up));
    }
    _flame(-0.36, 0.74, 0.27, 0.78 + 0.13 * _swing(3, 0.2), -0.04 + 0.1 * _swing(2, 0.4), _red);
    _flame(0.38, 0.74, 0.25, 0.7 + 0.14 * _swing(3, 0.65), 0.05 + 0.1 * _swing(2, 0.1), _red);
    _flame(0, 0.78, 0.47, 1.42 + 0.12 * _swing(2), 0.12 * _swing(1) + 0.05 * _swing(3), _red);
    _flame(0.01, 0.76, 0.33, 0.98 + 0.13 * _swing(3, 0.3), 0.1 * _swing(2, 0.2), _amber);
    _flame(0, 0.74, 0.19, 0.56 + 0.1 * _swing(4, 0.6), 0.06 * _swing(3, 0.5), _yellow);
  }

  // ---- Water -----------------------------------------------------------------

  /// Water up to [y], its waves [high], rolling [times] a loop to the right.
  Path _water(double y, double high, int times, [double phase = 0]) {
    final path = Path()..moveTo(-1.1, 1.1);
    for (var x = -1.1; x <= 1.11; x += 0.1) {
      path.lineTo(x, y + high * math.sin(2 * math.pi * (x / 1.1 - t * times + phase)));
    }
    return path
      ..lineTo(1.1, 1.1)
      ..close();
  }

  void _flood() {
    canvas.drawPath(_water(0.12, 0.07, 1, 0.3), _fill(const Color(0xFF1B5FC4)));
    // A house, up to its windows, rocking.
    canvas
      ..save()
      ..translate(0, 0.05 * _swing(1, 0.2))
      ..rotate(0.05 * _swing(1));
    _box(-0.36, -0.18, 0.36, 0.6, const Color(0xFFF3E9DA));
    _shape(const [Offset(-0.52, -0.14), Offset(0, -0.64), Offset(0.52, -0.14)], const Color(0xFFE2603A));
    _box(-0.12, -0.06, 0.12, 0.14, _ink, 0.03);
    canvas.restore();
    canvas
      ..drawPath(_water(0.22, 0.08, 1), _fill(const Color(0xFF3D8BF2)))
      ..drawPath(_water(0.5, 0.07, 2, 0.4), _fill(const Color(0xFF8EC2FF), 0.75));
  }

  void _tsunami() {
    canvas.drawPath(_water(0.3, 0.05, 1, 0.5), _fill(const Color(0xFF04619A)));
    // The wave leans in and draws back; its curl rolls over.
    canvas
      ..save()
      ..translate(0.07 * _swing(1), 0.04 * _swing(1, 0.25));
    canvas
      ..drawPath(
        Path()
          ..moveTo(-1.3, 1.1)
          ..lineTo(-1.3, 0.1)
          ..cubicTo(-0.75, 0.05, -0.75, -0.78, 0.06, -0.72)
          ..cubicTo(0.62, -0.67, 0.72, -0.15, 0.42, 0.02)
          ..cubicTo(0.48, -0.28, 0.16, -0.4, -0.04, -0.22)
          ..cubicTo(-0.3, 0.02, -0.1, 0.55, 0.55, 0.62)
          ..lineTo(1.3, 0.66)
          ..lineTo(1.3, 1.1)
          ..close(),
        _fill(const Color(0xFF29A3E8)),
      )
      ..drawPath(
        Path()
          ..moveTo(-0.62, -0.12)
          ..cubicTo(-0.42, -0.58, -0.02, -0.72, 0.28, -0.56)
          ..cubicTo(0.55, -0.42, 0.56, -0.16, 0.42, 0.02),
        _line(_white, 0.13),
      );
    for (final phase in const [0.0, 0.33, 0.66]) {
      final fall = _run(phase);
      _dot(0.46 + 0.24 * fall, -0.12 + 0.62 * fall * fall, 0.075 * (1 - 0.5 * fall), _white, _breath(fall));
    }
    canvas
      ..restore()
      ..drawPath(_water(0.7, 0.06, 2), _fill(const Color(0xFFB9E4FF), 0.85));
  }

  void _badWater() {
    // A drop falls into murky water, and rings run out from it.
    final fall = _run(0), landed = fall > 0.55;
    canvas.drawPath(_water(0.3, 0.04, 1), _fill(const Color(0xFF1E8F7C)));
    if (landed) {
      final out = (fall - 0.55) / 0.45;
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(0, 0.42), width: 0.3 + 1.2 * out, height: 0.1 + 0.32 * out),
        _line(_white, 0.07, _ripple(out)),
      );
    }
    final y = landed ? -0.3 : -0.3 + 0.75 * math.pow(fall / 0.55, 2);
    final grow = landed ? math.sqrt((fall - 0.55) / 0.45) : 1.0;
    canvas
      ..save()
      ..translate(0, y.toDouble())
      ..scale(grow);
    canvas.drawPath(
      Path()
        ..moveTo(0, -0.52)
        ..cubicTo(0.12, -0.28, 0.36, -0.06, 0.36, 0.14)
        ..cubicTo(0.36, 0.4, 0.18, 0.5, 0, 0.5)
        ..cubicTo(-0.18, 0.5, -0.36, 0.4, -0.36, 0.14)
        ..cubicTo(-0.36, -0.06, -0.12, -0.28, 0, -0.52),
      _fill(const Color(0xFFB7E04A)),
    );
    // Not one to drink.
    canvas
      ..drawLine(const Offset(-0.13, 0.03), const Offset(0.13, 0.29), _line(_ink, 0.09))
      ..drawLine(const Offset(0.13, 0.03), const Offset(-0.13, 0.29), _line(_ink, 0.09))
      ..restore()
      ..drawPath(_water(0.66, 0.05, 2, 0.3), _fill(const Color(0xFF55C4A4), 0.8));
  }

  // ---- Roads, buildings and wires ----------------------------------------------

  void _roadBlocked() {
    _box(-0.52, -0.1, -0.4, 0.72, const Color(0xFFB9C4C8), 0.04);
    _box(0.4, -0.1, 0.52, 0.72, const Color(0xFFB9C4C8), 0.04);
    // Stripes run along the board.
    canvas
      ..save()
      ..clipRRect(RRect.fromLTRBR(-0.78, -0.22, 0.78, 0.26, const Radius.circular(0.08)));
    _box(-0.8, -0.24, 0.8, 0.28, _white);
    for (var i = -3; i < 4; i++) {
      final x = i * 0.42 + 0.42 * _run(0);
      _shape([
        Offset(x, 0.28),
        Offset(x + 0.21, 0.28),
        Offset(x + 0.43, -0.24),
        Offset(x + 0.22, -0.24),
      ], const Color(0xFFE8452C));
    }
    canvas.restore();
    // Two lamps, turn about.
    for (final (x, phase) in const [(-0.46, 0.0), (0.46, 0.5)]) {
      final lit = math.max(0.0, _swing(2, phase));
      _dot(x, -0.4, 0.14 + 0.2 * lit, const Color(0xFFFFC23D), 0.45 * lit);
      _dot(x, -0.4, 0.14, Color.lerp(const Color(0xFF8A5A00), const Color(0xFFFFE08A), lit)!);
    }
  }

  /// A car seen from the side, driving to the right, its wheels on
  /// ([x], [y]). About 0.9 long at a [size] of 1.
  void _car(double x, double y, Color c, {double size = 1, double lean = 0, double brake = 0}) {
    canvas
      ..save()
      ..translate(x, y)
      ..rotate(lean)
      ..scale(size);
    canvas.drawPath(
      Path()
        ..moveTo(-0.27, -0.3)
        ..lineTo(-0.16, -0.52)
        ..lineTo(0.12, -0.52)
        ..lineTo(0.26, -0.3)
        ..close(),
      _fill(Color.lerp(c, _white, 0.55)!),
    );
    _box(-0.46, -0.33, 0.46, -0.08, c, 0.08);
    for (final wheel in const [-0.25, 0.26]) {
      _dot(wheel, -0.07, 0.11, _ink);
      _dot(wheel, -0.07, 0.045, _white);
    }
    if (brake > 0) {
      _dot(-0.46, -0.22, 0.1 + 0.14 * brake, const Color(0xFFFF3B30), 0.5 * brake);
      _dot(-0.44, -0.22, 0.06, const Color(0xFFFF8A80), brake);
    }
    canvas.restore();
  }

  void _trafficJam() {
    // Two lanes that move up a car's length, brake and wait.
    double creep(double phase) {
      final run = _run(phase);
      return run < 0.6 ? Curves.easeInOut.transform(run / 0.6) : 1;
    }

    for (final (y, phase, size, paint) in const [
      (-0.06, 0.45, 0.62, Color(0xFF9FD4FF)), (0.56, 0.0, 0.86, Color(0xFFFFC94D)), //
    ]) {
      _box(-1, y - 0.02, 1, y + 0.05, const Color(0xFFB9C4C8));
      final gap = size * 1.12, moved = creep(phase);
      // Off the brake while it rolls, and back on by the end of it.
      final run = _run(phase), waits = run < 0.6 ? 1 - 0.7 * math.sin(run / 0.6 * math.pi) : 1.0;
      // All of a lane are painted alike, so one place on is the same picture.
      for (var i = -3; i < 3; i++) {
        _car((i + moved) * gap + gap / 2, y, paint, size: size, brake: waits);
      }
    }
  }

  void _crash() {
    final hit = _run(0), knock = math.exp(-7 * hit) * math.sin(hit * 40);
    _box(-1, 0.52, 1, 0.6, const Color(0xFFB9C4C8));
    _car(-0.42, 0.52, const Color(0xFFFFC94D), size: 0.95, lean: 0.12 + 0.05 * knock);
    canvas
      ..save()
      ..scale(-1, 1);
    _car(-0.42, 0.52, const Color(0xFF6FC3FF), size: 0.95, lean: 0.12 + 0.05 * knock);
    canvas.restore();
    // The bang, between them, and the smoke it leaves.
    for (final (x, phase) in const [(-0.08, 0.15), (0.1, 0.5), (0.0, 0.85)]) {
      final up = _run(phase);
      _dot(x + 0.14 * up, 0.1 - 0.8 * up, 0.09 + 0.16 * up, const Color(0xFFCDD6DA), 0.75 * _breath(up));
    }
    final flare = 0.42 + 0.1 * _swing(2);
    _shape([
      for (var i = 0; i < 16; i++)
        Offset.fromDirection(i * math.pi / 8 + 0.2, i.isEven ? flare : flare * 0.5) + const Offset(0, 0.12),
    ], const Color(0xFFFF8A1F));
    _shape([
      for (var i = 0; i < 16; i++)
        Offset.fromDirection(i * math.pi / 8 + 0.2, i.isEven ? flare * 0.58 : flare * 0.3) + const Offset(0, 0.12),
    ], _yellow);
  }

  void _stoppedVehicle() {
    _box(-1, 0.5, 1, 0.58, const Color(0xFFB9C4C8));
    _car(0.2, 0.5, const Color(0xFFE6E9F5), size: 1.25);
    // All its indicators at once, and the triangle set out behind it.
    final lit = math.max(0.0, _swing(3));
    for (final x in const [-0.36, 0.76]) {
      _dot(x, 0.2, 0.1 + 0.16 * lit, const Color(0xFFFFA726), 0.55 * lit);
      _dot(x, 0.2, 0.07, Color.lerp(const Color(0xFF8A5A00), const Color(0xFFFFE08A), lit)!);
    }
    canvas.drawPath(
      Path()..addPolygon(const [Offset(-0.66, 0.02), Offset(-0.46, 0.42), Offset(-0.86, 0.42)], true),
      _line(const Color(0xFFFF5A46), 0.11),
    );
  }

  void _roadObject() {
    // The road runs towards you, and there is a crate on it.
    _shape(const [Offset(-0.24, -0.7), Offset(0.24, -0.7), Offset(1, 1.05), Offset(-1, 1.05)], const Color(0xFF5E6A70));
    for (var i = 0; i < 4; i++) {
      final near = (i + _run(0)) / 4, deep = near * near;
      final y = -0.7 + 1.75 * deep, w = 0.025 + 0.07 * deep;
      _box(-w, y, w, y + 0.06 + 0.22 * deep, _white);
    }
    final hop = 0.05 * _swing(2).abs();
    canvas
      ..save()
      ..translate(0, 0.14 - hop)
      ..rotate(-0.12);
    _box(-0.4, -0.38, 0.4, 0.34, const Color(0xFFE3A35B), 0.04);
    for (final y in const [-0.17, 0.1]) {
      canvas.drawLine(Offset(-0.4, y), Offset(0.4, y), _line(const Color(0xFF8A5A2B), 0.05));
    }
    canvas
      ..drawLine(const Offset(-0.33, 0.27), const Offset(0.33, -0.31), _line(const Color(0xFF8A5A2B), 0.08))
      ..restore();
  }

  void _roadworks() {
    _box(-1, 0.56, 1, 0.64, const Color(0xFFB9C4C8));
    void cone(double x, double size, double lean) {
      canvas
        ..save()
        ..translate(x, 0.56)
        ..rotate(lean)
        ..scale(size);
      _shape(const [Offset(-0.1, -1), Offset(0.1, -1), Offset(0.36, 0), Offset(-0.36, 0)], const Color(0xFFFF6D1F));
      _shape(const [Offset(-0.18, -0.7), Offset(0.18, -0.7), Offset(0.235, -0.5), Offset(-0.235, -0.5)], _white);
      _shape(const [Offset(-0.27, -0.36), Offset(0.27, -0.36), Offset(0.31, -0.18), Offset(-0.31, -0.18)], _white);
      _box(-0.48, -0.08, 0.48, 0.04, const Color(0xFFFF6D1F), 0.03);
      canvas.restore();
    }

    cone(0.46, 0.72, -0.03 * _swing(1, 0.3));
    cone(-0.18, 1.08, 0.03 * _swing(1));
    // The lamp on the front one.
    final lit = math.max(0.0, _swing(2));
    _dot(-0.18, -0.6, 0.14 + 0.2 * lit, const Color(0xFFFFC23D), 0.45 * lit);
    _dot(-0.18, -0.6, 0.13, Color.lerp(const Color(0xFFB87A00), const Color(0xFFFFE9A8), lit)!);
  }

  void _roadWeather() {
    // Snow and rain out of one cloud, and the track of a car that slid.
    for (final (x, phase, snow) in const [
      (-0.5, 0.0, true), (-0.2, 0.45, false), (0.08, 0.2, true), (0.36, 0.7, false), (0.56, 0.35, true), //
    ]) {
      final fall = _run(phase), at = Offset(x - 0.12 * fall, -0.1 + 0.72 * fall), seen = _breath(fall);
      if (snow) {
        for (var i = 0; i < 3; i++) {
          final arm = Offset.fromDirection(i * math.pi / 3 + 2 * fall, 0.12);
          canvas.drawLine(at - arm, at + arm, _line(_white, 0.05, seen));
        }
      } else {
        canvas.drawLine(at, at + const Offset(-0.05, 0.16), _line(const Color(0xFF8ED4F5), 0.07, seen));
      }
    }
    final sway = 0.04 * _swing(1);
    for (final (x, y, r) in const [(-0.36, -0.32, 0.27), (0.0, -0.46, 0.35), (0.38, -0.3, 0.25)]) {
      _dot(x + sway, y, r, const Color(0xFFDCE9F0));
    }
    _box(-0.6 + sway, -0.34, 0.62 + sway, -0.05, const Color(0xFFDCE9F0), 0.14);
    canvas.drawPath(
      Path()
        ..moveTo(-0.62, 0.76)
        ..cubicTo(-0.3, 0.5, -0.1, 0.95, 0.14, 0.72)
        ..cubicTo(0.32, 0.56, 0.46, 0.8, 0.66, 0.66),
      _line(const Color(0xFF8ED4F5), 0.09),
    );
  }

  void _powerLines() {
    // A pole pushed over, and its wire snapping about.
    canvas
      ..save()
      ..rotate(-0.16 + 0.02 * _swing(3));
    _box(-0.42, -0.85, -0.3, 1.1, const Color(0xFFB08A66), 0.03);
    _box(-0.72, -0.66, 0, -0.55, const Color(0xFFB08A66), 0.03);
    canvas.restore();
    final whip = 0.09 * _swing(2), end = Offset(0.26 + whip, 0.36);
    canvas.drawPath(
      Path()
        ..moveTo(-0.12, -0.6)
        ..cubicTo(0.3, -0.5, 0.05 + whip, 0, end.dx, end.dy),
      _line(const Color(0xFFDDE6EA), 0.07),
    );
    // Under two flashes a second: faster can set off a seizure.
    final flash = 0.25 + 0.75 * math.pow(0.5 + 0.5 * _swing(4), 3);
    _dot(end.dx, end.dy, 0.42, const Color(0xFFFFE85C), 0.3 * flash);
    canvas
      ..save()
      ..translate(end.dx + 0.1, end.dy + 0.02)
      ..rotate(0.2 * _swing(4));
    _shape(
      const [
        Offset(0.1, -0.4), Offset(-0.18, 0.08), Offset(0.0, 0.08), //
        Offset(-0.08, 0.46), Offset(0.24, -0.08), Offset(0.05, -0.08),
      ],
      const Color(0xFFFFE85C),
      0.45 + 0.55 * flash,
    );
    canvas.restore();
  }

  void _collapse() {
    // A block that shudders, leans and sheds bits.
    final shake = 0.025 * _swing(6);
    canvas
      ..save()
      ..translate(shake, 0.7)
      ..rotate(0.1 + 0.05 * _swing(1));
    _box(-0.38, -1.2, 0.34, 0.1, const Color(0xFFD9C3B4), 0.03);
    for (final y in const [-1.04, -0.74, -0.44]) {
      for (final x in const [-0.24, 0.06]) {
        _box(x, y, x + 0.16, y + 0.17, _ink, 0.02);
      }
    }
    canvas
      ..drawPath(
        Path()
          ..moveTo(0.34, -0.95)
          ..lineTo(0.12, -0.78)
          ..lineTo(0.24, -0.6)
          ..lineTo(-0.02, -0.36)
          ..lineTo(0.1, -0.18)
          ..lineTo(-0.1, 0.05),
        _line(_ink, 0.05),
      )
      ..restore();
    for (final (x, phase, size) in const [(0.48, 0.0, 0.11), (0.62, 0.4, 0.08), (0.4, 0.7, 0.07)]) {
      final fall = _run(phase);
      canvas
        ..save()
        ..translate(x + 0.1 * fall, -0.5 + 1.5 * fall * fall)
        ..rotate(5 * fall);
      // It breaks off small, and is gone behind the rubble.
      final r = size * math.min(1, fall * 6);
      _box(-r, -r, r, r, const Color(0xFFBCA18F));
      canvas.restore();
    }
    for (final (x, r, phase) in const [(-0.5, 0.24, 0.1), (0.0, 0.3, 0.5), (0.5, 0.26, 0.8)]) {
      _dot(x, 0.82, r + 0.05 * _swing(1, phase), const Color(0xFFA58E80));
    }
  }

  // ---- In the air ----------------------------------------------------------------

  /// A round cloud, [size] across the middle.
  void _cloud(double x, double y, double size, Color c, [double alpha = 1]) {
    canvas.drawPath(
      Path()
        ..addOval(Rect.fromCircle(center: Offset(x - size * 0.5, y + size * 0.08), radius: size * 0.36))
        ..addOval(Rect.fromCircle(center: Offset(x, y - size * 0.12), radius: size * 0.48))
        ..addOval(Rect.fromCircle(center: Offset(x + size * 0.5, y + size * 0.1), radius: size * 0.34))
        ..addRRect(
          RRect.fromLTRBR(
            x - size * 0.84,
            y + size * 0.04,
            x + size * 0.82,
            y + size * 0.44,
            Radius.circular(size * 0.2),
          ),
        ),
      _fill(c, alpha),
    );
  }

  void _gasLeak() {
    _box(-1.1, 0.42, 1.1, 0.72, const Color(0xFFD7DEE2));
    _box(-0.3, 0.34, -0.14, 0.8, const Color(0xFF9FB0B8), 0.03);
    _box(0.14, 0.34, 0.3, 0.8, const Color(0xFF9FB0B8), 0.03);
    // It hisses out of the crack, spreading as it climbs.
    for (var i = 0; i < 5; i++) {
      final up = _run(i / 5);
      _dot(0.32 * up * _swing(1, i * 0.37), 0.36 - 1.2 * up, 0.1 + 0.26 * up, const Color(0xFFD9A8FF), 0.85 * (1 - up));
    }
    canvas.drawPath(
      Path()
        ..moveTo(-0.07, 0.42)
        ..lineTo(0.02, 0.55)
        ..lineTo(-0.03, 0.6)
        ..lineTo(0.06, 0.72),
      _line(_ink, 0.06),
    );
  }

  void _chemicalSpill() {
    final flask = Path()
      ..moveTo(-0.16, -0.72)
      ..lineTo(-0.16, -0.24)
      ..lineTo(-0.58, 0.5)
      ..quadraticBezierTo(-0.66, 0.74, -0.42, 0.74)
      ..lineTo(0.42, 0.74)
      ..quadraticBezierTo(0.66, 0.74, 0.58, 0.5)
      ..lineTo(0.16, -0.24)
      ..lineTo(0.16, -0.72);
    canvas
      ..drawPath(flask, _fill(_white, 0.16))
      ..save()
      ..clipPath(flask)
      ..drawPath(_water(0.16, 0.05, 1), _fill(const Color(0xFF52E07F)));
    for (final (x, phase, r) in const [(-0.22, 0.0, 0.08), (0.2, 0.35, 0.1), (0.0, 0.7, 0.06)]) {
      final up = _run(phase);
      _dot(x, 0.72 - 0.56 * up, r, _white, 0.85 * _breath(up));
    }
    canvas
      ..restore()
      ..drawPath(flask, _line(_white, 0.09))
      ..drawLine(const Offset(-0.26, -0.74), const Offset(0.26, -0.74), _line(_white, 0.12));
    for (final (x, phase) in const [(-0.05, 0.2), (0.08, 0.7)]) {
      final up = _run(phase);
      _dot(x + 0.08 * _swing(1, phase), -0.2 - 0.75 * up, 0.05 + 0.06 * up, const Color(0xFF8CF5AC), _breath(up));
    }
  }

  void _ash() {
    for (final (x, phase) in const [(-0.5, 0.0), (-0.18, 0.55), (0.12, 0.25), (0.42, 0.8), (0.62, 0.4)]) {
      final fall = _run(phase);
      _dot(x + 0.09 * _swing(1, phase), 0.1 + 0.85 * fall, 0.065, const Color(0xFFDCE4E8), _breath(fall));
    }
    _cloud(-0.2 + 0.07 * _swing(1, 0.4), -0.34, 0.6, const Color(0xFF6E838E));
    _cloud(0.12 + 0.07 * _swing(1), -0.12, 0.72, const Color(0xFFB4C2C9));
  }

  void _leadDust() {
    // Motes settling on the ground, twinkling as they turn.
    for (var i = 0; i < 11; i++) {
      final phase = (i * 0.618) % 1.0, x = -0.78 + 1.56 * ((i * 0.37 + 0.15 * (i % 2)) % 1.0);
      final fall = _run(phase);
      final r = 0.05 + 0.035 * (i % 3);
      _dot(x + 0.1 * _swing(1, phase), -0.85 + 1.45 * fall, r, const Color(0xFFC3D6EA), _breath(fall));
    }
    canvas.drawPath(
      Path()
        ..moveTo(-1.1, 1.1)
        ..lineTo(-1.1, 0.72)
        ..quadraticBezierTo(-0.5, 0.5, 0, 0.6)
        ..quadraticBezierTo(0.6, 0.72, 1.1, 0.54)
        ..lineTo(1.1, 1.1)
        ..close(),
      _fill(const Color(0xFF8FA9C4)),
    );
  }

  // ---- The ground ------------------------------------------------------------------

  void _eruption() {
    for (var i = 0; i < 4; i++) {
      final up = _run(i / 4);
      _dot(
        0.16 * up + 0.12 * up * _swing(1, i * 0.4),
        -0.16 - 0.8 * up,
        0.16 + 0.24 * up,
        const Color(0xFF6B6260),
        0.9 * (1 - up),
      );
    }
    // Lava thrown up, coming down either side.
    for (final (reach, high, phase) in const [
      (-0.55, 0.75, 0.0), (0.5, 0.85, 0.3), (-0.26, 0.95, 0.55), (0.28, 0.7, 0.8), (0.04, 0.9, 0.15), //
    ]) {
      final go = _run(phase, 2);
      _dot(reach * go, -0.16 - high * 4 * go * (1 - go) * 0.78 + 0.5 * go * go, 0.085, Color.lerp(_yellow, _red, go)!);
    }
    _shape(const [
      Offset(-1.0, 1.0), Offset(-0.24, -0.14), Offset(-0.1, -0.06), //
      Offset(0.08, -0.08), Offset(0.24, -0.16), Offset(1.0, 1.0),
    ], const Color(0xFF7B4B3A));
    final glow = 0.5 + 0.5 * _swing(2);
    canvas
      ..drawPath(
        Path()
          ..moveTo(-0.16, -0.1)
          ..lineTo(0.17, -0.12)
          ..quadraticBezierTo(0.06, 0.2, 0.2, 0.42)
          ..quadraticBezierTo(0.3, 0.7, 0.2, 1)
          ..lineTo(-0.04, 1)
          ..quadraticBezierTo(0.08, 0.6, -0.04, 0.4)
          ..quadraticBezierTo(-0.16, 0.2, -0.16, -0.1),
        _fill(Color.lerp(_red, _amber, glow)!),
      )
      ..drawLine(const Offset(-0.15, -0.1), const Offset(0.15, -0.11), _line(_yellow, 0.09));
  }

  void _lava() {
    // Ropes of lava creeping downhill between dark rock.
    _box(-1.1, -1.1, 1.1, 1.1, const Color(0xFFC9300A));
    for (final (x, wide, phase, c) in const [
      (-0.45, 0.24, 0.0, _amber), (0.12, 0.3, 0.4, _yellow), (0.6, 0.2, 0.7, _amber), //
    ]) {
      final path = Path();
      for (var y = -1.2; y <= 1.21; y += 0.2) {
        final at = x + 0.12 * math.sin(2 * math.pi * (y / 1.2 - t + phase));
        y == -1.2 ? path.moveTo(at, y) : path.lineTo(at, y);
      }
      canvas.drawPath(path, _line(c, wide));
    }
    for (final (x, y, r) in const [
      (-0.85, -0.2, 0.3),
      (-0.14, -0.5, 0.2),
      (0.4, 0.42, 0.22),
      (-0.2, 0.6, 0.18),
      (0.86, -0.5, 0.26),
    ]) {
      final down = (y + 1.4 + 2.8 * t) % 2.8 - 1.4;
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x, down), width: r * 2, height: r * 1.4),
        _fill(const Color(0xFF3A1A12)),
      );
    }
  }

  void _earthquake() {
    // The needle's trace runs by, calm but for the shock in the middle.
    double shake(double x) {
      final swell = math.exp(-8 * x * x);
      return swell * 0.62 * math.sin(2 * math.pi * (x * 2.6 + t * 3)) + 0.03 * math.sin(2 * math.pi * (x * 3 + t));
    }

    canvas
      ..save()
      ..translate(0.03 * _swing(7), 0);
    for (final y in const [-0.5, 0.5]) {
      canvas.drawLine(Offset(-1, y), Offset(1, y), _line(_white, 0.03, 0.25));
    }
    final trace = Path()..moveTo(-1.1, shake(-1.1));
    for (var x = -1.06; x <= 1.1; x += 0.04) {
      trace.lineTo(x, shake(x));
    }
    canvas
      ..drawPath(trace, _line(const Color(0xFFFFC98A), 0.12))
      ..restore();
  }

  // ---- Nuclear -----------------------------------------------------------------------

  void _detonation() {
    final heat = 0.5 + 0.5 * _swing(2);
    _dot(0, -0.24, 0.86 + 0.06 * _swing(1), const Color(0xFFFF7A2E), 0.35);
    _shape([
      const Offset(-0.15, -0.1), const Offset(0.15, -0.1), //
      const Offset(0.2, 0.5), const Offset(0.42, 0.8), const Offset(-0.42, 0.8), const Offset(-0.2, 0.5),
    ], const Color(0xFFFFB25C));
    // The cap turns in on itself.
    for (final (x, y, r, phase) in const [
      (-0.42, -0.24, 0.26, 0.0),
      (0.42, -0.24, 0.26, 0.5),
      (-0.22, -0.5, 0.3, 0.3),
      (0.22, -0.5, 0.3, 0.8),
      (0.0, -0.3, 0.32, 0.6), //
    ]) {
      _dot(x, y + 0.03 * _swing(1, phase), r + 0.03 * _swing(1, phase + 0.25), const Color(0xFFFF8A3C));
    }
    for (final (x, y, r) in const [(-0.2, -0.42, 0.17), (0.18, -0.46, 0.15), (0.0, -0.24, 0.16)]) {
      _dot(x, y, r + 0.05 * heat, _yellow, 0.6 + 0.4 * heat);
    }
    final out = _run(0);
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(0, 0.76), width: 0.6 + 1.6 * out, height: 0.14 + 0.3 * out),
      _line(_white, 0.07, _ripple(out)),
    );
  }

  void _radiation() {
    const yellow = Color(0xFFFFE14A);
    final out = _run(0);
    canvas.drawCircle(Offset.zero, 0.3 + 0.75 * out, _line(yellow, 0.07, _ripple(out)));
    canvas
      ..save()
      // A third of a turn brings the sign back onto itself.
      ..rotate(2 * math.pi / 3 * t);
    for (var i = 0; i < 3; i++) {
      canvas.drawPath(
        Path()
          ..moveTo(0, 0)
          ..arcTo(
            Rect.fromCircle(center: Offset.zero, radius: 0.74),
            2 * math.pi / 3 * i - 2 * math.pi / 3,
            math.pi / 3,
            false,
          )
          ..close(),
        _fill(yellow),
      );
    }
    canvas.restore();
    _dot(0, 0, 0.24, const Color(0xFF2A2400));
    _dot(0, 0, 0.14 + 0.02 * _swing(2), yellow);
  }

  /// A burst high over a town, and the windows go out as its ring passes.
  void _pulse() {
    const flash = Color(0xFFFF9AE6);
    final out = _run(0);
    for (final phase in const [0.0, 0.5]) {
      final run = _run(phase);
      canvas.drawCircle(const Offset(0, -0.56), 0.16 + 1.5 * run, _line(flash, 0.08, _ripple(run)));
    }
    final burst = 0.5 + 0.5 * _swing(2, 0.25);
    _dot(0, -0.56, 0.24 + 0.08 * burst, flash, 0.5);
    _dot(0, -0.56, 0.14 + 0.03 * burst, _white);
    // Lit, then dark from the nearest roof down, then a flicker and lit.
    bool lit(double y) => out < 0.12 + 0.25 * y || out > 0.86 || (out > 0.76 && out < 0.8);
    for (final (left, top, right) in const [(-0.66, 0.2, -0.26), (-0.2, 0.0, 0.2), (0.26, 0.28, 0.66)]) {
      _box(left, top, right, 1.1, const Color(0xFF9FB2C6), 0.04);
      for (var y = top + 0.1; y < 0.72; y += 0.2) {
        for (final x in [left + 0.07, right - 0.17]) {
          _box(x, y, x + 0.1, y + 0.11, lit(y) ? const Color(0xFFFFE27A) : const Color(0xFF1A2430));
        }
      }
    }
  }

  // ---- People ----------------------------------------------------------------------------

  void _unrest() {
    for (final (x, y, c, phase) in const [
      (-0.48, 0.2, Color(0xFFE9B8AE), 0.0), (0.48, 0.2, Color(0xFFE9B8AE), 0.35), (0.0, 0.1, _white, 0.7), //
    ]) {
      final jump = -0.13 * _swing(2, phase).abs();
      canvas
        ..save()
        ..translate(x, y + jump);
      final wave = 0.12 * _swing(2, phase + 0.2);
      canvas.drawLine(const Offset(0.2, 0.3), Offset(0.3 + wave, -0.38), _line(c, 0.09));
      if (x == 0) {
        canvas
          ..save()
          ..translate(0.3 + wave, -0.5)
          ..rotate(wave);
        _box(-0.28, -0.2, 0.24, 0.14, const Color(0xFFFFD24A), 0.04);
        canvas.restore();
      }
      _dot(0, 0, 0.2, c);
      _box(-0.28, 0.26, 0.28, 1.3, c, 0.2);
      canvas.restore();
    }
  }

  /// A beacon: a red dome on a black foot, and in it a lamp whose mirror
  /// turns. Its light sweeps round, so each ray is brightest as it passes.
  void _police() {
    const lamp = Offset(0, 0.1), glow = Color(0xFFFF4A35), hot = Color(0xFFFFEFD2);
    // Once round a loop, its light passing twice: under one flash a second,
    // well short of a strobe.
    final turn = 2 * math.pi * t;
    for (var i = 0; i < 9; i++) {
      final angle = math.pi * (1 + i / 8);
      // The mirror throws light two ways, so a ray is lit twice a turn.
      final lit = math.pow(math.cos((angle - turn) % math.pi - math.pi / 2).abs(), 3).toDouble();
      final way = Offset(math.cos(angle), math.sin(angle)), side = Offset(-way.dy, way.dx);
      final near = lamp + way * 0.56, far = lamp + way * (0.86 + 0.3 * lit);
      _shape([
        near - side * 0.035,
        far - side * (0.07 + 0.05 * lit),
        far + side * (0.07 + 0.05 * lit),
        near + side * 0.035,
      ], Color.lerp(glow, hot, 0.75 * lit)!, 0.3 + 0.7 * lit);
    }
    // The dome, narrower at the top and rounded.
    final dome = Path()
      ..moveTo(-0.46, 0.46)
      ..lineTo(-0.37, -0.2)
      ..quadraticBezierTo(-0.35, -0.38, -0.16, -0.4)
      ..lineTo(0.16, -0.4)
      ..quadraticBezierTo(0.35, -0.38, 0.37, -0.2)
      ..lineTo(0.46, 0.46)
      ..close();
    canvas
      ..drawPath(dome, _fill(const Color(0xFFD3121B)))
      ..save()
      ..clipPath(dome);
    // The mirror seen turning: wide from the front, thin from the side.
    final facing = math.cos(turn - math.pi / 2).abs();
    canvas.drawOval(
      Rect.fromCenter(center: lamp, width: 0.14 + 0.5 * facing, height: 0.58),
      _fill(const Color(0xFFFF6A55), 0.55 + 0.45 * facing),
    );
    _dot(lamp.dx, lamp.dy, 0.17 + 0.07 * facing, const Color(0xFFFFB59A));
    _dot(lamp.dx, lamp.dy, 0.1 + 0.04 * facing, hot);
    canvas
      ..restore()
      ..drawLine(const Offset(-0.27, -0.14), const Offset(-0.32, 0.26), _line(_white, 0.06, 0.55));
    // The foot, with a pale edge that parts it from a dark disc.
    _box(-0.6, 0.42, 0.6, 0.76, const Color(0xFFDCE3EC), 0.1);
    _box(-0.55, 0.47, 0.55, 0.71, _ink, 0.06);
  }

  void _noInternet() {
    // A signal that goes out one arc after the other and finds nobody, and
    // the stroke through it.
    const signal = Color(0xFFC9CCFF), stroke = Color(0xFFFF8A73);
    const low = Offset(0, 0.5);
    _dot(low.dx, low.dy, 0.13, signal);
    for (var i = 1; i <= 3; i++) {
      final lit = _breath(((_run(0, 2) * 1.6 - i * 0.2).clamp(0.0, 1.0)));
      canvas.drawArc(
        Rect.fromCircle(center: low, radius: 0.33 * i),
        -math.pi * 0.75,
        math.pi * 0.5,
        false,
        _line(signal, 0.13, 0.35 + 0.65 * lit),
      );
    }
    canvas
      ..drawLine(const Offset(-0.52, -0.5), const Offset(0.52, 0.6), _line(_ink, 0.26))
      ..drawLine(const Offset(-0.52, -0.5), const Offset(0.52, 0.6), _line(stroke, 0.13));
  }

  void _peopleHurt() {
    // A cross that beats like a heart: two quick knocks and a rest.
    double knock(double at) => math.exp(-220 * math.pow(_run(0, 2) - at, 2));
    final beat = knock(0.2) + 0.6 * knock(0.42);
    canvas.drawCircle(Offset.zero, 0.55 + 0.42 * _run(0.8, 2), _line(_white, 0.06, 0.7 * _ripple(_run(0.8, 2))));
    canvas
      ..save()
      ..scale(1 + 0.14 * beat);
    _box(-0.19, -0.56, 0.19, 0.56, _white, 0.07);
    _box(-0.56, -0.19, 0.56, 0.19, _white, 0.07);
    canvas.restore();
  }

  void _other() {
    final throb = 1 + 0.06 * _swing(2);
    canvas
      ..save()
      ..translate(0, 0.08)
      ..scale(throb);
    canvas.drawPath(
      Path()..addPolygon(const [Offset(0, -0.62), Offset(0.62, 0.46), Offset(-0.62, 0.46)], true),
      _line(const Color(0xFFFFD24A), 0.2),
    );
    _shape(const [Offset(0, -0.62), Offset(0.62, 0.46), Offset(-0.62, 0.46)], const Color(0xFFFFD24A));
    _box(-0.07, -0.3, 0.07, 0.12, _ink, 0.06);
    _dot(0, 0.29, 0.09, _ink);
    canvas.restore();
  }
}

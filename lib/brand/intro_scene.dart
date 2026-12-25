/// The moving picture behind the intro: what Holdfast is for, in six seconds
/// and without a word.
///
/// 1. The Earth at night, lit by its cities and what they send each other.
/// 2. The lights go out, one region after another: the internet is down.
/// 3. People report what they see. A fire, a flood, a storm: each lights up
///    in its place, and the towns around it learn of it.
/// 4. The reports run together into one light, and the Earth itself closes
///    around it as the cage of the app's icon, with the sun behind it like an
///    eclipse. It lands in a burst of light.
///
/// Everything is worked out from the time alone, with the outlines that the
/// command centre's globe has too, so there is no picture or film to ship.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../centre/globe/globe_paths.dart';
import '../centre/globe/globe_view.dart';
import '../centre/globe/world_outline.dart';
import '../hazards/hazard.dart';
import '../map/scenes/hazard_scene.dart';
import 'holdfast_mark.dart';

/// When things happen, in seconds.
abstract final class IntroTimes {
  static const outage = 1.5, reports = 2.35, gather = 3.5, landing = 4.25, end = 6.0;
}

/// How far a part of the story from [start] to [end] is at [t], eased.
double beat(double t, double start, double end, [Curve curve = Curves.easeOutCubic]) =>
    curve.transform(((t - start) / (end - start)).clamp(0.0, 1.0));

class IntroScenePainter extends CustomPainter {
  IntroScenePainter({
    required this.t,
    required this.world,
    required this.mark,
    required this.home,
    this.dim = false,
    super.repaint,
  });

  /// Seconds since the start.
  final double t;

  /// Null until it has been read: then the Earth has no land yet.
  final WorldOutline? world;

  /// Where the mark stands, for the Earth to land on. Asked while painting,
  /// when everything has its place.
  final Rect? Function() mark;

  /// The longitude to start from: roughly the person's own, by their clock.
  final double home;

  /// Without the bright flash, for eyes that are used to the dark.
  final bool dim;

  static const _light = Color(0xFFFFE6A8), _white = Color(0xFFFFF8E8);

  double get _since => t - IntroTimes.landing;
  bool get _landed => _since >= 0;

  @override
  void paint(Canvas canvas, Size size) {
    final at = mark();
    if (at == null || size.isEmpty) return;
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    _stars(canvas, size);
    _landed ? _afterLanding(canvas, size, at) : _earth(canvas, size, at);
    canvas.restore();
  }

  @override
  bool shouldRepaint(IntroScenePainter old) => old.t != t || old.world != world || old.home != home || old.dim != dim;

  /// The same "random" number between 0 and 1 for the same [i], every time.
  static double _chance(num i) {
    final v = math.sin(i * 127.1 + 11.7) * 43758.5453;
    return v - v.floorToDouble();
  }

  void _stars(Canvas canvas, Size size) {
    // Fainter in the end, behind the words.
    final up = beat(t, 0, 0.8) * (1 - 0.6 * beat(t, IntroTimes.landing, IntroTimes.landing + 1)), paint = Paint();
    for (var i = 0; i < 120; i++) {
      final far = _chance(i + 0.3);
      // The near ones drift a little more, which makes the sky deep.
      final x = (_chance(i) * 1.1 - 0.02 * far * math.min(t, IntroTimes.landing)) % 1.0;
      final twinkle = 0.7 + 0.3 * math.sin(t * (1.5 + 2 * far) + i);
      paint.color = Color.lerp(
        const Color(0xFFBFE3E0),
        _white,
        far,
      )!.withValues(alpha: (0.12 + 0.5 * far * far) * twinkle * up);
      canvas.drawCircle(Offset(x * size.width, _chance(i + 500) * size.height), 0.5 + 1.0 * far * far, paint);
    }
  }

  // ---- The Earth ---------------------------------------------------------------

  void _earth(Canvas canvas, Size size, Rect mark) {
    final cageAt = mark.topLeft + Offset(HoldfastMarkPainter.middle.dx, HoldfastMarkPainter.middle.dy) * mark.width;
    final cageRadius = HoldfastMarkPainter.radius * mark.width;

    // Close over the horizon first; then back, until all of it is in sight;
    // then into the cage.
    final back = beat(t, 0, 2.5, Curves.easeInOutCubic);
    final k = beat(t, IntroTimes.gather, IntroTimes.landing, Curves.easeInOutCubic);
    final near = math.max(size.width * 0.62, size.height * 0.5);
    final whole = math.min(size.width * 0.48, size.height * 0.36);
    final r = ui.lerpDouble(ui.lerpDouble(near, whole, back), cageRadius, k)!;
    final center = Offset.lerp(
      Offset.lerp(Offset(size.width / 2, size.height * 0.36 + near), Offset(size.width / 2, size.height * 0.44), back),
      cageAt,
      k,
    )!;
    // GlobeView puts its globe in the middle of a screen of its own.
    const side = 200.0;
    final view = GlobeView(
      size: const Size.square(side),
      lon: home - 34 + 13 * t + 150 * k * k,
      lat: 24 - 8 * back,
      zoom: r / (side * 0.455),
    );
    final shown = beat(t, 0, 0.7), power = 1 - beat(t, IntroTimes.outage, IntroTimes.outage + 1);

    // The sun comes up behind it as the light gathers.
    final sun = beat(t, IntroTimes.gather - 0.25, IntroTimes.landing, Curves.easeInCubic);
    if (sun > 0) {
      _halo(canvas, center, r, r * (1.5 + 1.2 * sun), _light, 0.9 * sun);
      _rays(canvas, center, r * 0.98, r * (1.7 + 1.6 * sun), 0.6 * sun);
    }
    _halo(canvas, center, r, r * 1.16, MarkColors.contour, (0.22 + 0.4 * power) * shown * (1 - k));

    canvas
      ..save()
      ..translate(center.dx - side / 2, center.dy - side / 2);
    final ball = Rect.fromCircle(center: view.middle, radius: r);
    canvas.drawOval(
      ball,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.3, -0.55),
          radius: 0.95,
          colors: [
            Color.lerp(const Color(0xFF081319), const Color(0xFF103039), power)!.withValues(alpha: shown),
            const Color(0xFF05090C).withValues(alpha: shown),
          ],
        ).createShader(ball),
    );
    if (1 - k > 0.01) {
      canvas
        ..save()
        ..clipPath(Path()..addOval(ball));
      _ground(canvas, view, power, shown * (1 - k));
      canvas.restore();
      _network(canvas, view, 1 - k, shown);
      _reports(canvas, view, size, 1 - k);
    }
    if (k > 0) _cage(canvas, view.middle, r, k, mark.width);
    canvas.restore();
    if (k > 0) _gathering(canvas, center, r, k);
  }

  static final _grid = [
    for (var lon = -180; lon < 180; lon += 20) OutlineLine([lon.toDouble(), -80, lon.toDouble(), 80]),
    for (var lat = -60; lat <= 60; lat += 20) OutlineLine([-180, lat.toDouble(), 180, lat.toDouble()]),
  ];

  void _ground(Canvas canvas, GlobeView view, double power, double alpha) {
    final fine = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 0.7
      ..color = MarkColors.contour.withValues(alpha: 0.13 * alpha);
    canvas.drawPath(linePath(_grid, view, closed: false), fine);
    final land = world;
    if (land == null) return;
    canvas
      ..drawPath(
        landPath(land, view),
        Paint()
          ..color = Color.lerp(
            const Color(0xFF0C1D21),
            const Color(0xFF16464A),
            power,
          )!.withValues(alpha: 0.95 * alpha),
      )
      ..drawPath(
        linePath(land.shores, view, closed: true),
        fine
          ..strokeWidth = 0.9
          ..color = MarkColors.contour.withValues(alpha: (0.3 + 0.35 * power) * alpha),
      );
  }

  // ---- The internet, and people --------------------------------------------------

  /// Where people are: longitude and latitude.
  static const _cities = [
    (-123.1, 49.2), (-122.4, 37.8), (-118.2, 34.1), (-104.9, 39.7), (-99.1, 19.4), (-95.4, 29.8), (-87.6, 41.9), //
    (-79.4, 43.7), (-74.0, 40.7), (-80.2, 25.8), (-113.5, 53.5), (-74.1, 4.7), (-77.0, -12.0), (-70.7, -33.4), //
    (-58.4, -34.6), (-46.6, -23.5), (-43.2, -22.9), (-38.5, -3.7), (-9.1, 38.7), (-3.7, 40.4), (-0.1, 51.5), //
    (2.3, 48.9), (13.4, 52.5), (12.5, 41.9), (18.1, 59.3), (21.0, 52.2), (23.7, 38.0), (29.0, 41.0), (37.6, 55.8), //
    (31.2, 30.0), (3.4, 6.5), (-17.4, 14.7), (36.8, -1.3), (28.0, -26.2), (18.4, -33.9), (32.6, 15.5), (46.7, 24.7), //
    (55.3, 25.2), (51.4, 35.7), (67.0, 24.9), (72.9, 19.1), (77.2, 28.6), (90.4, 23.8), (80.3, 13.1), (82.9, 55.0), //
    (100.5, 13.8), (103.8, 1.4), (106.8, -6.2), (114.2, 22.3), (116.4, 39.9), (121.5, 31.2), (127.0, 37.6), //
    (139.7, 35.7), (121.0, 14.6), (106.9, 47.9), (115.9, -32.0), (151.2, -33.9), (145.0, -37.8), (174.8, -36.8), //
    (153.0, -27.5), (131.9, 43.1), (-157.9, 21.3), (178.4, -18.1), (-149.9, 61.2), (-21.9, 64.1),
  ];

  static final _points = [for (final (lon, lat) in _cities) _onBall(lon, lat)];

  static (double, double, double) _onBall(double lon, double lat) {
    final a = lon * math.pi / 180, b = lat * math.pi / 180;
    return (math.cos(b) * math.cos(a), math.cos(b) * math.sin(a), math.sin(b));
  }

  /// The towns around each city, on land only. Finding out what is land takes
  /// a moment, so each picture does a few cities, and the rest come on later.
  static final _towns = <List<(double, double, double)>>[];
  static const _townsOf = 14, _citiesAtOnce = 3;

  static List<List<(double, double, double)>> _townsOn(WorldOutline world) {
    for (var more = 0; more < _citiesAtOnce && _towns.length < _cities.length; more++) {
      final i = _towns.length;
      final (lon, lat) = _cities[i];
      final towns = <(double, double, double)>[];
      for (var n = 0; n < _townsOf; n++) {
        // Closer together towards the middle.
        final far = 6.5 * math.pow(_chance(i * 31 + n), 1.6), way = n * 2.4 + i;
        final x = lon + far * math.cos(way) / math.cos(lat * math.pi / 180), y = lat + far * math.sin(way);
        if (world.isLand(x, y)) towns.add(_onBall(x, y));
      }
      _towns.add(towns);
    }
    return _towns;
  }

  static double _angle((double, double, double) a, (double, double, double) b) =>
      math.acos((a.$1 * b.$1 + a.$2 * b.$2 + a.$3 * b.$3).clamp(-1.0, 1.0));

  /// Each city with the three closest to it, and with one far away.
  static final _links = () {
    final links = <(int, int)>{};
    for (var i = 0; i < _points.length; i++) {
      final near = [
        for (var j = 0; j < _points.length; j++)
          if (j != i) j,
      ]..sort((a, b) => _angle(_points[i], _points[a]).compareTo(_angle(_points[i], _points[b])));
      for (final j in [...near.take(2), near[14 + i % 5]]) {
        links.add((math.min(i, j), math.max(i, j)));
      }
    }
    return links.toList();
  }();

  /// How bright a city is, 0 to 1: they come on, and go out with a flicker as
  /// the outage reaches them.
  double _lit(int i, (double, double, double) origin) {
    final on = beat(t, 0.1 + 0.5 * _chance(i + 40), 0.6 + 0.5 * _chance(i + 40));
    final out = IntroTimes.outage + 0.75 * _angle(_points[i], origin) / math.pi + 0.12 * _chance(i + 80);
    if (t < out) return on;
    if (t > out + 0.22) return 0;
    return math.sin((t - out) * 95) > 0 ? 0.8 : 0.12;
  }

  void _network(Canvas canvas, GlobeView view, double alpha, double shown) {
    final origin = _onBall(home + 6, 30), r = view.radius, c = view.middle;
    final lit = [for (var i = 0; i < _points.length; i++) _lit(i, origin)];
    final glow = Paint()..blendMode = BlendMode.plus;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..blendMode = BlendMode.plus;

    if (t < IntroTimes.outage + 1.2) {
      for (final (n, (i, j)) in _links.indexed) {
        final bright = math.min(lit[i], lit[j]) * shown;
        if (bright <= 0) continue;
        final a = _points[i], b = _points[j], angle = _angle(a, b), sin = math.sin(angle);
        Offset? place(double s) {
          final u = math.sin((1 - s) * angle) / sin, v = math.sin(s * angle) / sin;
          // The further it goes, the higher it flies.
          final high = 1 + 0.32 * angle / math.pi * math.sin(math.pi * s) * 2;
          final x = (a.$1 * u + b.$1 * v) * high, y = (a.$2 * u + b.$2 * v) * high, z = (a.$3 * u + b.$3 * v) * high;
          final p = Offset(view.right(x, y, z), view.down(x, y, z));
          return view.towards(x, y, z) > 0 || p.distance > 1 ? c + p * r : null;
        }

        final path = Path();
        var pen = false;
        final steps = (6 + angle * 14).ceil();
        for (var s = 0; s <= steps; s++) {
          final p = place(s / steps);
          if (p != null) pen ? path.lineTo(p.dx, p.dy) : path.moveTo(p.dx, p.dy);
          pen = p != null;
        }
        canvas.drawPath(
          path,
          line
            ..strokeWidth = 1
            ..color = MarkColors.contour.withValues(alpha: 0.34 * bright * alpha),
        );
        // What is on its way.
        final head = place((t * (0.5 + 0.5 * _chance(n)) / math.max(0.5, angle) + _chance(n + 9)) % 1.0);
        if (head != null) {
          canvas
            ..drawCircle(head, 3.4, glow..color = MarkColors.contour.withValues(alpha: 0.22 * bright * alpha))
            ..drawCircle(head, 1.3, glow..color = const Color(0xFFD8FFF6).withValues(alpha: 0.9 * bright * alpha));
        }
      }
    }

    final land = world;
    if (land != null && t < IntroTimes.outage + 1.2) {
      for (final (i, towns) in _townsOn(land).indexed) {
        if (lit[i] <= 0) continue;
        final spots = [
          for (final (x, y, z) in towns)
            if (view.towards(x, y, z) > 0.05) c + Offset(view.right(x, y, z), view.down(x, y, z)) * r,
        ];
        canvas.drawPoints(
          ui.PointMode.points,
          spots,
          line
            ..strokeWidth = 1.6
            ..color = const Color(0xFFFFD98A).withValues(alpha: 0.75 * lit[i] * alpha * shown),
        );
      }
    }

    final reports = _shownReports;
    for (final (i, p) in _points.indexed) {
      final front = view.towards(p.$1, p.$2, p.$3);
      if (front <= 0.02) continue;
      final at = c + Offset(view.right(p.$1, p.$2, p.$3), view.down(p.$1, p.$2, p.$3)) * r;
      final edge = (front * 5).clamp(0.0, 1.0) * alpha;
      // Warned: the ring around a report has got here.
      var warned = 0.0;
      for (final (n, report) in reports.indexed) {
        final far = _angle(p, _onBall(report.$2, report.$3));
        if (far > _reach) continue;
        final from = _reportedAt(n) + 0.8 * far / _reach;
        warned = math.max(warned, beat(t, from, from + 0.25));
      }
      if (lit[i] > 0) {
        canvas
          ..drawCircle(at, 9, glow..color = const Color(0xFFFFC765).withValues(alpha: 0.13 * lit[i] * edge * shown))
          ..drawCircle(at, 1.7, glow..color = _white.withValues(alpha: 0.95 * lit[i] * edge * shown));
      }
      if (warned > 0) {
        canvas
          ..drawCircle(at, 8, glow..color = MarkColors.beacon.withValues(alpha: 0.2 * warned * edge))
          ..drawCircle(at, 2.2, glow..color = MarkColors.beacon.withValues(alpha: warned * edge));
      } else if (lit[i] == 0) {
        canvas.drawCircle(at, 1.2, Paint()..color = const Color(0xFF3B5560).withValues(alpha: 0.7 * edge));
      }
    }
  }

  /// How far around a report the towns light up, in radians.
  static const _reach = 0.42;

  /// Hazards in places that know them. This is a picture of what the app is
  /// for: none of it has just happened.
  static const _places = [
    (HazardType.fire, -120.5, 38.5), (HazardType.flood, -90.0, 32.0), (HazardType.volcanicEruption, -91.5, 15.0), //
    (HazardType.fire, -116.0, 56.0), (HazardType.roadBlocked, -78.0, 43.0), (HazardType.earthquake, -71.0, -30.0), //
    (HazardType.fire, -56.0, -10.0), (HazardType.flood, -51.0, -29.0), (HazardType.fire, -7.5, 40.0), //
    (HazardType.flood, 8.0, 50.5), (HazardType.volcanicEruption, 15.0, 38.0), (HazardType.flood, 8.0, 9.0), //
    (HazardType.earthquake, 38.0, 38.0), (HazardType.fire, 25.0, -14.0), (HazardType.powerLines, 25.0, 57.0), //
    (HazardType.flood, 70.0, 28.0), (HazardType.fire, 100.0, 60.0), (HazardType.flood, 89.0, 24.5), //
    (HazardType.earthquake, 102.0, 30.0),
    (HazardType.volcanicEruption, 110.4, -7.5),
    (HazardType.tsunami, 142.0, 38.5), //
    (HazardType.fire, 148.0, -34.0), (HazardType.fire, 122.0, -28.0), (HazardType.volcanicEruption, 160.5, 56.0),
  ];

  static double _reportedAt(int n) => IntroTimes.reports + 0.16 * n;

  /// Up to seven of them, that are in sight and not on top of each other,
  /// from the middle outwards.
  late final _shownReports = () {
    final lon = home - 34 + 13 * (IntroTimes.reports + 0.6), middle = _onBall(lon, 18);
    double off((HazardType, double, double) p) => _angle(middle, _onBall(p.$2, p.$3));
    final chosen = <(HazardType, double, double)>[];
    for (final place in _places.where((p) => off(p) < 1.05).toList()..sort((a, b) => off(a).compareTo(off(b)))) {
      if (chosen.length == 7) break;
      if (chosen.every((c) => _angle(_onBall(c.$2, c.$3), _onBall(place.$2, place.$3)) > 0.3)) chosen.add(place);
    }
    return chosen;
  }();

  void _reports(Canvas canvas, GlobeView view, Size size, double alpha) {
    final r = view.radius, c = view.middle;
    final big = (size.shortestSide * 0.043).clamp(14.0, 27.0) * (0.35 + 0.65 * alpha);
    for (final (n, (type, lon, lat)) in _shownReports.indexed) {
      final since = t - _reportedAt(n);
      if (since <= 0) continue;
      final (at, front) = view.project(lon, lat);
      if (front <= 0.05) continue;
      final edge = ((front - 0.05) * 6).clamp(0.0, 1.0) * alpha;
      // The word goes round, over the ground.
      for (final late in const [0.0, 0.3]) {
        final wide = beat(since, late, late + 0.95, Curves.easeOutQuad);
        if (wide <= 0 || wide >= 1) continue;
        canvas.drawPath(
          _ring(view, lon, lat, _reach * wide),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.2 * (1 - wide) + 0.6
            ..blendMode = BlendMode.plus
            ..color = MarkColors.beacon.withValues(alpha: 0.85 * (1 - wide) * edge),
        );
      }
      final grown = Curves.easeOutBack.transform((since / 0.38).clamp(0.0, 1.0));
      final flash = 1 - beat(since, 0, 0.5);
      // It stands a little above the ground, like a pin.
      final stand = at + (at - c) / r * big * 0.5 + Offset(0, -big * 0.35);
      if (flash > 0) {
        _halo(canvas, stand, 0, big * 3.2, type.isDanger ? _light : MarkColors.contour, 0.9 * flash * edge);
      }
      if (grown <= 0.02) continue;
      canvas.saveLayer(
        Rect.fromCircle(center: stand, radius: big * 1.4),
        Paint()..color = Colors.white.withValues(alpha: edge),
      );
      paintHazardScene(canvas, stand, big * grown, type, (t / (sceneLoop.inMilliseconds / 1000) + n * 0.17) % 1.0);
      canvas.restore();
    }
  }

  /// A circle on the ground, [wide] radians around a place.
  static Path _ring(GlobeView view, double lon, double lat, double wide) {
    final (x, y, z) = _onBall(lon, lat);
    // Two directions along the ground.
    final flat = math.max(1e-6, math.sqrt(x * x + y * y));
    final ex = -y / flat, ey = x / flat;
    final nx = -z * ey, ny = z * ex, nz = x * ey - y * ex;
    final path = Path(), cos = math.cos(wide), sin = math.sin(wide);
    var pen = false;
    for (var i = 0; i <= 40; i++) {
      final a = i / 40 * 2 * math.pi, u = sin * math.cos(a), v = sin * math.sin(a);
      final px = x * cos + ex * u + nx * v, py = y * cos + ey * u + ny * v, pz = z * cos + nz * v;
      final seen = view.towards(px, py, pz) > 0;
      if (seen) {
        final q = view.middle + Offset(view.right(px, py, pz), view.down(px, py, pz)) * view.radius;
        pen ? path.lineTo(q.dx, q.dy) : path.moveTo(q.dx, q.dy);
      }
      pen = seen;
    }
    return path;
  }

  // ---- Into the cage ---------------------------------------------------------------

  /// The Earth's edge and its lines, on their way to being the bars of the
  /// mark's cage.
  void _cage(Canvas canvas, Offset middle, double r, double k, double side) {
    final color = Color.lerp(MarkColors.contour, MarkColors.cage, k)!;
    final bar = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = ui.lerpDouble(1, HoldfastMarkPainter.edge * side, k)!
      ..color = color.withValues(alpha: math.min(1, k * 3));
    canvas.drawCircle(middle, r, bar);
    bar
      ..strokeWidth = HoldfastMarkPainter.bar * side * (0.4 + 0.6 * k)
      ..color = color.withValues(alpha: 0.9 * k);
    for (final f in HoldfastMarkPainter.meridians) {
      canvas.drawOval(Rect.fromCenter(center: middle, width: 2 * r * f, height: 2 * r), bar);
    }
    const h = HoldfastMarkPainter.parallel;
    final half = r * math.sqrt(1 - h * h);
    canvas.drawLine(middle + Offset(-half, -r * h), middle + Offset(half, -r * h), bar);
  }

  /// Every light runs to the middle.
  void _gathering(Canvas canvas, Offset center, double r, double k) {
    final paint = Paint()
      ..blendMode = BlendMode.plus
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 110; i++) {
      final own = ((k * 1.35 - 0.35 * _chance(i)) / 1.0).clamp(0.0, 1.0);
      if (own <= 0 || own >= 1) continue;
      final from = r * (0.7 + 1.5 * _chance(i + 200)), turn = _chance(i + 100) * 2 * math.pi + own * own * 2.2;
      Offset place(double s) => center + Offset.fromDirection(turn - (own - s) * 1.9, from * (1 - s * s));
      // Bright in front, and trailing off behind.
      const parts = 5;
      for (var p = 0; p < parts; p++) {
        paint
          ..strokeWidth = (0.8 + 1.4 * _chance(i + 300)) * (1 - p / parts)
          ..color = (i.isEven ? MarkColors.beacon : _light).withValues(
            alpha: math.sin(math.pi * own) * (1 - p / parts),
          );
        canvas.drawLine(place(math.max(0, own - 0.035 * p)), place(math.max(0, own - 0.035 * (p + 1))), paint);
      }
    }
    _halo(canvas, center, 0, r * (0.25 + 0.75 * k), _light, k * k);
  }

  // ---- It lands ----------------------------------------------------------------------

  void _afterLanding(Canvas canvas, Size size, Rect mark) {
    final s = _since, m = mark.width;
    final beacon = mark.topLeft + HoldfastMarkPainter.beacon * m;
    final far = size.longestSide;
    final burst = math.exp(-s * 1.9) * (dim ? 0.35 : 1);
    // What is left at the end: a quiet corona around the cage.
    _halo(canvas, beacon, 0, m * (1.05 + 1.5 * burst), MarkColors.beacon, 0.2 + 0.7 * burst);
    _rays(canvas, beacon, m * 0.3, m * (0.95 + 2.4 * burst) + far * 0.5 * burst, 0.2 + 0.8 * burst);

    // The shock goes out over the whole screen.
    final wave = s / 0.95;
    if (wave < 1) {
      final r = m * 0.4 + far * Curves.easeOutQuad.transform(wave);
      canvas.drawCircle(
        beacon,
        r,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.radial(
            beacon,
            r,
            [
              MarkColors.beacon.withValues(alpha: 0),
              MarkColors.beacon.withValues(alpha: 0.38 * (1 - wave)),
              _white.withValues(alpha: 0.9 * (1 - wave)),
              _white.withValues(alpha: 0),
            ],
            const [0.72, 0.95, 0.985, 1],
          ),
      );
    }

    // Sparks, that slow down and fall.
    if (s < 1.7) {
      final paint = Paint()
        ..blendMode = BlendMode.plus
        ..strokeCap = StrokeCap.round;
      for (var i = 0; i < 80; i++) {
        final life = 0.7 + _chance(i + 20);
        if (s > life) continue;
        final way = Offset.fromDirection(_chance(i) * 2 * math.pi), speed = m * (1.2 + 3.4 * _chance(i + 60));
        Offset place(double s) =>
            beacon + way * (m * 0.36 + speed * (1 - math.exp(-3.2 * s)) / 3.2) + Offset(0, 46 * s * s);
        paint
          ..strokeWidth = 1 + 1.8 * _chance(i + 90)
          ..color = (i % 3 == 0 ? _white : MarkColors.beacon).withValues(alpha: 0.95 * (1 - s / life));
        canvas.drawLine(place(s), place(math.max(0, s - 0.035)), paint);
      }
    }

    // And for a moment, light everywhere.
    final flash = dim ? 0.0 : math.exp(-s * 8);
    if (flash > 0.01) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = ui.Gradient.radial(
            beacon,
            far * 0.9,
            [
              _white.withValues(alpha: 0.95 * flash),
              _light.withValues(alpha: 0.6 * flash),
              MarkColors.beacon.withValues(alpha: 0.12 * flash),
            ],
            const [0, 0.35, 1],
          ),
      );
    }
  }

  /// A glow from [inner] outwards, gone at [outer].
  static void _halo(Canvas canvas, Offset center, double inner, double outer, Color color, double alpha) {
    if (alpha <= 0.003 || outer <= inner) return;
    final from = inner / outer;
    canvas.drawCircle(
      center,
      outer,
      Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(
          center,
          outer,
          [
            color.withValues(alpha: inner > 0 ? 0 : alpha),
            color.withValues(alpha: alpha),
            color.withValues(alpha: alpha * 0.32),
            color.withValues(alpha: 0),
          ],
          [math.max(0, from * 0.94), from, from + (1 - from) * 0.32, 1],
        ),
    );
  }

  /// Beams of sunlight, wide and narrow, slowly turning, with no edges to
  /// them: brightness that changes with the direction, fading with the
  /// distance.
  void _rays(Canvas canvas, Offset center, double inner, double outer, double alpha) {
    if (alpha <= 0.003 || outer <= inner) return;
    final around = Rect.fromCircle(center: center, radius: outer);
    canvas.saveLayer(around, Paint()..blendMode = BlendMode.plus);
    canvas
      ..drawCircle(center, outer, Paint()..shader = _beams(t).createShader(around))
      // Past the circle's own edge, or a hairline of it would stay.
      ..drawRect(
        around.inflate(2),
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = ui.Gradient.radial(
            center,
            outer,
            [
              for (final a in const [1.0, 0.42, 0.13, 0.0]) Colors.black.withValues(alpha: math.min(1, a * alpha)),
            ],
            [
              for (final far in const [0.0, 0.3, 0.65, 1.0]) inner / outer + (1 - inner / outer) * far,
            ],
          ),
      )
      ..restore();
  }

  static const _directions = 96;

  static SweepGradient _beams(double t) {
    // Waves going round at different speeds: where they meet, there is a beam.
    double bright(double a) {
      final v =
          0.34 * math.sin(7 * a + 0.5 * t) +
          0.3 * math.sin(11 * a - 0.7 * t + 1.3) +
          0.26 * math.sin(17 * a + 0.4 * t + 4.1) +
          0.22 * math.sin(23 * a - 0.9 * t + 2.2);
      return math.pow((v + 0.35).clamp(0.0, 1.0), 1.5).toDouble();
    }

    return SweepGradient(
      colors: [
        for (var i = 0; i <= _directions; i++)
          () {
            final b = bright(i / _directions * 2 * math.pi);
            return Color.lerp(MarkColors.beacon, _light, b)!.withValues(alpha: 0.06 + 0.8 * b);
          }(),
      ],
      stops: [for (var i = 0; i <= _directions; i++) i / _directions],
    );
  }
}

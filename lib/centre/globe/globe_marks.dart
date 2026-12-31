/// The moving scenes that stand on the globe, one for each kind of event: a
/// volcano that throws rocks, a tower losing its signal, a boat on high seas.
///
/// Each is worked out from the time alone, a share of [markLoop] from 0 to 1,
/// and ends as it began. Its place on the ground is at 0,0. It is about 2
/// wide and stands up to 1.9 high above that, whatever size it is drawn at.
library;

import 'dart:math' as math;
import 'dart:ui';

import '../world_event.dart';
import 'globe_look.dart';

const _tau = 2 * math.pi;

/// How long a scene takes to come round, in seconds.
const markLoop = 2.8;

/// The moment of it shown where nothing may move.
const stillMark = 0.14;

enum MarkScene {
  eruption(_eruption),
  fire(_fire),
  quake(_quake),
  tsunami(_tsunami),
  nuclear(_nuclear),
  storm(_storm),

  /// South of the equator they turn the other way.
  stormSouth(_stormSouth),
  flood(_flood),
  drought(_drought),
  outage(_outage),
  solar(_solar),
  thunder(_thunder),
  rain(_rain),
  waves(_waves),
  snow(_snow),
  cold(_cold),
  heat(_heat),
  wind(_wind),
  tornado(_tornado),
  iceberg(_iceberg);

  const MarkScene(this._draw);
  final void Function(Canvas c, double t) _draw;

  /// The scene for [event]; null for people's reports, which are pins.
  static MarkScene? of(WorldEvent event) => switch (event.kind) {
    WorldKind.eruption => eruption,
    WorldKind.fire => fire,
    WorldKind.quake => quake,
    WorldKind.tsunami => tsunami,
    WorldKind.nuclear => nuclear,
    WorldKind.storm => event.lat < 0 ? stormSouth : storm,
    WorldKind.flood => flood,
    WorldKind.drought => drought,
    WorldKind.outage => outage,
    WorldKind.solar => solar,
    WorldKind.iceberg => iceberg,
    WorldKind.weather => ofWeather(switch (event.facts['what']) { final String what => what, _ => '' }),
    WorldKind.people => null,
  };

  /// What a weather alert is about, by its name: "Blizzard warning". The
  /// agencies have hundreds of names, and the first of these that fits wins.
  static MarkScene ofWeather(String what) {
    final name = what.toLowerCase();
    for (final (words, scene) in _weather) {
      if (words.hasMatch(name)) return scene;
    }
    return thunder;
  }

  static final _weather = [
    (RegExp('wave|surf|sea|swell|rip current'), waves),
    (RegExp('fire weather|red flag'), heat),
    // A "storm warning" by itself is about the wind, at sea.
    (RegExp('dust|sand|^storm w'), wind),
    (RegExp('^(heavy )?rain'), rain),
    (RegExp('tornado'), tornado),
    (RegExp('winter|snow|blizzard|ice|avalanche|freezing rain|sleet'), snow),
    (RegExp('cold|frost|freez|low temp|chill'), cold),
    (RegExp('heat|high temp|hot'), heat),
    (RegExp('hurricane|typhoon|cyclone|tropical'), storm),
    (RegExp('wind|gale|squall'), wind),
  ];
}

/// Draws [scene] with its foot at [at], [size] pixels for each of its units,
/// [lean] turned.
void paintMark(
  Canvas canvas,
  MarkScene scene,
  Offset at,
  double size,
  double t,
  GlobeLook look, {
  double lean = 0,
  double alpha = 1,
}) {
  const box = Rect.fromLTRB(-markWide / 2, -markUp, markWide / 2, markHigh - markUp);
  canvas
    ..save()
    ..translate(at.dx, at.dy)
    ..rotate(lean)
    ..scale(size);
  final whole = look == GlobeLook.night
      ? (Paint()..colorFilter = _reds)
      : alpha < 1
      ? Paint()
      : null;
  if (whole != null) canvas.saveLayer(box, whole..color = Color.fromRGBO(0, 0, 0, alpha));
  // An edge around everything solid: snow has to be seen on a pale land, and
  // a dark tower on a dark one.
  canvas.saveLayer(box, Paint()..imageFilter = _edge(look, size));
  scene._draw(canvas, t);
  canvas.restore();
  scene._draw(canvas, t);
  if (whole != null) canvas.restore();
  canvas.restore();
}

/// The room a scene needs, and how much of it is above its foot.
const markWide = 2.8, markUp = 2.1, markHigh = 2.9;

ImageFilter _edge(GlobeLook look, double size) {
  final ink = look == GlobeLook.day ? const Color(0xFF12343E) : const Color(0xFF041014);
  // In units of the scene, as everything here; two thirds of a pixel at least.
  final wide = math.max(0.67 / size, 0.045);
  return ImageFilter.compose(
    outer: ImageFilter.dilate(radiusX: wide, radiusY: wide),
    // One colour for what is solid, and nothing for what only glows.
    inner: ColorFilter.matrix([
      0, 0, 0, 0, ink.r * 255, //
      0, 0, 0, 0, ink.g * 255,
      0, 0, 0, 0, ink.b * 255,
      0, 0, 0, 5, -3.6 * 255,
    ]),
  );
}

/// Every colour as a red of the same brightness, for eyes used to the dark.
const _reds = ColorFilter.matrix([
  0.42, 0.75, 0.25, 0, 0, //
  0.08, 0.15, 0.05, 0, 0,
  0.03, 0.05, 0.02, 0, 0,
  0, 0, 0, 1, 0,
]);

// ---- What they are made of ---------------------------------------------------

/// A steady random number for [i], 0 to 1.
double _some(num i, [int n = 1]) {
  final v = math.sin(i * 127.1 + n * 311.7) * 43758.5453;
  return v - v.floorToDouble();
}

/// Where the [i]th of [of] is on its way, each going [times] a loop.
double _run(double t, num i, int of, [int times = 1]) => (t * times + i / of) % 1;

/// Up to one and down again between [a] and [b] of the loop.
double _flash(double t, double a, double b) => t < a || t > b ? 0 : math.sin(math.pi * (t - a) / (b - a));

Color _c(int rgb, [double alpha = 1]) => Color(0xFF000000 | rgb).withValues(alpha: alpha.clamp(0.0, 1.0));

extension on Canvas {
  void dot(double x, double y, double r, int rgb, [double alpha = 1]) {
    if (r > 0 && alpha > 0) drawCircle(Offset(x, y), r, Paint()..color = _c(rgb, alpha));
  }

  void oval(double x, double y, double rx, double ry, int rgb, [double alpha = 1]) =>
      drawOval(Rect.fromCenter(center: Offset(x, y), width: rx * 2, height: ry * 2), Paint()..color = _c(rgb, alpha));

  void box(double x, double y, double w, double h, int rgb, [double alpha = 1]) =>
      drawRect(Rect.fromLTWH(x, y, w, h), Paint()..color = _c(rgb, alpha));

  void area(Path path, int rgb, [double alpha = 1]) => drawPath(path, Paint()..color = _c(rgb, alpha));

  void line(Path path, int rgb, double width, [double alpha = 1]) {
    if (alpha <= 0) return;
    drawPath(
      path,
      Paint()
        ..color = _c(rgb, alpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  void glow(double x, double y, double r, int rgb, double alpha) {
    if (alpha <= 0) return;
    final at = Offset(x, y);
    drawCircle(at, r, Paint()..shader = Gradient.radial(at, r, [_c(rgb, alpha), _c(rgb, 0)]));
  }

  void shadow(double r) => oval(0, 0.24, r, r * 0.34, 0x04121A, 0.4);
}

Path _shape(List<(double, double)> points, {bool close = true}) =>
    Path()..addPolygon([for (final (x, y) in points) Offset(x, y)], close);

/// [path] in dashes [on] long with [off] between them, moved along by [by].
Path _dashes(Path path, double on, double off, double by) {
  final dashes = Path(), step = on + off;
  for (final part in path.computeMetrics()) {
    for (var at = by % step - step; at < part.length; at += step) {
      if (at + on > 0) dashes.addPath(part.extractPath(math.max(0, at), math.min(part.length, at + on)), Offset.zero);
    }
  }
  return dashes;
}

void _cloud(Canvas c, double y, int light, int dark) {
  for (final (rgb, down) in [(dark, 0.09), (light, 0.0)]) {
    for (final (x, up, r) in const [(-0.5, 0.0, 0.32), (-0.12, -0.24, 0.44), (0.36, -0.08, 0.38), (0.66, 0.06, 0.26)]) {
      c.dot(x, y + up + down, r, rgb);
    }
    c.box(-0.5, y + down, 1.16, 0.32, rgb);
  }
}

/// Water up to [y] with waves on it.
void _water(Canvas c, double y, double high, double t, int rgb, double off) {
  final path = Path()..moveTo(-1.1, 0.8);
  for (var i = 0; i <= 22; i++) {
    final x = -1.1 + i * 0.1;
    path.lineTo(x, y + high * math.sin(x * _tau / 1.1 + _tau * t + off));
  }
  c.area(
    path
      ..lineTo(1.1, 0.8)
      ..close(),
    rgb,
  );
}

/// Keeps a piece of sea to a piece: open above, round below.
void _onSea(Canvas c, void Function() draw) {
  final lens = Path()
    ..addRect(const Rect.fromLTRB(-1.04, -1.9, 1.04, 0.05))
    ..addOval(Rect.fromCenter(center: const Offset(0, 0.05), width: 2.08, height: 0.72));
  c
    ..save()
    ..clipPath(lens);
  draw();
  c.restore();
}

void _sun(Canvas c, double y, double r, double t) {
  c.glow(0, y, r * 2.6, 0xFFB000, 0.7);
  for (var i = 0; i < 12; i++) {
    final q = (i + t * 2) * _tau / 12, long = r * (1.62 + 0.2 * math.sin(_tau * t * 2 + i * math.pi)), foot = r * 1.12;
    (double, double) p(double q, double r) => (math.cos(q) * r, y + math.sin(q) * r);
    c.area(_shape([p(q - 0.16, foot), p(q, long), p(q + 0.16, foot)]), 0xFFB11F);
  }
  c
    ..dot(0, y, r, 0xFF8A00)
    ..dot(0, y, r * 0.8, 0xFFD23F);
}

void _flake(Canvas c, double x, double y, double r, double turn, int rgb, double width, [double alpha = 1]) {
  final path = Path();
  void to(double q, double far) => path.lineTo(x + math.cos(q) * far, y + math.sin(q) * far);
  for (var i = 0; i < 6; i++) {
    final q = turn + i * _tau / 6;
    path.moveTo(x, y);
    to(q, r);
    for (final side in const [-0.42, 0.42]) {
      path.moveTo(x + math.cos(q) * r * 0.55, y + math.sin(q) * r * 0.55);
      to(q + side, r * 0.9);
    }
  }
  c.line(path, rgb, width, alpha);
}

// ---- The scenes ----------------------------------------------------------------

void _eruption(Canvas c, double t) {
  final beat = 0.75 + 0.25 * math.sin(_tau * t * 3);
  c.glow(0, -0.6, 1.25, 0xFF5A1F, 0.6 * beat);
  for (var i = 0; i < 10; i++) {
    final f = _run(t, i, 10);
    c.dot(
      0.16 * math.sin(i * 2.4) * (0.4 + f) + f * f * 0.45,
      -0.7 - f * 1.05,
      0.15 + f * 0.27,
      f < 0.2 ? 0xFF8A3C : (i.isOdd ? 0x8D8580 : 0x6B6563),
      (1 - f) * 0.95,
    );
  }
  c
    ..area(_shape([(-1, 0.34), (-0.27, -0.66), (0.27, -0.66), (1, 0.34)]), 0x7C4A3A)
    ..area(_shape([(0.05, 0.34), (0.08, -0.66), (0.27, -0.66), (1, 0.34)]), 0x5A3128);
  // Lava down the side.
  final lava = Path()
    ..moveTo(0, -0.64)
    ..cubicTo(-0.22, -0.35, 0.16 + 0.05 * math.sin(_tau * t), -0.12, -0.12, 0.32);
  c
    ..line(lava, 0xFF4D17, 0.24)
    ..line(lava, 0xFFD23F, 0.11, beat)
    ..oval(0, -0.66, 0.27, 0.08, 0xFFCF4A);
  // Rocks thrown out, glowing.
  for (var i = 0; i < 9; i++) {
    final f = _run(t, i, 9, 2), way = (_some(i) - 0.5) * 2.1, high = 0.7 + _some(i, 2) * 0.6;
    for (var tail = 2; tail >= 0; tail--) {
      final g = math.max(0.0, f - tail * 0.045);
      c.dot(
        way * g,
        -0.66 - 4 * high * g * (1 - g) + g * g * 0.8,
        0.085 - tail * 0.02,
        tail > 0 ? 0xFF6A1F : 0xFFE27A,
        (1 - f * 0.6) * (1 - tail * 0.3),
      );
    }
  }
}

void _fire(Canvas c, double t) {
  final a = _tau * t;
  c.glow(0, -0.35, 1.3, 0xFF6A00, 0.55 + 0.15 * math.sin(a * 4));
  for (var i = 0; i < 5; i++) {
    final f = _run(t, i, 5);
    c.dot(0.25 * math.sin(i * 2 + f * 3) + f * 0.3, -1 - f * 0.75, 0.12 + f * 0.2, 0x5B5552, (1 - f) * 0.5);
  }
  void flame(double x, double w, double h, double lean, int rgb) => c.area(
    Path()
      ..moveTo(x - w, 0.02)
      ..cubicTo(x - w * 1.25, -h * 0.45, x - w * 0.15 + lean * 0.4, -h * 0.5, x + lean, -h)
      ..cubicTo(x + w * 0.35 + lean * 0.4, -h * 0.62, x + w * 1.35, -h * 0.4, x + w, 0.02)
      ..quadraticBezierTo(x, 0.36, x - w, 0.02),
    rgb,
  );
  double wave(int times, [double off = 0]) => math.sin(a * times + off);
  flame(-0.46, 0.3, 0.86 + 0.14 * wave(3), 0.14 * wave(2), 0xE8380D);
  flame(0.48, 0.28, 0.78 + 0.16 * wave(3, 2), 0.12 * wave(2, 1), 0xE8380D);
  flame(0, 0.5, 1.38 + 0.14 * wave(2, 1), 0.18 * wave(2), 0xFF5A14);
  flame(0.03, 0.34, 0.95 + 0.13 * wave(3, 1), 0.15 * wave(2, 0.6), 0xFF9D1C);
  flame(0, 0.19, 0.56 + 0.1 * wave(4), 0.08 * wave(3), 0xFFE873);
  for (var i = 0; i < 9; i++) {
    final f = _run(t, i, 9, 2);
    c.dot((_some(i, 3) - 0.5) * 1.3 + 0.12 * math.sin(f * 9 + i), -0.4 - f * 1.35, 0.05 * (1 - f * 0.5), 0xFFD65C, 1 - f);
  }
}

/// Two houses shaking over a crack that glows.
void _quake(Canvas c, double t) {
  final shake =
      (math.sin(_tau * t * 12) + 0.6 * math.sin(_tau * t * 17)) * (0.35 + 0.65 * math.sin(_tau * t).abs());
  for (var i = 0; i < 3; i++) {
    final f = _run(t, i, 3), r = 0.35 + f * 1.05;
    final ring = Path()..addOval(Rect.fromCenter(center: const Offset(0, 0.2), width: r * 2, height: r * 0.84));
    c.line(ring, 0xFFC83D, 0.09, (1 - f) * 1.2);
  }
  for (final (x, w, h, way, front, side) in const [
    (-0.42, 0.48, 1.12, 1, 0xF2DCC0, 0xC9A67C),
    (0.36, 0.42, 0.78, -1, 0xDFE8EE, 0x9DB2C0),
  ]) {
    c
      ..save()
      ..translate(x + shake * 0.035, 0.16)
      ..rotate(way * (0.05 + shake * 0.055))
      ..box(-w / 2, -h, w, h, front)
      ..box(w / 2 - 0.12, -h, 0.12, h, side);
    for (var row = 0; row < (h / 0.27).floor() - 0.5; row++) {
      for (var k = 0; k < 2; k++) {
        final lit = _some(row * 2 + k) > 0.4;
        c.box(-w / 2 + 0.07 + k * 0.14, -h + 0.1 + row * 0.27, 0.09, 0.14, lit ? 0xFFB300 : 0x33434D);
      }
    }
    c.restore();
  }
  final crack = _shape([
    (-0.95, 0.3), (-0.55, 0.16), (-0.3, 0.36), (0, 0.16), (0.28, 0.38), (0.6, 0.2), (0.95, 0.34), //
  ], close: false);
  c
    ..line(crack, 0x2A1408, 0.17)
    ..line(crack, 0xFF7A1F, 0.07);
  for (var i = 0; i < 8; i++) {
    final f = _run(t, i, 8, 2);
    c
      ..save()
      ..translate((_some(i) - 0.5) * 1.5, -0.6 * _some(i, 2) + f * f * 0.75)
      ..rotate(f * 6)
      ..box(-0.05, -0.05, 0.1, 0.1, 0xD8B48A, 1 - f)
      ..restore();
  }
}

/// A wall of water about to break.
void _tsunami(Canvas c, double t) {
  final a = _tau * t;
  for (var i = 0; i < 2; i++) {
    final f = _run(t, i, 2), r = 0.7 + f * 0.6;
    final ring = Path()..addOval(Rect.fromCenter(center: const Offset(0, 0.2), width: r * 2, height: r * 0.84));
    c.line(ring, 0x59C8FF, 0.08, 1 - f);
  }
  _onSea(c, () {
    c
      ..save()
      ..translate(0, 0.06 * math.sin(a))
      ..area(
        Path()
          ..moveTo(-1, 0.6)
          ..cubicTo(-0.95, -0.6, -0.5, -1.42, 0.28, -1.36)
          ..cubicTo(0.8, -1.3, 1, -0.86, 0.86, -0.52)
          ..cubicTo(0.72, -0.84, 0.36, -0.9, 0.16, -0.62)
          ..cubicTo(-0.06, -0.3, 0.2, 0.06, 1, 0.1)
          ..lineTo(1, 0.6)
          ..close(),
        0x0D62B8,
      );
    final streams = Path();
    for (var i = 0; i < 3; i++) {
      final k = i * 0.2;
      streams
        ..moveTo(-0.78 + k, 0.3)
        ..cubicTo(-0.76 + k, -0.45, -0.42 + k * 0.7, -1.1 + k * 0.7, 0.14, -1.16 + k * 0.8);
    }
    c
      ..line(_dashes(streams, 0.4, 0.22, 0.62 * 3 * t), 0x4DB8FF, 0.09)
      ..line(
        Path()
          ..moveTo(-0.72, -0.62)
          ..cubicTo(-0.4, -1.22, -0.1, -1.4, 0.28, -1.36)
          ..cubicTo(0.8, -1.3, 1, -0.86, 0.86, -0.52),
        0xFFFFFF,
        0.17,
      );
    for (var i = 0; i < 4; i++) {
      c.dot(0.86 - 0.16 * i, -0.5 - 0.1 * i - 0.05 * math.sin(a * 2 + i), 0.12, 0xFFFFFF);
    }
    c.restore();
    _water(c, 0.14, 0.06, t, 0x2F9BF0, 0);
  });
  for (var i = 0; i < 8; i++) {
    final f = _run(t, i, 8, 2);
    c.dot(0.5 + _some(i) * 0.35 + f * 0.3, -1.25 + (_some(i, 2) - 0.7) * 0.4 + f * f * 1.2, 0.06, 0xE8F7FF, 1 - f);
  }
}

void _storm(Canvas c, double t) {
  c
    ..glow(0, -0.4, 1.25, 0x7FD8FF, 0.4)
    ..save()
    ..translate(0, -0.4)
    ..scale(1, 0.82)
    // Four arms alike: half a turn is a whole loop.
    ..rotate(-t * _tau / 2);
  for (final (grow, rgb) in const [(0.16, 0x2A6F96), (0.0, 0xEAF8FF)]) {
    for (var arm = 0; arm < 4; arm++) {
      final path = Path();
      for (var i = 0; i <= 20; i++) {
        final f = i / 20, r = 0.28 + f * 0.82, q = arm * _tau / 4 + f * 2.5;
        final (x, y) = (math.cos(q) * r, math.sin(q) * r);
        i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      c.line(path, rgb, 0.2 + grow);
    }
  }
  c
    ..dot(0, 0, 0.36, 0xEAF8FF)
    ..dot(0, 0, 0.18, 0x0C2F45)
    ..restore();
}

void _stormSouth(Canvas c, double t) {
  c
    ..save()
    ..scale(-1, 1);
  _storm(c, t);
  c.restore();
}

/// A house in the water, rocking.
void _flood(Canvas c, double t) {
  final a = _tau * t;
  c
    ..save()
    ..clipPath(Path()..addOval(Rect.fromCenter(center: const Offset(0, -0.42), width: 2, height: 1.84)));
  _water(c, -0.12, 0.07, t, 0x1C5FC4, 0);
  c
    ..save()
    ..translate(0.06 * math.sin(a), -0.02 + 0.09 * math.sin(a * 2))
    ..rotate(0.13 * math.sin(a + 0.7))
    ..box(-0.42, -0.6, 0.84, 0.75, 0xFFF3E0)
    ..box(-0.29, -0.46, 0.22, 0.22, 0xFFD23F)
    ..box(0.08, -0.46, 0.2, 0.6, 0x7A4A2F)
    ..area(_shape([(-0.62, -0.56), (0, -1.12), (0.62, -0.56)]), 0xFF5B45)
    ..restore();
  _water(c, 0.02, 0.08, t, 0x2F8BFF, 2);
  _water(c, 0.22, 0.07, (2 - t * 2) % 1, 0x7CC4FF, 1);
  c.restore();
  for (var i = 0; i < 6; i++) {
    final f = _run(t, i, 6, 2), side = i.isOdd ? 1 : -1;
    c.dot(side * (0.5 + f * 0.35), -0.08 - 1.5 * f * (1 - f) * (0.7 + _some(i)), 0.055, 0xDFF1FF, 1 - f);
  }
}

/// Ground that cracks under the sun.
void _drought(Canvas c, double t) {
  final ground = Rect.fromCenter(center: const Offset(0, 0.02), width: 2.04, height: 0.92);
  c
    ..save()
    ..clipPath(Path()..addOval(ground))
    ..drawRect(ground, Paint()..color = _c(0xC98B4B));
  for (final (i, line) in const [
    [(-1.0, -0.1), (-0.55, 0.02), (-0.3, -0.16), (0.05, -0.02), (0.4, -0.2), (1.0, -0.12)],
    [(-0.55, 0.02), (-0.45, 0.28), (-0.1, 0.5)],
    [(0.05, -0.02), (0.1, 0.24), (0.5, 0.32), (1.0, 0.2)],
    [(-0.3, -0.16), (-0.24, -0.5)],
    [(0.4, -0.2), (0.5, -0.5)],
    [(0.1, 0.24), (-0.05, 0.5)],
    [(-1.0, 0.2), (-0.45, 0.28)],
  ].indexed) {
    c.line(_shape(line, close: false), 0x4F2A12, 0.07 + 0.045 * math.sin(_tau * t + i));
  }
  c.restore();
  _sun(c, -1.05, 0.36, t);
  for (var i = 0; i < 6; i++) {
    final f = _run(t, i, 6);
    c.dot(-0.9 + f * 1.8, -0.12 - 0.16 * math.sin(f * 8 + i), 0.05 + 0.07 * _some(i), 0xF0CF9A, math.sin(math.pi * f) * 0.7);
  }
}

/// A tower that sends, falters and goes silent.
void _outage(Canvas c, double t) {
  final dying = t < 0.55 ? 1.0 : math.max(_flash(t, 0.55, 0.62), _flash(t, 0.68, 0.72));
  c.shadow(0.6);
  for (var i = 0; i < 3; i++) {
    final on = t < 0.55 ? (t * 9 - i).clamp(0.0, 1.0) : dying;
    final around = Rect.fromCircle(center: const Offset(0, -1.15), radius: 0.34 + i * 0.26);
    for (final from in const [-0.75, math.pi - 0.75]) {
      c.line(Path()..addArc(around, from, 1.5), 0xC9A6FF, 0.11, 0.16 + 0.84 * on);
    }
  }
  final tower = Path();
  for (final (ax, ay, bx, by) in const [
    (-0.42, 0.28, 0.0, -1.1), (0.0, -1.1, 0.42, 0.28), (-0.3, -0.12, 0.2, -0.44), (0.3, -0.12, -0.2, -0.44), //
  ]) {
    tower
      ..moveTo(ax, ay)
      ..lineTo(bx, by);
  }
  c
    ..line(tower, 0x22143D, 0.17)
    ..line(tower, 0xE6DCFF, 0.09)
    ..glow(0, -1.15, 0.6, 0xFF5B6E, 1 - dying)
    ..dot(0, -1.15, 0.15, dying > 0.5 ? 0xC9A6FF : 0xFF5B6E);
  if (t <= 0.52) return;
  for (var i = 0; i < 8; i++) {
    final f = (t - 0.52) / 0.48, q = i * _tau / 8 + 0.3;
    c.dot(math.cos(q) * f * 0.8, -1.15 + math.sin(q) * f * 0.5 + f * f * 0.7, 0.055, 0xFFE27A, 1 - f);
  }
}

/// Two cooling towers, and the sign for radiation pulsing in front of them.
void _nuclear(Canvas c, double t) {
  c.shadow(0.9);
  for (final (i, x) in const [(0, -0.42), (1, 0.46)]) {
    for (var k = 0; k < 4; k++) {
      final f = _run(t, k * 2 + i, 8, 2);
      c.dot(x + f * 0.3, -1.05 - f * 0.75, 0.16 + f * 0.17, 0xF2F6F8, 0.85 * (1 - f));
    }
    // Wide at the foot, narrow above the middle, and a little wider at the top.
    Path tower(double more) => Path()
      ..moveTo(x - 0.44 - more, 0.24)
      ..quadraticBezierTo(x - 0.2 - more, -0.5, x - 0.29 - more, -1.02 - more)
      ..lineTo(x + 0.29 + more, -1.02 - more)
      ..quadraticBezierTo(x + 0.2 + more, -0.5, x + 0.44 + more, 0.24)
      ..close();
    c
      ..area(tower(0.05), 0x2B3942)
      ..area(tower(0), i == 0 ? 0xCBD6DB : 0xB4C2C9)
      ..oval(x, -1.02, 0.29, 0.07, 0x55656E);
  }
  final beat = 0.5 - 0.5 * math.cos(_tau * t * 2);
  c
    ..glow(0.02, -0.28, 0.95 + beat * 0.35, 0xFFE93D, 0.35 + beat * 0.5)
    ..dot(0.02, -0.28, 0.47, 0x141A1D)
    ..dot(0.02, -0.28, 0.42, 0xFFE93D);
  final sign = Rect.fromCircle(center: const Offset(0.02, -0.28), radius: 0.35);
  for (var i = 0; i < 3; i++) {
    c.drawArc(sign, i * _tau / 3, _tau / 6, true, Paint()..color = _c(0x141A1D));
  }
  c
    ..dot(0.02, -0.28, 0.12, 0xFFE93D)
    ..dot(0.02, -0.28, 0.075, 0x141A1D);
}

/// Curtains of northern lights.
void _solar(Canvas c, double t) {
  final a = _tau * t;
  for (var k = 0; k < 3; k++) {
    for (var i = 0; i < 26; i++) {
      final x = -1 + i / 12.5, y = -0.1 - k * 0.34 + 0.16 * math.sin(x * 3 + a + k);
      final high = 0.6 + 0.2 * math.sin(x * 7 + a * 2 + k * 2), rgb = const [0x5DFFB0, 0x46E8D8, 0xC07BFF][k];
      final alpha = 0.72 * (1 - math.pow(x.abs(), 4)).clamp(0.0, 1.0);
      c.drawRect(
        Rect.fromLTWH(x, y - high, 0.081, high),
        Paint()..shader = Gradient.linear(Offset(0, y), Offset(0, y - high), [_c(rgb, alpha), _c(rgb, 0)]),
      );
    }
  }
}

void _thunder(Canvas c, double t) =>
    _shower(c, t, math.max(_flash(t, 0.06, 0.22), math.max(_flash(t, 0.56, 0.64), _flash(t, 0.68, 0.84))));
void _rain(Canvas c, double t) => _shower(c, t, 0);

/// Rain from a cloud, with a bolt as bright as [hit].
void _shower(Canvas c, double t, double hit) {
  c
    ..shadow(0.8)
    ..glow(0, -0.7, 1.4, 0xFFE26A, hit * 0.85);
  for (var i = 0; i < 9; i++) {
    final f = _run(t, i, 9, 3), x = -0.62 + i * 0.16 - f * 0.18;
    c.line(_shape([(x, -0.82 + f * 0.95), (x - 0.05, -0.62 + f * 0.95)], close: false), 0x7CC8FF, 0.06, 0.95 * (1 - f * 0.6));
  }
  if (hit > 0.02) {
    final x = t > 0.5 ? 0.22 : -0.08;
    final bolt = _shape([
      (x + 0.12, -0.95), (x - 0.22, -0.4), (x + 0.02, -0.42), (x - 0.14, 0.2), //
      (x + 0.36, -0.58), (x + 0.1, -0.56), (x + 0.34, -0.95),
    ]);
    c
      ..line(bolt, 0xFFF3B0, 0.12, hit)
      ..area(bolt, 0xFFD21F, hit * 1.6)
      ..glow(x - 0.12, 0.2, 0.55, 0xFFF6C8, hit);
  }
  _cloud(c, -1.12, hit > 0.5 ? 0xFFFFFF : 0xDFE8F1, hit > 0.5 ? 0xFFE9A0 : 0x7F93A8);
}

/// A boat among waves.
void _waves(Canvas c, double t) {
  final a = _tau * t;
  _onSea(c, () {
    _water(c, -0.42, 0.16, t, 0x1450A0, 0.4);
    c
      ..save()
      ..translate(0, -0.3 + 0.14 * math.sin(a + 0.5))
      ..rotate(0.3 * math.sin(a + 2))
      ..area(_shape([(-0.02, -0.98), (-0.02, -0.2), (0.5, -0.2)]), 0xFFFFFF)
      ..area(_shape([(-0.1, -0.86), (-0.1, -0.2), (-0.42, -0.2)]), 0xFFD23F)
      ..area(_shape([(-0.62, -0.14), (0.66, -0.14), (0.42, 0.24), (-0.4, 0.24)]), 0xFF5B45)
      ..restore();
    _water(c, -0.16, 0.17, t, 0x1F7BE0, 2.4);
    _water(c, 0.1, 0.11, (2 - t * 2) % 1, 0x66BCFF, 1);
  });
  for (var i = 0; i < 7; i++) {
    final f = _run(t, i, 7, 2);
    c.dot(-0.75 + _some(i) * 1.5 + f * 0.2, -0.3 - 2.2 * f * (1 - f) * (0.5 + _some(i, 2)), 0.055, 0xE8F7FF, 1 - f);
  }
}

void _snow(Canvas c, double t) {
  c
    ..shadow(0.8)
    ..glow(0, -0.5, 1.15, 0x8FD0FF, 0.45);
  for (var i = 0; i < 7; i++) {
    final f = _run(t, i * 3 % 7, 7), alpha = math.min(1.0, f * 8) * math.min(1.0, (1 - f) * 5);
    final x = -0.72 + i * 0.24 + 0.16 * math.sin(f * _tau + i);
    _flake(c, x, -0.8 + f * 1.05, 0.13 + 0.06 * _some(i), f * 3, 0xFFFFFF, 0.05, alpha);
  }
  for (var i = 0; i < 3; i++) {
    final f = _run(t, i, 3, 2), y = -0.55 + i * 0.28, x = f * 1.2;
    final gust = Path()
      ..moveTo(-1 + x, y)
      ..quadraticBezierTo(-0.7 + x, y - 0.12, -0.4 + x, y);
    c.line(gust, 0xBFE4FF, 0.05, math.sin(math.pi * f) * 0.9);
  }
  _cloud(c, -1.12, 0xF4FAFF, 0x8FB4D6);
}

/// One great crystal, glinting.
void _cold(Canvas c, double t) {
  c.glow(0, -0.6, 1.2, 0x5FC3FF, 0.675 + 0.125 * math.sin(_tau * t * 2));
  _flake(c, 0, -0.6, 0.86, t * _tau / 6, 0x0D3A5C, 0.26);
  _flake(c, 0, -0.6, 0.86, t * _tau / 6, 0xE6F7FF, 0.13);
  for (var i = 0; i < 6; i++) {
    final q = _some(i) * _tau, r = 0.55 + 0.5 * _some(i, 2), k = 0.13 * math.sin(math.pi * _run(t, i, 6, 2));
    final x = math.cos(q) * r, y = -0.6 + math.sin(q) * r, n = k * 0.25;
    c.area(
      _shape([
        (x, y - k), (x + n, y - n), (x + k, y), (x + n, y + n), (x, y + k), (x - n, y + n), (x - k, y), (x - n, y - n), //
      ]),
      0xFFFFFF,
    );
  }
}

/// The sun, and air shimmering under it.
void _heat(Canvas c, double t) {
  _sun(c, -0.85, 0.44, t);
  for (var i = 0; i < 3; i++) {
    final air = [
      for (var k = 0; k <= 10; k++) (-0.5 + i * 0.5 + 0.1 * math.sin(k * 0.8 - _tau * t * 2 + i), 0.3 - k * 0.055),
    ];
    c.line(_shape(air, close: false), 0xFF6A3C, 0.1);
  }
}

/// An iceberg with most of it under water, that loses a piece.
void _iceberg(Canvas c, double t) {
  final a = _tau * t, rock = 0.035 * math.sin(a), up = 0.03 * math.sin(a + 1);
  // The piece hangs on, slides, and is gone under. Another comes out before
  // the loop is over.
  final fall = ((t - 0.3) / 0.22).clamp(0.0, 1.0), splash = ((t - 0.46) / 0.42).clamp(0.0, 1.0);
  _onSea(c, () {
    _water(c, -0.16, 0.045, t, 0x0F5F94, 0.6);
    c
      ..save()
      ..translate(0, up)
      ..rotate(rock)
      ..area(
        _shape([(-0.74, -0.24), (-0.4, -1.02), (-0.2, -0.88), (0.08, -1.62), (0.36, -1), (0.52, -0.94), (0.74, -0.2), (0.6, 0.2), (-0.62, 0.2)]),
        0xEFFBFF,
      )
      // Its sides away from the light, down into the blue.
      ..area(_shape([(0.08, -1.62), (0.36, -1), (0.52, -0.94), (0.74, -0.2), (0.6, 0.2), (0.16, 0.2), (0.26, -0.5), (0.02, -0.86)]), 0x86CDEA)
      ..area(_shape([(-0.4, -1.02), (-0.2, -0.88), (-0.3, -0.42), (-0.12, 0.2), (-0.36, 0.2), (-0.5, -0.36)]), 0xB9E6F6)
      ..line(_shape([(0.02, -0.86), (0.26, -0.5), (0.16, 0.1)], close: false), 0x3FA3CF, 0.05)
      ..restore();
    final whole = fall < 1 ? 1.0 : ((t - 0.78) / 0.22).clamp(0.0, 1.0), slid = fall < 1 ? fall : 0.0;
    if (whole > 0) {
      c
        ..save()
        ..translate(0.62 + slid * 0.16 - 0.22 * (1 - whole), -0.5 + up + slid * slid * 0.8)
        ..rotate(rock + slid * 0.9)
        ..scale(0.4 + 0.6 * whole)
        ..area(_shape([(-0.14, 0.24), (-0.1, -0.36), (0.1, -0.3), (0.2, 0.22)]), 0xD7F3FC)
        ..area(_shape([(0.02, 0.24), (0.04, -0.32), (0.1, -0.3), (0.2, 0.22)]), 0x86CDEA)
        ..restore();
    }
    // What is under water shows through it.
    _water(c, 0.0, 0.045, t, 0x1C86C6, 2.2);
    c
      ..save()
      ..translate(0, up)
      ..rotate(rock)
      ..area(_shape([(-0.78, 0.02), (0.78, 0.02), (0.5, 0.3), (0.12, 0.42), (-0.4, 0.34)]), 0x9FE3F5, 0.55)
      ..restore();
    _water(c, 0.2, 0.04, (2 - t * 2) % 1, 0x6CC4EE, 1);
  });
  if (splash > 0 && splash < 1) {
    for (var i = 0; i < 9; i++) {
      final way = (_some(i) - 0.35) * 0.8, high = 0.9 + _some(i, 2) * 0.9;
      c.dot(0.76 + way * splash * 0.6, 0.02 - high * 2 * splash * (1 - splash), 0.07, 0xFFFFFF, 1.2 * (1 - splash));
    }
    final ring = Path()..addOval(Rect.fromCenter(center: const Offset(0.7, 0.08), width: 0.3 + splash * 0.7, height: (0.3 + splash * 0.7) * 0.36));
    c.line(ring, 0xFFFFFF, 0.05, 1 - splash);
  }
  // A glint on the top.
  final k = 0.2 * math.sin(math.pi * _run(t, 0, 1, 2)), n = k * 0.22;
  c.area(
    _shape([
      (0.05, -1.5 - k), (0.05 + n, -1.5 - n), (0.05 + k, -1.5), (0.05 + n, -1.5 + n), //
      (0.05, -1.5 + k), (0.05 - n, -1.5 + n), (0.05 - k, -1.5), (0.05 - n, -1.5 - n),
    ]),
    0xFFFFFF,
  );
}

/// Three gusts that curl at the end, and leaves in them.
void _wind(Canvas c, double t) {
  c.shadow(0.7);
  for (final (i, (y, wide, curl)) in const [(-0.95, 0.95, 0.3), (-0.55, 1.05, 0.36), (-0.15, 0.8, 0.28)].indexed) {
    // The lowest curls down, the others up.
    final way = i == 2 ? 1.0 : -1.0;
    final gust = Path()
      ..moveTo(-1, y)
      ..lineTo(wide - curl, y)
      ..arcTo(
        Rect.fromCircle(center: Offset(wide - curl, y + curl * way), radius: curl),
        -way * math.pi / 2,
        way * math.pi * 1.35,
        false,
      );
    c
      ..line(gust, 0x0D2F3F, 0.2, 0.7)
      ..line(_dashes(gust, 1.1, 0.5, 1.6 * 2 * (t + i / 3)), i == 1 ? 0xFFFFFF : 0xA9E4FF, 0.13);
  }
  for (var i = 0; i < 4; i++) {
    final f = _run(t, i, 4, 2);
    c
      ..save()
      ..translate(-1 + f * 2, -0.9 + _some(i) * 0.9 + 0.15 * math.sin(f * 7))
      ..rotate(f * _tau * 2)
      ..oval(0, 0, 0.12, 0.055, 0x8EE06A, math.sin(math.pi * f))
      ..restore();
  }
}

void _tornado(Canvas c, double t) {
  c.shadow(0.6);
  for (var i = 0; i <= 12; i++) {
    final k = i / 12;
    c
      ..save()
      ..translate(0.16 * math.sin(_tau * t + k * 4) * (1.2 - k), 0.15 - k * 1.6)
      ..rotate(0.12 * math.sin(_tau * t * 2 + i))
      ..oval(0, 0, 0.12 + k * k * 0.85, 0.09 + k * 0.1, i.isOdd ? 0xC5D0DA : 0x8496A6)
      ..restore();
  }
  for (var i = 0; i < 9; i++) {
    final q = _tau * (t * 2 + i / 9), r = 0.4 + _some(i) * 0.45;
    c.dot(
      math.cos(q) * r,
      0.05 - _some(i, 2) * 0.55 + math.sin(q) * 0.13,
      0.065,
      i.isOdd ? 0xFFCF6B : 0xA36B3F,
      0.6 + 0.4 * math.sin(q),
    );
  }
}

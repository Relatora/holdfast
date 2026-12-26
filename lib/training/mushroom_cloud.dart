/// A nuclear explosion and the mushroom cloud it leaves, worked out from the
/// time alone.
///
/// The cloud is some two hundred soft puffs of smoke. Each knows where it is
/// at any moment: the cap's puffs roll round a ring like the real thing, up
/// through the middle, out over the top and down the outside, and the stem's
/// climb into it. One small picture of smoke is worked out once, lit from
/// above; the graphics chip then stamps all puffs in two calls, one for the
/// smoke and one for what glows in it. So it costs little, even on an old
/// phone, and there is no film to ship.
///
/// Lengths are in cloud heights, up is positive, and the ground is at zero.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// When things happen, in seconds after it goes off.
abstract final class BlastTimes {
  /// The shock wave has reached the last ring.
  static const front = 3.4;

  /// The cloud has its height, and shrinks to mark the place.
  static const grown = 5.2;

  /// It is over: what is left is the marker.
  static const end = 6.4;
}

/// How far from the middle the shock wave is at [t], as a share of the
/// farthest ring. It slows down on the way.
double shockFront(double t) => 1 - math.pow(1 - _part(t, 0.12, BlastTimes.front), 1.7).toDouble();

double _part(double t, double from, double to) => ((t - from) / (to - from)).clamp(0.0, 1.0);

/// Quickly at first, then slower and slower.
double _slowing(double x, [double power = 2.2]) => 1 - math.pow(1 - x, power).toDouble();

double _smooth(double x) => x * x * (3 - 2 * x);

/// The picture the puffs are stamped from: four of smoke, and one of light.
class SmokeSheet {
  SmokeSheet._(this.image);
  final ui.Image image;

  static const cell = 128, smokes = 4;

  static SmokeSheet? _ready;
  static Future<SmokeSheet>? _making;

  /// The sheet, if it has been made. It is a quarter of a megabyte and is
  /// kept, as a marker needs it for as long as it shows.
  static SmokeSheet? get ready => _ready;

  static Future<SmokeSheet> make() => _making ??= () async {
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(_pixels(), cell * (smokes + 1), cell, ui.PixelFormat.rgba8888, done.complete);
    return _ready = SmokeSheet._(await done.future);
  }();

  /// Lumpy balls of smoke with the light on top, and a soft dot.
  static Uint8List _pixels() {
    const wide = cell * (smokes + 1);
    final out = Uint8List(wide * cell * 4);
    void put(int x, int y, double shade, double alpha) {
      final i = (y * wide + x) * 4, c = (shade * alpha * 255).round().clamp(0, 255);
      out[i] = out[i + 1] = out[i + 2] = c;
      out[i + 3] = (alpha * 255).round().clamp(0, 255);
    }

    final tall = Float64List(cell * cell), solid = Float64List(cell * cell);
    for (var n = 0; n < smokes; n++) {
      for (var y = 0; y < cell; y++) {
        for (var x = 0; x < cell; x++) {
          final u = (x + 0.5) / cell * 2 - 1, v = (y + 0.5) / cell * 2 - 1, far = math.sqrt(u * u + v * v);
          final lumps = _noise(u * 1.9 + n * 17.3, v * 1.9 + n * 5.9);
          final edge = 0.52 + 0.46 * lumps;
          solid[y * cell + x] =
              _smooth(((edge - far) / 0.46).clamp(0.0, 1.0)) * _smooth(((1 - far) / 0.16).clamp(0, 1));
          final ball = math.sqrt(math.max(0, 1 - far * far));
          tall[y * cell + x] = ball * 0.62 + _noise(u * 2.3 + n * 9.1 + 40, v * 2.3 + n * 3.7) * 0.4;
        }
      }
      double at(int x, int y) => tall[y.clamp(0, cell - 1) * cell + x.clamp(0, cell - 1)];
      for (var y = 0; y < cell; y++) {
        for (var x = 0; x < cell; x++) {
          final dx = (at(x + 4, y) - at(x - 4, y)) * cell / 16, dy = (at(x, y + 4) - at(x, y - 4)) * cell / 16;
          // The light comes from the upper left, a little from the front.
          final lit = (dx * 0.42 + dy * 0.72 + 0.55) / math.sqrt(dx * dx + dy * dy + 1);
          put(n * cell + x, y, (0.42 + 0.62 * lit.clamp(0.0, 1.0)).clamp(0.0, 1.0), solid[y * cell + x]);
        }
      }
    }
    for (var y = 0; y < cell; y++) {
      for (var x = 0; x < cell; x++) {
        final u = (x + 0.5) / cell * 2 - 1, v = (y + 0.5) / cell * 2 - 1;
        final near = math.max(0.0, 1 - math.sqrt(u * u + v * v));
        put(smokes * cell + x, y, 1, near * near * (3 - 2 * near));
      }
    }
    return out;
  }

  /// Noise like that of clouds, about 0 to 1.
  static double _noise(double x, double y) {
    var sum = 0.0, size = 0.5;
    for (var octave = 0; octave < 4; octave++) {
      final i = x.floor(), j = y.floor(), u = _smooth(x - i), v = _smooth(y - j);
      final top = _grain(i, j) * (1 - u) + _grain(i + 1, j) * u;
      final bottom = _grain(i, j + 1) * (1 - u) + _grain(i + 1, j + 1) * u;
      sum += size * (top * (1 - v) + bottom * v);
      size /= 2;
      x = x * 2 + 11.7;
      y = y * 2 + 4.3;
    }
    return sum / 0.9375;
  }

  static double _grain(int x, int y) {
    var h = (x * 374761393 + y * 668265263) & 0x7fffffff;
    h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff;
    return (h ^ (h >> 16)) % 4096 / 4095;
  }
}

enum _Part { dust, stem, cap }

/// One puff: where it belongs, and what sets it apart from the others.
class _Puff {
  _Puff(this.part, double share, math.Random dice)
    : round = (part == _Part.dust ? share + 0.05 * dice.nextDouble() : dice.nextDouble()) * 2 * math.pi,
      roll = dice.nextDouble() * 2 * math.pi,
      deep = math.sqrt(dice.nextDouble()),
      // Spread evenly, or the stem would have holes in it.
      apart = part == _Part.stem ? share : dice.nextDouble(),
      size = 0.8 + 0.5 * dice.nextDouble(),
      picture = dice.nextInt(SmokeSheet.smokes),
      turn = (dice.nextDouble() - 0.5) * 0.5;
  final _Part part;

  /// The direction from the middle, as seen from above; where on its roll;
  /// how far from the roll's own middle; and a number to do anything with.
  final double round, roll, deep, apart;
  final double size, turn;
  final int picture;
}

/// Always the same cloud, so a picture of it can be checked.
final List<_Puff> _puffs = () {
  final dice = math.Random(7);
  List<_Puff> some(int n, _Part part) => [for (var i = 0; i < n; i++) _Puff(part, i / n, dice)]
    // The far side first, so the near side covers it.
    ..sort((a, b) => math.sin(a.round).compareTo(math.sin(b.round)));
  return [...some(60, _Part.dust), ...some(64, _Part.stem), ...some(130, _Part.cap)];
}();

/// Paints the cloud [t] seconds after the bomb, standing on [ground] and
/// [height] pixels tall once grown. It goes on rolling when the explosion is
/// long over, as the marker of where it was.
void paintMushroomCloud(
  Canvas canvas,
  Offset ground,
  double height,
  double t, {
  required SmokeSheet sheet,
  bool night = false,
}) {
  if (t <= 0 || height <= 0) return;
  // What burns in it cools, but it never goes out: this is a marker too.
  final heat = t < 0.5 ? 1.0 : 0.36 + 0.64 * math.exp(-(t - 0.5) / 1.7);
  final climb = _slowing(_part(t, 0, 4.8));
  final capAt = 0.09 + 0.66 * climb;
  final ring = 0.02 + 0.19 * _slowing(_part(t, 0.25, 4.4), 1.8);
  final thick = 0.075 + 0.05 * climb;
  final born = _smooth(_part(t, 0, 0.22));
  final risen = _smooth(_part(t, 0.45, 1.5));

  final count = _puffs.length;
  final places = Float32List(count * 4), cuts = Float32List(count * 4), colours = Int32List(count);
  final glowPlaces = Float32List(count * 4), glowCuts = Float32List(count * 4), glowColours = Int32List(count);
  const cell = SmokeSheet.cell * 1.0;
  var used = 0, glows = 0;

  void stamp(_Puff p, double x, double y, double z, double wide, double alpha, double hot, double light) {
    if (alpha <= 0.01) return;
    final scale = wide * height / cell, angle = p.turn * t + p.apart * 6.28;
    // Turning a puff would turn its light with it, so only a little.
    final lean = math.sin(angle) * 0.35;
    final c = math.cos(lean) * scale, s = math.sin(lean) * scale;
    final at = ground + Offset(x, -y + z * 0.26) * height;
    void write(Float32List into, int i) {
      into[i * 4] = c;
      into[i * 4 + 1] = s;
      into[i * 4 + 2] = at.dx - (c - s) * cell / 2;
      into[i * 4 + 3] = at.dy - (s + c) * cell / 2;
    }

    final fire = _fire(hot);
    final smoke = Color.lerp(const Color(0xFF5B4A44), const Color(0xFFE9D9C6), light)!;
    write(places, used);
    cuts
      ..[used * 4] = p.picture * cell
      ..[used * 4 + 2] = (p.picture + 1) * cell
      ..[used * 4 + 3] = cell;
    colours[used] = _seen(Color.lerp(smoke, fire, _smooth(hot.clamp(0.0, 1.0)))!, alpha, night);
    used++;
    if (hot < 0.12) return;
    write(glowPlaces, glows);
    glowCuts
      ..[glows * 4] = SmokeSheet.smokes * cell
      ..[glows * 4 + 2] = (SmokeSheet.smokes + 1) * cell
      ..[glows * 4 + 3] = cell;
    glowColours[glows] = _seen(fire, alpha * hot * (t < 1.2 ? 0.34 - 0.15 * t : 0.16), night);
    glows++;
  }

  for (final p in _puffs) {
    final side = math.cos(p.round), near = math.sin(p.round);
    switch (p.part) {
      case _Part.dust:
        // Thrown out along the ground, and gone when the cloud has grown.
        final out = (0.06 + 0.44 * _slowing(_part(t, 0.1, 4.4), 2.6)) * (0.55 + 0.45 * p.deep);
        final alpha = _smooth(_part(t, 0.12, 0.5)) * (1 - _smooth(_part(t, 2.2, 5.2))) * 0.6;
        final up = 0.015 + 0.055 * p.apart * _part(t, 0.1, 2);
        stamp(p, side * out, up, near * out, (0.1 + 0.15 * _part(t, 0, 4)) * p.size, alpha, heat * (0.9 - t), 0.55);
      case _Part.stem:
        // Drawn up into the cap, round and round.
        final h = (p.apart + t * 0.16) % 1.0, top = capAt - thick * 0.2;
        final wide = 0.03 + 0.085 * math.pow(1 - h, 3) + 0.05 * math.pow(h, 5);
        final swirl = p.round + t * 0.7;
        final ends = _smooth((h / 0.1).clamp(0, 1)) * _smooth(((1 - h) / 0.08).clamp(0, 1));
        stamp(
          p,
          math.cos(swirl) * wide,
          h * top + 0.01,
          math.sin(swirl) * wide,
          (0.13 + 0.05 * math.pow(1 - h, 2)) * p.size,
          risen * ends,
          heat * (0.12 + 0.8 * h * h) * (0.75 + 0.5 * p.deep),
          0.28 + 0.3 * (0.5 - 0.5 * side),
        );
      case _Part.cap:
        final phi = p.roll - t * (0.55 + 0.35 * heat), over = math.sin(phi), inward = 0.5 - 0.5 * math.cos(phi);
        final wide = ring * (0.35 + 0.65 * math.sqrt(p.apart)) + thick * p.deep * math.cos(phi);
        // Flatter below than above, like a cap.
        final up = capAt + thick * p.deep * over * (over > 0 ? 1.15 : 0.7) + 0.02;
        // The fire is inside and below; the near side of the roll covers it.
        final hot = heat * (0.06 + 0.66 * inward * inward + 0.42 * math.max(0, -over)) * (1.15 - 0.45 * near) * p.size;
        stamp(
          p,
          side * wide,
          up,
          near * wide,
          thick * 1.95 * p.size,
          born,
          // Right after it goes off all of it is fire.
          math.max(hot, 1.25 * (1 - _part(t, 0.3, 1.5))),
          (0.4 + 0.42 * over + 0.14 * -side).clamp(0.0, 1.0),
        );
    }
  }

  canvas
    ..drawRawAtlas(
      sheet.image,
      Float32List.sublistView(places, 0, used * 4),
      Float32List.sublistView(cuts, 0, used * 4),
      Int32List.sublistView(colours, 0, used),
      BlendMode.modulate,
      null,
      Paint()..filterQuality = FilterQuality.low,
    )
    ..drawRawAtlas(
      sheet.image,
      Float32List.sublistView(glowPlaces, 0, glows * 4),
      Float32List.sublistView(glowCuts, 0, glows * 4),
      Int32List.sublistView(glowColours, 0, glows),
      BlendMode.modulate,
      null,
      Paint()
        ..filterQuality = FilterQuality.low
        ..blendMode = BlendMode.plus,
    );
}

/// The colour of something this hot, from dull red to white.
Color _fire(double hot) {
  const steps = [Color(0xFF5E1206), Color(0xFFC93A0A), Color(0xFFFF7A1A), Color(0xFFFFC24A), Color(0xFFFFF6DC)];
  final at = hot.clamp(0.0, 1.0) * (steps.length - 1), i = math.min(at.floor(), steps.length - 2);
  return Color.lerp(steps[i], steps[i + 1], at - i)!;
}

/// In night vision only red, as bright as the colour was.
int _seen(Color c, double alpha, bool night) {
  var colour = c;
  if (night) {
    final bright = math.pow(c.computeLuminance(), 1 / 2.2).toDouble();
    colour = Color.from(alpha: 1, red: bright, green: 0, blue: 0);
  }
  return colour.withValues(alpha: alpha.clamp(0.0, 1.0)).toARGB32();
}

/// The rest of the explosion: the light, the shock wave and what flies about.
/// [reach] is how far the shock wave goes, in pixels.
void paintBlast(Canvas canvas, Size size, Offset ground, double height, double reach, double t, {bool night = false}) {
  if (t <= 0 || t >= BlastTimes.end) return;
  Color seen(Color c, double alpha) => Color(_seen(c, alpha, night));
  final all = Offset.zero & size;

  // Against that light everything else looks dark, as to an eye or a camera.
  // On a pale map this is what makes the fire bright.
  final dark = _smooth(_part(t, 0.02, 0.3)) * (1 - _smooth(_part(t, 1.6, 4.6)));
  canvas.drawRect(
    all,
    Paint()..color = (night ? Colors.black : const Color(0xFF0A0604)).withValues(alpha: 0.62 * dark),
  );

  // What it lights up, for as long as it burns.
  final light = math.exp(-t / 1.5) * _part(t, 0, 0.1);
  final wide = height * (0.7 + 0.5 * _part(t, 0, 2));
  canvas.drawRect(
    all,
    Paint()
      ..blendMode = BlendMode.plus
      ..shader = RadialGradient(
        colors: [
          seen(const Color(0xFFFFA23C), 0.75 * light),
          seen(const Color(0xFFFF5A14), 0.28 * light),
          seen(const Color(0xFFFF5A14), 0),
        ],
        stops: const [0, 0.4, 1],
      ).createShader(Rect.fromCircle(center: ground, radius: wide)),
  );

  // The shock wave: a hard bright edge, and the squeezed air behind it.
  final out = shockFront(t);
  if (out > 0 && out < 1) {
    final radius = math.max(1.0, reach * out), left = 1 - _smooth(_part(t, 1.8, BlastTimes.front));
    final band = (34 / radius).clamp(0.02, 0.6);
    canvas
      ..drawCircle(
        ground,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              seen(const Color(0xFFFF7A2A), 0),
              seen(const Color(0xFFFF8A3A), 0.16 * left),
              seen(const Color(0xFFFFE2B4), 0.8 * left),
            ],
            stops: [1 - band, 1 - band * 0.4, 1],
          ).createShader(Rect.fromCircle(center: ground, radius: radius)),
      )
      ..drawCircle(
        ground,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = seen(const Color(0xFFFFF8E8), 0.9 * left),
      )
      // A dark line outside it, so it shows on a pale map.
      ..drawCircle(
        ground,
        radius + 2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = seen(const Color(0xFF3A1A0A), 0.5 * left),
      );
  }
}

/// What is in front of the cloud: the sparks, and first of all the flash.
void paintBlastFront(Canvas canvas, Size size, Offset ground, double height, double t, {bool night = false}) {
  if (t <= 0 || t >= BlastTimes.end) return;
  Color seen(Color c, double alpha) => Color(_seen(c, alpha, night));

  final dice = math.Random(3);
  final spark = Paint()
    ..blendMode = BlendMode.plus
    ..strokeCap = StrokeCap.round;
  for (var i = 0; i < 46; i++) {
    final angle = math.pi * (0.06 + 0.88 * dice.nextDouble()), fast = 0.35 + 0.75 * dice.nextDouble();
    final lives = 0.9 + 1.1 * dice.nextDouble(), age = t - 0.08;
    if (age <= 0 || age > lives) continue;
    Offset at(double s) {
      final drag = (1 - math.exp(-1.6 * s)) / 1.6;
      return ground + Offset(math.cos(angle) * fast * drag, -math.sin(angle) * fast * drag + 0.16 * s * s) * height;
    }

    final left = 1 - age / lives;
    canvas.drawLine(
      at(math.max(0, age - 0.07)),
      at(age),
      spark
        ..strokeWidth = (0.004 + 0.007 * left) * height
        ..color = seen(_fire(0.45 + 0.55 * left), left),
    );
  }

  // One flash that fades, never a flicker. None for eyes used to the dark.
  if (!night) {
    final flash = _part(t, 0, 0.06) * math.exp(-math.max(0, t - 0.06) / 0.16);
    if (flash > 0.01) {
      canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFFF8E6).withValues(alpha: 0.94 * flash));
    }
  }
}

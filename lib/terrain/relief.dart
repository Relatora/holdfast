/// Draws hills: light and shade as if the sun stood in the north-west, and
/// lines of equal height with their metres.
///
/// Plain arithmetic on numbers, so that it can run beside the app and be
/// tested without one.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'height_tile.dart';

/// How to draw it: the colours are 0xRRGGBB.
class ReliefInk {
  const ReliefInk({
    required this.shade,
    required this.light,
    required this.line,
    required this.halo,
    required this.shadeStrength,
    required this.lightStrength,
    required this.lineStrength,
  });

  final int shade, light, line;

  /// Around the metres, so that they read over the lines.
  final int halo;
  final double shadeStrength, lightStrength, lineStrength;
}

/// One picture to draw: the heights under a map tile with [margin] more all
/// round, and how the picture lies on them.
class ReliefJob {
  const ReliefJob({
    required this.heights,
    required this.across,
    required this.span,
    required this.offsetX,
    required this.offsetY,
    required this.size,
    required this.metersPerPixel,
    required this.zoom,
    required this.ink,
  });

  static const margin = 4;

  /// [across] by [across] of them.
  final Float32List heights;
  final int across;

  /// How many heights the picture is wide, and where its corner is.
  final double span, offsetX, offsetY;

  /// The picture's side in pixels, and what one is on the ground.
  final int size;
  final double metersPerPixel;
  final int zoom;
  final ReliefInk ink;
}

/// "200" on the line that is 200 m up.
class HeightLabel {
  const HeightLabel(this.x, this.y, this.angle, this.meters);
  final double x, y;

  /// Along the line, and never upside down.
  final double angle;
  final int meters;
}

class ReliefPicture {
  const ReliefPicture(this.pixels, this.labels);

  /// Premultiplied RGBA.
  final Uint8List pixels;
  final List<HeightLabel> labels;
}

/// Metres between two lines at [zoom], or null when there is no room for
/// lines. The same for the whole map, or lines would end at a tile's edge.
int? lineSpacing(int zoom) => switch (zoom) {
  >= 15 => 5,
  >= 13 => 10,
  12 => 20,
  11 => 50,
  _ => null,
};

ReliefPicture drawRelief(ReliefJob job) {
  final n = job.size, w = n + 2;
  final h = _smooth(job, w);
  final pixels = Uint8List(n * n * 4);
  final ink = job.ink;
  final spacing = lineSpacing(job.zoom);

  // From far away real slopes are too gentle to see: they are drawn steeper.
  final steeper = 1.7 * math.pow(2, (12 - job.zoom).clamp(0, 8) * 0.25);
  final perPixel = steeper / (2 * job.metersPerPixel);
  const flat = math.sqrt1_2;
  final wide = n / 256;

  for (var y = 0; y < n; y++) {
    for (var x = 0; x < n; x++) {
      final i = (y + 1) * w + x + 1;
      final here = h[i];
      final gx = h[i + 1] - h[i - 1], gy = h[i + w] - h[i - w];

      // The sun: 45 degrees up, from the top left.
      final dx = gx * perPixel, dy = gy * perPixel;
      final lit = (0.5 * dx + 0.5 * dy + flat) / math.sqrt(dx * dx + dy * dy + 1) - flat;
      var alpha = 0.0;
      var color = ink.shade;
      // The sea floor is not a landscape anybody walks.
      if (here > -90) {
        if (lit < 0) {
          alpha = math.min(0.62, -lit * 1.5) * ink.shadeStrength;
        } else {
          alpha = math.min(0.62, lit * 1.9) * ink.lightStrength;
          color = ink.light;
        }
      }

      if (spacing != null && here > spacing / 2) {
        final slope = math.sqrt(gx * gx + gy * gy) / 2;
        final step = (here / spacing).round();
        final off = (here - step * spacing).abs() / math.max(slope, 1e-6);
        final bold = step % 5 == 0;
        final half = (bold ? 0.95 : 0.5) * wide;
        var line = (half + 0.6 - off).clamp(0.0, 1.0);
        // On a plain a line would spread into a blot.
        line *= (slope / (spacing * 0.0012 / wide)).clamp(0.0, 1.0);
        // Where a slope is so steep that the lines run together, only the
        // bold ones stay.
        if (!bold) line *= ((spacing / math.max(slope, 1e-6)) / (5 * wide) - 0.4).clamp(0.0, 1.0);
        line *= ink.lineStrength * (bold ? 1.0 : 0.62);
        if (line > 0) {
          // The line over the shade.
          final out = line + alpha * (1 - line);
          int mix(int shift) =>
              ((((ink.line >> shift) & 255) * line + ((color >> shift) & 255) * alpha * (1 - line))).round();
          final p = (y * n + x) * 4;
          pixels[p] = mix(16);
          pixels[p + 1] = mix(8);
          pixels[p + 2] = mix(0);
          pixels[p + 3] = (out * 255).round();
          continue;
        }
      }
      if (alpha <= 0) continue;
      final p = (y * n + x) * 4;
      pixels[p] = (((color >> 16) & 255) * alpha).round();
      pixels[p + 1] = (((color >> 8) & 255) * alpha).round();
      pixels[p + 2] = ((color & 255) * alpha).round();
      pixels[p + 3] = (alpha * 255).round();
    }
  }
  return ReliefPicture(pixels, spacing == null ? const [] : _labels(h, w, n, spacing * 5));
}

/// The heights at every pixel, and one more all round. A cubic B-spline,
/// which rounds off the steps in the survey instead of drawing them.
Float32List _smooth(ReliefJob job, int w) {
  final across = job.across, step = job.span / job.size;
  final weights = Float64List(w * 8);
  // For each pixel, along x and along y: its first height and four weights.
  final firstX = Int32List(w), firstY = Int32List(w);
  void weigh(Int32List first, int base, double offset) {
    for (var i = 0; i < w; i++) {
      final u = offset + (i - 0.5) * step - 0.5;
      final f = u.floor(), t = u - f;
      first[i] = f - 1;
      final s = 1 - t, at = i * 8 + base;
      weights[at] = s * s * s / 6;
      weights[at + 1] = (3 * t * t * t - 6 * t * t + 4) / 6;
      weights[at + 2] = (3 * s * s * s - 6 * s * s + 4) / 6;
      weights[at + 3] = t * t * t / 6;
    }
  }

  weigh(firstX, 0, job.offsetX);
  weigh(firstY, 4, job.offsetY);
  final rows = Float32List(across * w);
  for (var r = 0; r < across; r++) {
    for (var i = 0; i < w; i++) {
      var sum = 0.0;
      for (var k = 0; k < 4; k++) {
        sum += weights[i * 8 + k] * job.heights[r * across + (firstX[i] + k).clamp(0, across - 1)];
      }
      rows[r * w + i] = sum;
    }
  }
  final out = Float32List(w * w);
  for (var j = 0; j < w; j++) {
    for (var k = 0; k < 4; k++) {
      final weight = weights[j * 8 + 4 + k], row = (firstY[j] + k).clamp(0, across - 1) * w;
      for (var i = 0; i < w; i++) {
        out[j * w + i] += weight * rows[row + i];
      }
    }
  }
  return out;
}

/// A place for the metres on up to two bold lines, well inside the picture
/// and where the line runs straight.
List<HeightLabel> _labels(Float32List h, int w, int n, int bold) {
  final found = <(double, HeightLabel)>[];
  final edge = (n * 0.16).round(), reach = (n * 0.05).round();
  for (var y = edge; y < n - edge; y += 3) {
    for (var x = edge; x < n - edge; x += 3) {
      final i = (y + 1) * w + x + 1;
      final gx = (h[i + 1] - h[i - 1]) / 2, gy = (h[i + w] - h[i - w]) / 2;
      final slope = math.sqrt(gx * gx + gy * gy);
      if (slope < bold * 0.0006) continue;
      final step = (h[i] / bold).round();
      if (step <= 0) continue;
      final level = step * bold.toDouble();
      if ((h[i] - level).abs() > slope * 1.5) continue;
      // Along the line both ways: how far has it bent away?
      final tx = -gy / slope, ty = gx / slope;
      double away(int d) {
        final px = (x + tx * d).round().clamp(0, n - 1), py = (y + ty * d).round().clamp(0, n - 1);
        return (h[(py + 1) * w + px + 1] - level).abs() / slope;
      }

      final bend = away(reach) + away(-reach);
      if (bend > reach * 0.5) continue;
      var angle = math.atan2(ty, tx);
      if (angle > math.pi / 2) angle -= math.pi;
      if (angle < -math.pi / 2) angle += math.pi;
      found.add((bend, HeightLabel(x.toDouble(), y.toDouble(), angle, step * bold)));
    }
  }
  found.sort((a, b) => a.$1.compareTo(b.$1));
  final out = <HeightLabel>[];
  for (final (_, label) in found) {
    if (out.every((o) => math.sqrt(math.pow(o.x - label.x, 2) + math.pow(o.y - label.y, 2)) > n * 0.45)) out.add(label);
    if (out.length == 2) break;
  }
  return out;
}

/// The part of the heights a picture of map tile ([z], [x], [y]) needs, put
/// together from the tiles [of] returns around it. Null when the one under
/// its middle isn't there.
Future<ReliefJob?> planRelief(
  int z,
  int x,
  int y, {
  required Future<HeightTile?> Function(int z, int x, int y) of,
  required ReliefInk ink,
  int size = 512,
}) async {
  const side = HeightTile.side, margin = ReliefJob.margin;
  // The finest there is. Without a signal, a big downloaded map has only the
  // coarser heights.
  var from = math.min(z, HeightTile.finest);
  HeightTile? found;
  for (final coarsest = math.max(4, from - 5); from >= coarsest; from--) {
    final shift = z - from;
    if ((found = await of(from, x >> shift, y >> shift)) != null) break;
  }
  if (found == null) return null;
  final middle = found;
  final split = 1 << (z - from);
  final span = side / split;
  // The corner of the picture, counted in heights from the map's corner.
  final left = x * span, top = y * span;
  final x0 = left.floor() - margin, y0 = top.floor() - margin;
  final across = span.ceil() + 2 * margin + 1;

  final tiles = <(int, int), HeightTile?>{};
  final wanted = {
    for (final cx in [x0, x0 + across - 1])
      for (final cy in [y0, y0 + across - 1]) ((cx / side).floor(), (cy / side).floor()),
  };
  for (var tx = (x0 / side).floor(); tx <= ((x0 + across - 1) / side).floor(); tx++) {
    for (var ty = (y0 / side).floor(); ty <= ((y0 + across - 1) / side).floor(); ty++) {
      wanted.add((tx, ty));
    }
  }
  await Future.wait([
    for (final (tx, ty) in wanted) of(from, tx, ty).then((tile) => tiles[(tx, ty)] = tile),
  ]);

  final heights = Float32List(across * across);
  final home = ((left + span / 2) ~/ side, (top + span / 2) ~/ side);
  for (var r = 0; r < across; r++) {
    for (var c = 0; c < across; c++) {
      final gx = x0 + c, gy = y0 + r;
      final key = ((gx / side).floor(), (gy / side).floor());
      final tile = tiles[key];
      heights[r * across + c] = tile != null
          ? tile.at(gx % side, gy % side)
          // No neighbour: carry on level from the edge.
          : middle.at(
              (gx - home.$1 * side).clamp(0, side - 1),
              (gy - home.$2 * side).clamp(0, side - 1),
            );
    }
  }
  final n = math.pow(2, z);
  final lat = math.atan(_sinh(math.pi * (1 - 2 * (y + 0.5) / n)));
  return ReliefJob(
    heights: heights,
    across: across,
    span: span,
    offsetX: left - x0,
    offsetY: top - y0,
    size: size,
    metersPerPixel: 40075016.7 * math.cos(lat) / n / size,
    zoom: z,
    ink: ink,
  );
}

double _sinh(double v) => (math.exp(v) - math.exp(-v)) / 2;

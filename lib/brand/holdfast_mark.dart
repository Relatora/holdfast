/// The Holdfast mark: a beacon that stays lit inside a cage that holds, over
/// the contour lines of a topographic map.
///
/// * The contour lines are the map: the app is a map first.
/// * The cage is what keeps working when the internet doesn't. It has the lines
///   of a globe, which is what it is made of in the intro.
/// * The amber beacon is you, still lit, still sending.
///
/// One painter draws the launcher icon (rendered to PNGs by
/// `tool/render_icons_test.dart`) and the animated splash screen, which
/// drives the [MarkProgress] values to assemble the mark piece by piece.
/// Everything is drawn in a unit square scaled to the canvas, so it is
/// sharp at any size.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// The mark's palette: the app's dark "tactical" theme.
abstract final class MarkColors {
  static const slate = Color(0xFF0F1417);
  static const slateLight = Color(0xFF22303A);
  static const contour = Color(0xFF3FC1A8); // the theme's teal
  static const cage = Color(0xFFF4EFE6); // the theme's sand, as bright metal
  static const beacon = Color(0xFFFFB020); // the theme's amber
}

/// How far each part of the mark has been drawn, 0 to 1. All 1 is the
/// finished mark (the icon); the splash screen animates them.
@immutable
class MarkProgress {
  const MarkProgress({this.contours = 1, this.cage = 1, this.beacon = 1, this.signal = 1, this.flicker = 0});

  static const complete = MarkProgress();

  /// The contour lines, drawn outward from the summit.
  final double contours;

  /// The cage: its outline first, then the bars.
  final double cage;

  /// The beacon's light, from out to fully lit.
  final double beacon;

  /// The signal arcs either side of the beacon.
  final double signal;

  /// 0 to 1: how much a passing solar storm disturbs the contour lines
  /// (the splash screen's shockwave). The cage and beacon never flicker.
  final double flicker;
}

/// Which layers to draw. The launcher icon needs them separately on
/// Android (an adaptive icon is a background and a foreground the system
/// masks and moves), and as one picture everywhere else.
enum MarkLayers {
  /// Rounded tile, contours, cage and beacon: the whole icon.
  full,

  /// Square slate background with contours, edge to edge.
  background,

  /// Cage and beacon only, on transparent, sized for the part of an adaptive
  /// icon that Android shows.
  foreground,

  /// The foreground as one flat colour, for Android's themed icons.
  monochrome,

  /// Contours, cage and beacon with no tile, for the splash screen, which
  /// draws on its own slate background.
  splash,
}

class HoldfastMarkPainter extends CustomPainter {
  /// How much of an adaptive icon Android shows: the middle 72 of its 108 dp,
  /// under a mask of the phone's choosing. The rest is for when it moves. The
  /// feet of the cage still fit in a circle.
  static const _shown = 72 / 108;

  /// The mark's measures, for a mark of size one. The intro ends on them.
  static const middle = Offset(0.5, 0.5), beacon = Offset(0.5, 0.54);
  static const radius = 0.39, edge = 0.046, bar = 0.02;

  /// How wide the pairs of bars are, and how high the one across, as parts of
  /// the radius.
  static const meridians = [0.4, 0.78], parallel = 0.6;

  const HoldfastMarkPainter({this.progress = MarkProgress.complete, this.layers = MarkLayers.full});

  final MarkProgress progress;
  final MarkLayers layers;

  @override
  void paint(Canvas canvas, Size size) {
    final side = math.min(size.width, size.height);
    canvas.save();
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    canvas.scale(side);

    switch (layers) {
      case MarkLayers.full:
        // A squircle-ish tile (iOS-like corner radius), clipped so the
        // contours stay inside it.
        final tile = RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, 1, 1), const Radius.circular(0.225));
        canvas.clipRRect(tile);
        _background(canvas);
        _contours(canvas);
        _cageAndBeacon(canvas, scale: 1);
      case MarkLayers.background:
        _background(canvas);
        _contours(canvas, scale: _shown, rings: 12);
      case MarkLayers.foreground:
        _cageAndBeacon(canvas, scale: _shown);
      case MarkLayers.monochrome:
        _cageAndBeacon(canvas, scale: _shown, flat: Colors.white);
      case MarkLayers.splash:
        _contours(canvas);
        _cageAndBeacon(canvas, scale: 1);
    }
    canvas.restore();
  }

  void _background(Canvas canvas) {
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 1, 1),
      Paint()
        ..shader = ui.Gradient.radial(
          const Offset(0.5, 0.42),
          0.75,
          const [MarkColors.slateLight, MarkColors.slate],
        ),
    );
  }

  /// Closed contour lines around a summit in the middle of the cage, each
  /// a circle bent by a few slow sine waves so they read as terrain, not a
  /// target. Deterministic: the icon is the same on every render.
  void _contours(Canvas canvas, {double scale = 1, int rings = 8}) {
    const summit = Offset(0.5, 0.5);
    canvas.save();
    _scaleAboutMiddle(canvas, scale);
    for (var i = 0; i < rings; i++) {
      // Rings appear from the summit outward as [progress.contours] grows.
      final start = i / rings * 0.7;
      final t = ((progress.contours - start) / 0.3).clamp(0.0, 1.0);
      if (t <= 0) continue;
      final radius = 0.09 + i * 0.085;
      final path = Path();
      const steps = 96;
      for (var s = 0; s <= steps; s++) {
        final a = s / steps * 2 * math.pi;
        // Each ring gets its own wobble, and the outer ones wobble more.
        final wobble = 1 +
            (0.06 + i * 0.012) * math.sin(3 * a + i * 0.9) +
            0.035 * math.sin(5 * a - i * 1.7) +
            0.02 * math.cos(2 * a + i * 2.3);
        // The storm shakes the lines: a fast ripple scaled by flicker.
        final shake = progress.flicker * 0.018 * math.sin(14 * a + i * 3.1);
        final r = radius * wobble + shake;
        final p = Offset(summit.dx + r * math.cos(a), summit.dy + r * 0.86 * math.sin(a));
        s == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      path.close();
      // Index contours (every third) are bolder, as on printed maps.
      final index = i % 3 == 2;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = index ? 0.011 : 0.006
        ..strokeJoin = StrokeJoin.round
        ..color = MarkColors.contour.withValues(alpha: (index ? 0.32 : 0.18) * (1 - progress.flicker * 0.5));
      canvas.drawPath(t < 1 ? _trim(path, t) : path, paint);
    }
    canvas.restore();
  }

  static void _scaleAboutMiddle(Canvas canvas, double scale) {
    canvas.translate(0.5, 0.5);
    canvas.scale(scale);
    canvas.translate(-0.5, -0.5);
  }

  /// The beacon in a cage that is most of a sphere, standing on a base line.
  /// [scale] shrinks it about the centre (for the adaptive icon); [flat]
  /// draws everything in one colour (the themed icon).
  void _cageAndBeacon(Canvas canvas, {required double scale, Color? flat}) {
    canvas.save();
    _scaleAboutMiddle(canvas, scale);

    final cageColor = flat ?? MarkColors.cage;
    final beaconColor = flat ?? MarkColors.beacon;

    // --- Beacon, inside and behind the bars -------------------------------
    final lit = progress.beacon;
    if (lit > 0) {
      if (flat == null) {
        // A warm glow filling the cage.
        canvas.drawCircle(
          beacon,
          0.36,
          Paint()
            ..shader = ui.Gradient.radial(beacon, 0.36, [
              beaconColor.withValues(alpha: 0.6 * lit),
              beaconColor.withValues(alpha: 0.0),
            ]),
        );
      }
      canvas.drawCircle(beacon, 0.1 * (0.6 + 0.4 * lit), Paint()..color = beaconColor.withValues(alpha: lit));
      if (flat == null) {
        canvas.drawCircle(beacon, 0.042 * lit, Paint()..color = const Color(0xFFFFF4D6).withValues(alpha: lit));
      }
    }

    // Two signal arcs either side: still sending.
    if (progress.signal > 0) {
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 0.038
        ..color = beaconColor.withValues(alpha: progress.signal);
      for (final (i, radius) in [0.165, 0.24].indexed) {
        final sweep = 0.9 * ((progress.signal * 2 - i).clamp(0.0, 1.0));
        if (sweep <= 0) continue;
        final rect = Rect.fromCircle(center: beacon, radius: radius);
        canvas.drawArc(rect, -sweep / 2, sweep, false, paint); // right
        canvas.drawArc(rect, math.pi - sweep / 2, sweep, false, paint); // left
      }
    }

    // --- The cage ----------------------------------------------------------
    const r = radius;
    const floor = 0.79; // where the sphere is cut off and stands
    // From the middle, how far below level the sphere meets the floor, and
    // how far to the side that is.
    final foot = math.asin((floor - middle.dy) / r);
    final footX = r * math.cos(foot);
    final c = progress.cage;
    if (c > 0) {
      final bar = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = cageColor;

      // Outline: it rises from both feet to the top, over a growing base.
      final outline = (c / 0.45).clamp(0.0, 1.0);
      final globe = Rect.fromCircle(center: middle, radius: r);
      final rise = (math.pi / 2 + foot) * outline;
      bar.strokeWidth = edge;
      canvas.drawArc(globe, math.pi - foot, rise, false, bar);
      canvas.drawArc(globe, foot, -rise, false, bar);
      final baseHalf = (footX + 0.05) * outline;
      canvas.drawLine(Offset(0.5 - baseHalf, floor), Offset(0.5 + baseHalf, floor), bar..strokeWidth = 0.052);

      // Bars: two pairs of meridians and one parallel high above the beacon,
      // so it reads as a sphere of mesh without a bar cutting through the
      // light, even at icon size.
      final bars = ((c - 0.45) / 0.55).clamp(0.0, 1.0);
      if (bars > 0) {
        bar.strokeWidth = HoldfastMarkPainter.bar;
        bar.color = cageColor.withValues(alpha: 0.9 * bars);
        for (final f in meridians) {
          final meridian = Rect.fromCenter(center: middle, width: 2 * r * f, height: 2 * r);
          canvas.drawArc(meridian, math.pi - foot, math.pi + 2 * foot, false, bar);
        }
        const h = parallel;
        final half = r * math.sqrt(1 - h * h);
        canvas.drawLine(Offset(0.5 - half, middle.dy - r * h), Offset(0.5 + half, middle.dy - r * h), bar);
      }
    }
    canvas.restore();
  }

  /// The first [t] of a path's length.
  static Path _trim(Path path, double t) {
    final out = Path();
    for (final metric in path.computeMetrics()) {
      out.addPath(metric.extractPath(0, metric.length * t), Offset.zero);
    }
    return out;
  }

  @override
  bool shouldRepaint(HoldfastMarkPainter old) =>
      old.layers != layers ||
      old.progress.contours != progress.contours ||
      old.progress.cage != progress.cage ||
      old.progress.beacon != progress.beacon ||
      old.progress.signal != progress.signal ||
      old.progress.flicker != progress.flicker;
}

/// The mark as a widget.
class HoldfastMark extends StatelessWidget {
  const HoldfastMark({super.key, this.size = 96, this.progress = MarkProgress.complete, this.layers = MarkLayers.full});

  final double size;
  final MarkProgress progress;
  final MarkLayers layers;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: HoldfastMarkPainter(progress: progress, layers: layers)),
      );
}

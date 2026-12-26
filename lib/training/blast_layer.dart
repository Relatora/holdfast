import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../hazards/effects/nuclear_effects.dart';
import '../hazards/effects/nuclear_view.dart';
import '../hazards/hazard_details.dart';
import '../map/scenes/scene_clock.dart';
import '../theme/night_filter.dart';
import 'mushroom_cloud.dart';

/// The bomb on the map of "Would you survive?": how far each effect reaches,
/// and a mushroom cloud on the place itself.
///
/// It goes off once, when the page opens: the shock wave runs out to the real
/// distances, and leaves each ring behind as it passes. Not again when the
/// bomb is moved, as a flash over the whole map with every tap is hard on the
/// eyes. With reduced motion or the battery saver the rings and a still cloud
/// are just there.
class BlastLayer extends StatefulWidget {
  const BlastLayer({
    super.key,
    required this.at,
    required this.bomb,
    required this.ready,
    required this.moves,
    required this.busy,
    required this.child,
  });

  final LatLng at;
  final NuclearDetails bomb;

  /// Whether the map shows where the bomb is. It goes off then.
  final bool ready;

  /// Whether anything may move. If not, the cloud is just there.
  final bool moves;

  /// Told whether the cloud is climbing and needs the map to itself.
  final ValueNotifier<bool> busy;

  /// A layer between the rings and the cloud.
  final Widget child;

  /// How tall the cloud is that marks the place, on a map this tall.
  static double markerHeight(double map) => (map * 0.25).clamp(48.0, 84.0);

  @override
  State<BlastLayer> createState() => BlastLayerState();
}

@visibleForTesting
class BlastLayerState extends State<BlastLayer> with SingleTickerProviderStateMixin {
  late final _boom = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: (BlastTimes.end * 1000).round()),
  )..addListener(_onBoom);
  SmokeSheet? _sheet = SmokeSheet.ready;

  /// The clock when the explosion ended: the marker rolls on from there.
  Duration _since = Duration.zero;

  /// From when it may go off until it is over.
  bool get goingOff => _due || _boom.isAnimating;
  bool _due = false;

  @override
  void initState() {
    super.initState();
    if (_sheet == null) {
      SmokeSheet.make().then((sheet) {
        if (!mounted) return;
        setState(() => _sheet = sheet);
        _go();
      });
    }
  }

  @override
  void didUpdateWidget(BlastLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.moves) {
      // Switched off, perhaps in the middle of one.
      _due = false;
      _boom.stop();
      if (widget.busy.value) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.busy.value = false;
        });
      }
    } else if (widget.ready && !oldWidget.ready) {
      _due = true;
      // It tells [BlastLayer.busy], which nothing may do in a build.
      WidgetsBinding.instance.addPostFrameCallback((_) => _go());
    }
  }

  void _go() {
    if (!mounted || !_due || _sheet == null) return;
    setState(() => _due = false);
    _boom.forward(from: 0);
  }

  void _onBoom() {
    widget.busy.value = _boom.isAnimating && _boom.value * BlastTimes.end < BlastTimes.grown;
    if (_boom.isCompleted) setState(() => _since = SceneClock.instance.elapsed);
  }

  @override
  void dispose() {
    _boom.dispose();
    super.dispose();
  }

  /// Seconds since it went off. A cloud that may not move is an old one.
  double get _age => !widget.moves
      ? 30
      : _boom.isAnimating
      ? _boom.value * BlastTimes.end
      : BlastTimes.end + (SceneClock.instance.elapsed - _since).inMilliseconds / 1000;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context), rings = nuclearEffects(widget.bomb), sheet = _sheet;
    final ground = camera.latLngToScreenOffset(widget.at), night = isNightVision(context);
    return Stack(
      children: [
        if (!goingOff) NightFilter(on: night, child: nuclearRingsAt(widget.at, rings)),
        widget.child,
        if (sheet != null && widget.ready && !_due)
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _BlastPainter(
                    sheet: sheet,
                    age: () => _age,
                    ground: ground,
                    rings: [
                      for (final ring in rings)
                        (
                          nightSafe(context, ring.kind.color),
                          // As a circle layer measures it.
                          (camera.latLngToScreenOffset(const Distance().offset(widget.at, ring.radiusMeters, 180)) -
                                  ground)
                              .distance,
                        ),
                    ],
                    grown: _grown(camera, ground),
                    marker: BlastLayer.markerHeight(camera.nonRotatedSize.height),
                    night: night,
                    repaint: !widget.moves
                        ? null
                        : _boom.isAnimating
                        ? _boom
                        : SceneClock.instance,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// How tall the cloud gets: a bigger bomb's is taller, though not by as
  /// much as it really is, and all of it is to be seen.
  double _grown(MapCamera camera, Offset ground) {
    final size = camera.nonRotatedSize, power = math.log(widget.bomb.yieldKt.clamp(0.01, 1e5)) / math.ln10;
    final room = math.min(size.shortestSide * 0.86, ground.dy - 8) * 1.06; // The cap ends a little lower.
    return math.max(BlastLayer.markerHeight(size.height) * 1.3, room) * (0.82 + 0.18 * (power + 2) / 7);
  }
}

class _BlastPainter extends CustomPainter {
  _BlastPainter({
    required this.sheet,
    required this.age,
    required this.ground,
    required this.rings,
    required this.grown,
    required this.marker,
    required this.night,
    super.repaint,
  });

  final SmokeSheet sheet;
  final double Function() age;
  final Offset ground;

  /// The colour of each ring, and how far it reaches in pixels.
  final List<(Color, double)> rings;
  final double grown, marker;
  final bool night;

  @override
  void paint(Canvas canvas, Size size) {
    final t = age(), over = t >= BlastTimes.end;
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    if (!over) {
      final reach = rings.fold(0.0, (most, ring) => math.max(most, ring.$2)), front = reach * shockFront(t);
      for (final (color, radius) in rings.reversed) {
        if (radius > front) continue;
        canvas
          ..drawCircle(ground, radius, Paint()..color = color.withValues(alpha: ringFill))
          ..drawCircle(
            ground,
            radius,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = ringLine
              ..color = color,
          );
      }
      paintBlast(canvas, size, ground, grown, reach, t, night: night);
    }
    final small = ((t - BlastTimes.grown) / (BlastTimes.end - BlastTimes.grown)).clamp(0.0, 1.0);
    final height = grown + (marker - grown) * Curves.easeInOutCubic.transform(small);
    paintMushroomCloud(canvas, ground, height, t, sheet: sheet, night: night);
    if (!over) paintBlastFront(canvas, size, ground, grown, t, night: night);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BlastPainter old) => true;
}

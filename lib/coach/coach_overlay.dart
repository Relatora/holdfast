import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/holdfast_colors.dart';
import '../theme/motion.dart';
import 'coach_step.dart';
import 'coach_target.dart';

/// Points at [spot]: a ring round it, a finger on it if it is to be
/// touched, and a few words beside it. It takes no touches, so the real
/// control under the finger can be pressed.
class CoachOverlay extends StatefulWidget {
  const CoachOverlay({
    super.key,
    required this.says,
    this.spot,
    this.act = CoachAct.tap,
    this.pressed = false,
    this.dim = false,
  });

  /// Null for nothing yet: only the darkness, between two steps.
  final String? says;

  /// Null when there is nothing to point at: the words stand alone.
  final CoachSpot? spot;
  final CoachAct act;

  /// The finger is down.
  final bool pressed;

  /// Darkens everything else.
  final bool dim;

  @override
  State<CoachOverlay> createState() => _CoachOverlayState();
}

class _CoachOverlayState extends State<CoachOverlay> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300));

  /// What it points at can move: a sheet sliding in, a map being dragged.
  Timer? _follow;
  Rect? _rect;

  @override
  void initState() {
    super.initState();
    _rect = widget.spot?.rect;
    _follow = Timer.periodic(const Duration(milliseconds: 60), (_) => _look());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.disableAnimationsOf(context);
    Motion.enabledNow(context) ? _pulse.repeat() : _pulse.stop();
  }

  @override
  void didUpdateWidget(CoachOverlay old) {
    super.didUpdateWidget(old);
    _rect = widget.spot?.rect;
  }

  void _look() {
    final now = widget.spot?.rect;
    if (now != _rect) setState(() => _rect = now);
  }

  @override
  void dispose() {
    _follow?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    final night = colors.onField == HoldfastColors.night.onField;
    final light = night ? colors.onChrome : HoldfastColors.dusk.soon;
    final moves = Motion.enabled(context);
    final glide = moves ? const Duration(milliseconds: 420) : Duration.zero;
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, box) {
          final size = box.biggest;
          final safe = MediaQuery.paddingOf(context);
          final hole = _rect?.inflate(5).intersect((Offset.zero & size).deflate(4));
          final ring = hole == null || hole.isEmpty ? null : hole;
          return Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _RingPainter(ring: ring, pulse: _pulse, light: light, dim: widget.dim, night: night),
                ),
              ),
              if (ring != null && widget.act != CoachAct.look)
                AnimatedPositioned(
                  duration: glide,
                  curve: Curves.easeInOutCubic,
                  // The tip of the finger is what points. Low and to the right,
                  // where it covers the least of a label.
                  left: ring.center.dx + math.min(ring.width * 0.26, 34) - 18,
                  top: ring.top + ring.height * 0.62 - 6,
                  child: AnimatedScale(
                    scale: widget.pressed ? 0.8 : 1,
                    alignment: const Alignment(-0.2, -0.8),
                    duration: moves ? const Duration(milliseconds: 120) : Duration.zero,
                    child: _Finger(color: night ? colors.onChrome : Colors.white, night: night),
                  ),
                ),
              if (widget.says case final says?) _words(says, size, safe, ring, colors, light),
            ],
          );
        },
      ),
    );
  }

  /// Beside the ring, on whichever side has more room.
  Widget _words(String says, Size size, EdgeInsets safe, Rect? ring, HoldfastColors colors, Color light) {
    const width = 330.0, edge = 18.0;
    final wide = math.min(width, size.width - edge * 2);
    final bubble = Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 13),
        decoration: BoxDecoration(
          color: colors.chrome,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: light, width: 3),
          boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 14, offset: Offset(0, 4))],
        ),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.5,
          child: Text(
            says,
            style: TextStyle(color: colors.onChrome, fontSize: 17, height: 1.3, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
    if (ring == null) {
      return Positioned(left: (size.width - wide) / 2, width: wide, top: size.height * 0.36, child: bubble);
    }
    final left = (ring.center.dx - wide / 2).clamp(edge, math.max(edge, size.width - edge - wide)).toDouble();
    final above = ring.top - safe.top, below = size.height - safe.bottom - ring.bottom;
    // The finger hangs down from what it touches, so below needs more room.
    final finger = widget.act == CoachAct.look ? 0.0 : math.max(0.0, 44 - ring.height * 0.38);
    return above > below
        ? Positioned(left: left, width: wide, bottom: size.height - ring.top + 12, child: bubble)
        : Positioned(left: left, width: wide, top: ring.bottom + 12 + finger, child: bubble);
  }
}

/// A hand with an outline, so it shows on a white button and a dark map.
class _Finger extends StatelessWidget {
  const _Finger({required this.color, required this.night});
  final Color color;
  final bool night;

  @override
  Widget build(BuildContext context) => Icon(
    Icons.touch_app_rounded,
    size: 46,
    color: color,
    shadows: [
      for (final by in const [Offset(1.6, 0), Offset(-1.6, 0), Offset(0, 1.6), Offset(0, -1.6)])
        Shadow(color: night ? Colors.black : const Color(0xFF0D2024), offset: by, blurRadius: 1),
      const Shadow(color: Color(0x66000000), blurRadius: 10, offset: Offset(0, 4)),
    ],
  );
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.ring, required this.pulse, required this.light, required this.dim, required this.night})
    : super(repaint: pulse);

  final Rect? ring;
  final Animation<double> pulse;
  final Color light;
  final bool dim, night;

  @override
  void paint(Canvas canvas, Size size) {
    final hole = ring;
    final shape = hole == null
        ? null
        : RRect.fromRectAndRadius(hole, Radius.circular(math.min(20, hole.shortestSide / 2)));
    if (dim) {
      canvas.drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(Offset.zero & size)
          ..addRRect(shape ?? RRect.zero),
        Paint()..color = const Color(0x73000000),
      );
    }
    if (shape == null) return;
    Paint line(Color color, double width) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = color;
    canvas
      ..drawRRect(shape, line(night ? Colors.black : const Color(0xFF0D2024), 7))
      ..drawRRect(shape, line(light, 4));
    // One ring leaves it and fades, again and again: the eye goes there.
    final t = pulse.value;
    if (t > 0) canvas.drawRRect(shape.inflate(t * 14), line(light.withValues(alpha: 1 - t), 3));
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.ring != ring || old.light != light || old.dim != dim;
}

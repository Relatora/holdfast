/// The thank-you for a report made on the road: what you reported, large,
/// with a tick, and then it drops onto the map where you are. A second and a
/// half, and nothing to press.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../hazards/hazard.dart';
import '../map/hazard_marker.dart';
import '../map/scenes/hazard_scene.dart';
import '../routing/road_signs.dart';
import '../theme/holdfast_colors.dart';
import '../theme/motion.dart';
import '../theme/night_filter.dart';
import 'road_sign_view.dart';

class ReportCheer extends StatefulWidget {
  const ReportCheer({super.key, required HazardType this.type, required this.to, required this.onDone}) : sign = null;

  /// The same for a sign that was added to the map.
  const ReportCheer.sign(RoadSign this.sign, {super.key, required this.to, required this.onDone}) : type = null;

  /// What was reported: one of these.
  final HazardType? type;
  final RoadSign? sign;

  /// Where on the screen it goes: the spot that was reported.
  final Offset to;
  final VoidCallback onDone;

  static const time = Duration(milliseconds: 1500);
  static const size = 176.0;

  @override
  State<ReportCheer> createState() => _ReportCheerState();
}

class _ReportCheerState extends State<ReportCheer> with SingleTickerProviderStateMixin {
  // It always takes its time: without motion it is there, and then it isn't.
  late final _run = AnimationController(
    vsync: this,
    duration: ReportCheer.time,
    animationBehavior: AnimationBehavior.preserve,
  );

  @override
  void initState() {
    super.initState();
    _run.forward().whenComplete(() {
      if (mounted) widget.onDone();
    });
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  double _part(double from, double to, [Curve curve = Curves.linear]) =>
      curve.transform(((_run.value - from) / (to - from)).clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context), scheme = Theme.of(context).colorScheme;
    final still = !Motion.enabled(context), night = isNightVision(context);
    // Built once: only where it is and how large changes with each frame.
    final picture = RepaintBoundary(
      child: SizedBox.square(
        dimension: ReportCheer.size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            switch (widget.sign) {
              final sign? => Center(
                child: SizedBox(
                  height: ReportCheer.size * 0.9,
                  child: FittedBox(child: RoadSignMarker(sign)),
                ),
              ),
              null => HazardScene(widget.type!, size: ReportCheer.size, moving: !still, night: night),
            },
            Positioned(
              right: 4,
              bottom: 4,
              child: AnimatedBuilder(
                animation: _run,
                builder: (_, child) =>
                    Transform.scale(scale: still ? 1 : _part(0.2, 0.38, Curves.easeOutBack), child: child),
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.map.halo, width: 4),
                  ),
                  child: Icon(Icons.check_rounded, size: 32, color: scheme.onPrimary),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return IgnorePointer(
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, box) {
            final start = Offset(box.maxWidth / 2, box.maxHeight * 0.42);
            return AnimatedBuilder(
              animation: _run,
              child: picture,
              builder: (context, child) {
                final leaving = still ? 0.0 : _part(0.68, 1, Curves.easeInCubic);
                final at = Offset.lerp(start, widget.to, leaving)!;
                final scale = still ? 1.0 : _part(0, 0.24, Curves.easeOutBack) * (1 - 0.86 * leaving);
                final seen = still
                    ? math.min(_part(0, 0.12), 1 - _part(0.85, 1))
                    : math.min(_part(0, 0.1), 1 - _part(0.92, 1));
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    if (!still)
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _Rings(start, widget.type?.color ?? scheme.primary, _part(0.08, 0.55), _part(0.18, 0.66), night: night),
                        ),
                      ),
                    Positioned(
                      left: at.dx - ReportCheer.size / 2,
                      top: at.dy - ReportCheer.size / 2,
                      child: Opacity(
                        opacity: seen,
                        child: Transform.scale(scale: math.max(0.001, scale), child: child),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}

/// Two rings that run out from behind it as it lands.
class _Rings extends CustomPainter {
  const _Rings(this.center, this.color, this.first, this.second, {required this.night});
  final Offset center;
  final Color color;
  final double first, second;
  final bool night;

  @override
  void paint(Canvas canvas, Size size) {
    for (final t in [first, second]) {
      if (t <= 0 || t >= 1) continue;
      final out = Curves.easeOutCubic.transform(t);
      canvas.drawCircle(
        center,
        ReportCheer.size * (0.42 + 0.5 * out),
        Paint()
          ..color = (night ? const Color(0xFFFF2A1A) : color).withValues(alpha: 0.75 * (1 - out))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 14 * (1 - out) + 1,
      );
    }
  }

  @override
  bool shouldRepaint(_Rings old) => old.first != first || old.second != second || old.center != center;
}

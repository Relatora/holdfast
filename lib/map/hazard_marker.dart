import 'dart:math' as math;

import 'package:flutter_animate/flutter_animate.dart';
import 'package:material_ui/material_ui.dart';

import '../hazards/hazard.dart';
import '../hazards/hazard_details.dart';
import '../hazards/hazard_engine.dart';
import '../theme/app_theme.dart';
import '../theme/holdfast_colors.dart';
import 'scenes/hazard_scene.dart';
import 'scenes/scene_clock.dart';

/// Colour and icon for each hazard type on light and dark maps.
extension HazardTypeStyle on HazardType {
  IconData get icon => switch (this) {
        HazardType.fire => Icons.local_fire_department_rounded,
        HazardType.flood => Icons.flood_rounded,
        HazardType.roadBlocked => Icons.block_rounded,
        HazardType.powerLines => Icons.electric_bolt_rounded,
        HazardType.gasLeak => Icons.gas_meter_rounded,
        HazardType.chemicalSpill => Icons.science_rounded,
        HazardType.structuralCollapse => Icons.domain_disabled_rounded,
        HazardType.unrest => Icons.groups_rounded,
        HazardType.contaminatedWater => Icons.water_damage_rounded,
        HazardType.police => Icons.local_police_rounded,
        HazardType.peopleHurt => Icons.personal_injury_rounded,
        HazardType.volcanicAsh => Icons.cloud_rounded,
        HazardType.volcanicEruption => Icons.volcano_rounded,
        HazardType.earthquake => Icons.sensors_rounded,
        HazardType.lava => Icons.whatshot_rounded,
        HazardType.tsunami => Icons.tsunami_rounded,
        HazardType.nuclearDetonation => Icons.brightness_7_rounded,
        HazardType.radiation => Icons.warning_amber_rounded,
        HazardType.leadDust => Icons.grain_rounded,
        HazardType.emp => Icons.flash_off_rounded,
        HazardType.noInternet => Icons.wifi_off_rounded,
        HazardType.trafficJam => Icons.traffic_rounded,
        HazardType.crash => Icons.car_crash_rounded,
        HazardType.stoppedVehicle => Icons.minor_crash_rounded,
        HazardType.roadObject => Icons.error_rounded,
        HazardType.roadworks => Icons.construction_rounded,
        HazardType.roadWeather => Icons.ac_unit_rounded,
        HazardType.other => Icons.report_rounded,
      };

  Color get color => switch (this) {
        HazardType.fire => const Color(0xFFFF5A1F),
        HazardType.flood => const Color(0xFF2F80ED),
        HazardType.roadBlocked => const Color(0xFFF2A007),
        HazardType.powerLines => const Color(0xFFF5C400),
        HazardType.gasLeak => const Color(0xFF9B51E0),
        HazardType.chemicalSpill => const Color(0xFF27AE60),
        HazardType.structuralCollapse => const Color(0xFF8D6E63),
        HazardType.unrest => AppTheme.danger,
        HazardType.contaminatedWater => const Color(0xFF00A3A3),
        HazardType.police => const Color(0xFF3D5AFE),
        HazardType.peopleHurt => const Color(0xFFE53970),
        HazardType.volcanicAsh => const Color(0xFF78909C),
        HazardType.volcanicEruption => const Color(0xFF8E2A12),
        HazardType.earthquake => const Color(0xFFA1590C),
        HazardType.lava => const Color(0xFFD84315),
        HazardType.tsunami => const Color(0xFF0277BD),
        HazardType.nuclearDetonation => const Color(0xFFB71C1C),
        HazardType.radiation => const Color(0xFFC6A700),
        // Lead's own dull blue-grey, darker than ash so the two read apart.
        HazardType.leadDust => const Color(0xFF546E8A),
        HazardType.emp => const Color(0xFFC2299A),
        HazardType.noInternet => const Color(0xFF5B5FC7),
        HazardType.trafficJam => const Color(0xFFD9480F),
        HazardType.crash => const Color(0xFFD7263D),
        HazardType.stoppedVehicle => const Color(0xFF7A5AC8),
        HazardType.roadObject => const Color(0xFFA9713A),
        HazardType.roadworks => const Color(0xFFF07F00),
        HazardType.roadWeather => const Color(0xFF3F9CC4),
        HazardType.other => const Color(0xFF757575),
      };
}

/// Traffic-light colours for radiation levels, darkest for the worst.
extension RadiationLevelStyle on RadiationLevel {
  Color get color => switch (this) {
        RadiationLevel.normal => const Color(0xFF43A047),
        RadiationLevel.elevated => const Color(0xFFC0CA33),
        RadiationLevel.high => const Color(0xFFFFA000),
        RadiationLevel.veryHigh => const Color(0xFFE64A19),
        RadiationLevel.dangerous => const Color(0xFF8E24AA),
      };
}

/// Icon for each hazard category, used by the report sheet and filters.
extension HazardCategoryStyle on HazardCategory {
  IconData get icon => switch (this) {
        HazardCategory.fire => Icons.local_fire_department_rounded,
        HazardCategory.water => Icons.water_rounded,
        HazardCategory.transport => Icons.traffic_rounded,
        HazardCategory.utilities => Icons.bolt_rounded,
        HazardCategory.chemical => Icons.science_rounded,
        HazardCategory.geological => Icons.landslide_rounded,
        HazardCategory.people => Icons.groups_rounded,
        HazardCategory.other => Icons.report_rounded,
      };
}

/// What a screen reader says for a hazard's marker: everything its colour,
/// size and badges show, e.g. "Fire, extreme severity, confirmed".
String hazardMarkerLabel(Hazard hazard, HazardStatus status, {DateTime? now}) => [
  hazard.kindLabel,
  if (hazard.plannedAt(now ?? DateTime.now())) 'planned',
  '${hazard.severity.label.toLowerCase()} severity',
  switch (status) {
    HazardStatus.verified => 'confirmed',
    HazardStatus.disputed => 'disputed',
    _ => 'not confirmed yet',
  },
].join(', ');

/// A hazard on the map: its moving scene in a badge, with rings pulsing out
/// of it.
///
/// * Severity sets the pulse speed and ring size, so an extreme hazard reads
///   as urgent at a glance.
/// * A ring and a small badge say whether others back it up: a broken ring
///   and an hourglass until then, a whole ring and a check mark after, a
///   question mark when someone says it is gone. Every confirmation closes
///   more of the ring. Neither needs motion or colour to be told apart.
/// * When a hazard becomes confirmed it "locks in" with a one-off scale and
///   glow, so people notice the change.
/// * [HazardAssessment.opacity] fades markers out over their final hour.
class HazardMarker extends StatefulWidget {
  const HazardMarker({
    super.key,
    required this.hazard,
    required this.assessment,
    required this.animate,
    this.nightVision = false,
  });

  final Hazard hazard;
  final HazardAssessment assessment;

  /// False in battery-saver / reduced-motion mode: no pulse, no lock-in.
  final bool animate;
  final bool nightVision;

  /// Marker widget size; flutter_map needs it up front.
  static const size = 96.0;

  @override
  State<HazardMarker> createState() => _HazardMarkerState();
}

class _HazardMarkerState extends State<HazardMarker> {
  static Duration _periodFor(HazardSeverity severity) => switch (severity) {
        HazardSeverity.low => const Duration(milliseconds: 2800),
        HazardSeverity.moderate => const Duration(milliseconds: 2200),
        HazardSeverity.high => const Duration(milliseconds: 1600),
        HazardSeverity.extreme => const Duration(milliseconds: 1100),
      };

  @override
  Widget build(BuildContext context) {
    final status = widget.assessment.status;
    final scheme = Theme.of(context).colorScheme;
    final color = widget.nightVision ? scheme.primary : widget.hazard.type.color;
    final unverified = status == HazardStatus.unverified;
    final badgeSize = 40.0 + widget.hazard.severity.index * 3;
    final phase = phaseOf(widget.hazard.id);
    final ringSize = badgeSize + 14;

    final badge = Container(
      width: badgeSize,
      height: badgeSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: scheme.surface,
        boxShadow: [BoxShadow(color: color.withValues(alpha: 0.5), blurRadius: 10)],
      ),
      padding: const EdgeInsets.all(2),
      child: HazardScene(
        widget.hazard.type,
        size: badgeSize - 4,
        moving: widget.animate,
        phase: phase,
        night: widget.nightVision,
      ),
    );

    // Always the full size: the badges are placed from its edges, and without
    // the pulse nothing else would hold it open.
    Widget marker = SizedBox.square(
      dimension: HazardMarker.size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (widget.animate)
            CustomPaint(
              size: const Size.square(HazardMarker.size),
              painter: _PulsePainter(
                moving: TickerMode.valuesOf(context).enabled,
                period: _periodFor(widget.hazard.severity),
                phase: phase,
                color: color,
                dashed: unverified,
                maxRadius: HazardMarker.size / 2 * (0.7 + widget.hazard.severity.index * 0.1),
              ),
            ),
          TweenAnimationBuilder(
            tween: Tween<double>(end: widget.assessment.confirmedShare),
            duration: widget.animate ? const Duration(milliseconds: 700) : Duration.zero,
            curve: Curves.easeInOut,
            builder: (context, share, _) => CustomPaint(
              size: Size.square(ringSize),
              painter: _ConfirmedRing(share: share, color: color, casing: scheme.surface),
            ),
          ),
          // Status changes swap the badge's key, which replays the lock-in.
          KeyedSubtree(
            key: ValueKey(status),
            child: widget.animate && status == HazardStatus.verified
                ? badge
                    .animate()
                    .scaleXY(begin: 1.6, end: 1, duration: 500.ms, curve: Curves.elasticOut)
                    .then()
                    .shimmer(duration: 700.ms, color: Colors.white54)
                : badge,
          ),
          Positioned(
            right: HazardMarker.size / 2 - badgeSize / 2 - 9,
            top: HazardMarker.size / 2 - badgeSize / 2 - 9,
            child: AnimatedSwitcher(
              duration: widget.animate ? const Duration(milliseconds: 450) : Duration.zero,
              switchInCurve: Curves.easeOutBack,
              transitionBuilder: (child, scale) => ScaleTransition(scale: scale, child: child),
              child: HazardStatusBadge(status, key: ValueKey(status)),
            ),
          ),
          // A planned release (a scheduled detonation) that hasn't happened
          // yet: a clock, so it doesn't read as already in the air.
          if (widget.hazard.plannedAt(DateTime.now()))
            Positioned(
              left: HazardMarker.size / 2 - badgeSize / 2 - 9,
              top: HazardMarker.size / 2 - badgeSize / 2 - 9,
              child: CircleAvatar(
                radius: 9,
                backgroundColor: scheme.surface,
                child: Icon(Icons.schedule_rounded, size: 13, color: scheme.onSurface),
              ),
            ),
        ],
      ),
    );

    return Semantics(
      button: true,
      label: hazardMarkerLabel(widget.hazard, status),
      excludeSemantics: true,
      child: Opacity(opacity: widget.assessment.opacity, child: marker),
    );
  }
}

/// The small sign on a report that says whether others back it up. The
/// check mark is the only filled one: confirmed should stand out.
class HazardStatusBadge extends StatelessWidget {
  const HazardStatusBadge(this.status, {super.key, this.size = 22});

  final HazardStatus status;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = HoldfastColors.of(context);
    final confirmed = status == HazardStatus.verified;
    // Night vision's "clear" is black, which would vanish into the map.
    final night = colors.clear == HoldfastColors.night.clear;
    final (fill, mark) = switch (confirmed) {
      true => night ? (colors.onField, colors.clear) : (colors.clear, colors.onField),
      false => (scheme.surface, scheme.onSurface),
    };
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: fill,
        border: Border.all(color: confirmed ? scheme.surface : scheme.onSurface, width: 1.5),
      ),
      child: Icon(
        switch (status) {
          HazardStatus.verified => Icons.check_rounded,
          HazardStatus.disputed => Icons.question_mark_rounded,
          _ => Icons.hourglass_top_rounded,
        },
        size: size * 0.64,
        color: mark,
      ),
    );
  }
}

/// The ring round a report: broken, and whole once it is confirmed.
class _ConfirmedRing extends CustomPainter {
  const _ConfirmedRing({required this.share, required this.color, required this.casing});

  final double share;
  final Color color, casing;

  @override
  void paint(Canvas canvas, Size size) {
    const dashes = 10, turn = 2 * math.pi, top = -math.pi / 2;
    final ring = Rect.fromCircle(center: size.center(Offset.zero), radius: size.width / 2 - 3);
    final line = Paint()..style = PaintingStyle.stroke;
    void arcs() {
      canvas.drawArc(ring, top, turn * share, false, line);
      for (var i = 0; i < dashes; i++) {
        if (i / dashes >= share) canvas.drawArc(ring, top + turn * i / dashes, turn / dashes * 0.55, false, line);
      }
    }

    // The casing keeps it readable over a cloud of its own colour.
    line
      ..color = casing
      ..strokeWidth = 6;
    arcs();
    line
      ..color = color
      ..strokeWidth = 3;
    arcs();
  }

  @override
  bool shouldRepaint(_ConfirmedRing old) => old.share != share || old.color != color || old.casing != casing;
}

/// Two staggered rings that expand and fade, like a sonar ping.
class _PulsePainter extends CustomPainter {
  _PulsePainter({
    required this.moving,
    required this.period,
    required this.phase,
    required this.color,
    required this.dashed,
    required this.maxRadius,
  }) : super(repaint: moving ? SceneClock.instance : null);

  final bool moving;
  final Duration period;
  final double phase;
  final Color color;
  final bool dashed;
  final double maxRadius;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final progress = SceneClock.instance.turn(period, phase);
    for (final half in [0.0, 0.5]) {
      final t = (progress + half) % 1.0;
      final radius = 14 + (maxRadius - 14) * Curves.easeOut.transform(t);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5 * (1 - t) + 0.5
        ..color = color.withValues(alpha: (1 - t) * 0.8);
      if (dashed) {
        // Unverified: broken, like the ring round the badge.
        const segments = 12;
        for (var i = 0; i < segments; i += 2) {
          canvas.drawArc(
            Rect.fromCircle(center: center, radius: radius),
            i * 2 * math.pi / segments + t,
            2 * math.pi / segments,
            false,
            paint,
          );
        }
      } else {
        canvas.drawCircle(center, radius, paint);
        canvas.drawCircle(center, radius, Paint()..color = color.withValues(alpha: (1 - t) * 0.12));
      }
    }
  }

  @override
  bool shouldRepaint(_PulsePainter old) =>
      old.moving != moving || old.period != period || old.color != color || old.dashed != dashed;
}

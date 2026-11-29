/// The heads-up driving view: what sits over the map while guiding.
///
/// Laid out for a glance from arm's length, in a mount, at speed:
/// * the next turn on a sign at the top (arrow, distance, road), in the
///   palette's accent, like a road sign;
/// * a hazard alert under it when one is near the road ahead, asking
///   whether it is still there, the way passing drivers keep the map
///   honest;
/// * the arrival time, time left and distance left at the bottom, with End;
/// * your speed, and your arrow on the road.
///
/// Every colour comes from the theme, so night vision stays red.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../hazards/hazard.dart';
import '../location/locator.dart';
import '../map/hazard_marker.dart';
import '../pois/poi.dart' show formatDistance;
import '../routing/directions_panel.dart' show turnIcon;
import '../routing/router.dart';
import 'route_track.dart';

/// "14:32", in the device's 24-hour or 12-hour style.
String formatClock(BuildContext context, DateTime time) => MaterialLocalizations.of(context)
    .formatTimeOfDay(TimeOfDay.fromDateTime(time), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context));

/// "12 min" or "1 h 05 min".
String formatMinutes(Duration d) {
  final minutes = (d.inSeconds / 60).ceil();
  if (minutes < 60) return '$minutes min';
  return '${minutes ~/ 60} h ${(minutes % 60).toString().padLeft(2, '0')} min';
}

/// The sign at the top: the next turn, or what guidance is doing instead.
class ManeuverSign extends StatelessWidget {
  const ManeuverSign({
    super.key,
    required this.progress,
    required this.destination,
    this.problem,
    this.rerouteFailed = false,
  });

  final NavProgress? progress;
  final String destination;

  /// Live guidance can't find the device.
  final LocateProblem? problem;
  final bool rerouteFailed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final p = progress;

    // What the sign says: (icon, big line, small line above it, key).
    final (IconData icon, String headline, String overline, String? distance, Object key) = switch (p) {
      _ when problem != null => (
        Icons.location_disabled_rounded,
        'Waiting for your location',
        _problemText(problem!),
        null,
        'problem',
      ),
      null => (Icons.navigation_rounded, 'Finding your position', 'Starting guidance', null, 'start'),
      NavProgress(state: NavState.arrived) => (Icons.flag_rounded, destination, 'You have arrived at', null, 'arrived'),
      NavProgress(state: NavState.offRoute) when rerouteFailed => (
        Icons.wrong_location_rounded,
        'Head back to the route',
        'No other way from here',
        null,
        'lost',
      ),
      NavProgress(state: NavState.offRoute) => (
        Icons.alt_route_rounded,
        'Finding a new route',
        'Off the route',
        null,
        'reroute',
      ),
      NavProgress(next: final next?, :final toNextMeters) => (
        turnIcon(next.step.turn, next.kind),
        signWords(next.step.instruction).$2,
        signWords(next.step.instruction).$1,
        formatTurnDistance(toNextMeters),
        next,
      ),
      NavProgress(:final remainingMeters) => (
        Icons.flag_rounded,
        destination,
        'Ahead',
        formatTurnDistance(remainingMeters),
        'end',
      ),
    };

    final then = p?.state == NavState.guiding ? p?.then : null;
    final foreground = scheme.onPrimary;
    return Semantics(
      liveRegion: true,
      label: [?distance, overline, headline].join(', '),
      child: Material(
        color: scheme.primary,
        elevation: 8,
        shadowColor: Colors.black54,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 280),
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween(begin: const Offset(0.15, 0), end: Offset.zero).animate(animation),
                  child: child,
                ),
              ),
              layoutBuilder: (current, previous) => Stack(children: [...previous, ?current]),
              child: Padding(
                key: ValueKey(key),
                padding: const EdgeInsets.fromLTRB(16, 14, 18, 14),
                child: Row(
                  children: [
                    // The arrow and, under it, how far: the two things read first.
                    SizedBox(
                      width: 76,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, size: 52, color: foreground),
                          if (distance != null)
                            Text(
                              distance,
                              maxLines: 1,
                              style: theme.textTheme.titleLarge?.copyWith(
                                color: foreground,
                                fontWeight: FontWeight.w700,
                                height: 1.0,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (overline.isNotEmpty)
                            Text(
                              overline,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(color: foreground.withValues(alpha: 0.8)),
                            ),
                          Text(
                            headline,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.headlineMedium?.copyWith(
                              color: foreground,
                              fontWeight: FontWeight.w700,
                              height: 1.05,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // "Then": a turn so soon after the next one that it's worth
            // knowing now.
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: then == null
                  ? const SizedBox(width: double.infinity)
                  : Container(
                      color: Colors.black.withValues(alpha: 0.18),
                      padding: const EdgeInsets.fromLTRB(20, 6, 16, 8),
                      child: Row(
                        children: [
                          Text('Then', style: theme.textTheme.titleSmall?.copyWith(color: foreground)),
                          const SizedBox(width: 8),
                          Icon(turnIcon(then.step.turn, then.kind), color: foreground, size: 22),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              signWords(then.step.instruction).$2,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(color: foreground.withValues(alpha: 0.85)),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  static String _problemText(LocateProblem problem) => switch (problem) {
    LocateProblem.serviceOff => 'Location is switched off',
    LocateProblem.denied || LocateProblem.deniedForever => 'Holdfast may not use your location',
    LocateProblem.noFix => 'No fix yet: try where the sky is open',
    LocateProblem.unsupported => 'This device has no location service',
  };
}

/// "Still there?": a reported hazard near the road ahead.
class HazardAlertCard extends StatelessWidget {
  const HazardAlertCard({
    super.key,
    required this.alert,
    required this.preview,
    required this.onAnswer,
    this.nightVision = false,
  });

  final HazardAhead alert;

  /// Hazard colours include greens and blues; night vision keeps to red.
  final bool nightVision;

  /// In the preview you aren't really there, so there is nothing to vote on.
  final bool preview;

  /// A vote, or null to wave the alert away.
  final void Function(VoteKind? kind) onAnswer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final type = alert.hazard.type;
    final color = nightVision ? scheme.primary : type.color;
    final where = alert.aheadMeters < 15
        ? 'You are in it'
        : alert.clearanceMeters <= 0
        ? 'On the route in ${formatTurnDistance(alert.aheadMeters)}'
        : 'Beside the route in ${formatTurnDistance(alert.aheadMeters)}';
    return Material(
      color: scheme.surfaceContainerHigh,
      elevation: 6,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 6, color: color),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 4, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 18,
                          backgroundColor: color,
                          child: Icon(type.icon, color: scheme.surface, size: 20),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${type.label} ahead', style: theme.textTheme.titleMedium),
                              Text(where, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Dismiss',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => onAnswer(null),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (preview)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4, right: 8),
                        child: Text(
                          'Preview: when you drive past for real, you can say whether it is still there.',
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      )
                    else
                      Row(
                        children: [
                          Text('Still there?', style: theme.textTheme.labelLarge),
                          const Spacer(),
                          FilledButton.tonalIcon(
                            onPressed: () => onAnswer(VoteKind.confirm),
                            icon: const Icon(Icons.check_rounded, size: 18),
                            label: const Text('Yes'),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: () => onAnswer(VoteKind.clear),
                            icon: const Icon(Icons.do_not_disturb_on_outlined, size: 18),
                            label: const Text('Gone'),
                          ),
                          const SizedBox(width: 8),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The bar at the bottom: when you'll arrive, how long and how far, End,
/// and the remaining steps behind a tap.
class DriveBar extends StatefulWidget {
  const DriveBar({
    super.key,
    required this.progress,
    required this.track,
    required this.preview,
    required this.onEnd,
    this.reroutes = 0,
  });

  final NavProgress? progress;
  final RouteTrack track;
  final bool preview;
  final VoidCallback onEnd;
  final int reroutes;

  @override
  State<DriveBar> createState() => _DriveBarState();
}

class _DriveBarState extends State<DriveBar> {
  bool _steps = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final p = widget.progress;
    final remaining = p?.remaining ?? Duration(seconds: widget.track.totalSeconds.round());
    final meters = p?.remainingMeters ?? widget.track.length;
    final arrived = p?.state == NavState.arrived;
    final along = p?.alongMeters ?? 0;
    final upcoming = [
      for (final s in widget.track.steps)
        if (s.alongMeters > along + 3 && s.step.turn != Turn.start) s,
    ];
    return Material(
      color: scheme.surfaceContainerHigh,
      elevation: 8,
      borderRadius: BorderRadius.circular(28),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 560, maxHeight: MediaQuery.sizeOf(context).height * 0.45),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              onTap: arrived ? null : () => setState(() => _steps = !_steps),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
                child: Row(
                  children: [
                    IconButton.filledTonal(
                      tooltip: arrived ? 'Done' : 'End guidance',
                      style: IconButton.styleFrom(
                        backgroundColor: arrived ? scheme.primaryContainer : scheme.errorContainer,
                        foregroundColor: arrived ? scheme.onPrimaryContainer : scheme.onErrorContainer,
                        minimumSize: const Size(52, 52),
                      ),
                      onPressed: widget.onEnd,
                      icon: Icon(arrived ? Icons.check_rounded : Icons.close_rounded),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text(
                                arrived ? 'Arrived' : formatClock(context, DateTime.now().add(remaining)),
                                style: theme.textTheme.headlineMedium?.copyWith(
                                  color: scheme.primary,
                                  fontWeight: FontWeight.w700,
                                  height: 1,
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (!arrived) Text('arrival', style: theme.textTheme.labelLarge),
                              if (widget.preview) ...[
                                const SizedBox(width: 8),
                                _Tag(text: 'Preview', color: scheme.tertiary),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            arrived
                                ? 'Guidance has ended'
                                : [
                                    formatMinutes(remaining),
                                    formatDistance(meters),
                                    if (widget.reroutes > 0) 'new route',
                                  ].join('  ·  '),
                            style: theme.textTheme.titleSmall?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    if (!arrived)
                      Icon(
                        _steps ? Icons.expand_more_rounded : Icons.format_list_bulleted_rounded,
                        color: scheme.onSurfaceVariant,
                        semanticLabel: _steps ? 'Hide steps' : 'Show steps',
                      ),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
            ),
            Flexible(
              child: AnimatedSize(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: !_steps || arrived
                    ? const SizedBox(width: double.infinity)
                    : ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.only(bottom: 8),
                        children: [
                          const Divider(height: 1),
                          for (final s in upcoming)
                            ListTile(
                              dense: true,
                              leading: Icon(turnIcon(s.step.turn, s.kind), color: scheme.onSurfaceVariant),
                              title: Text(s.step.instruction),
                              trailing: Text(formatTurnDistance(s.alongMeters - along)),
                            ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      border: Border.all(color: color),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(text, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color)),
  );
}

/// Your speed, in a round gauge-like bubble.
class SpeedBubble extends StatelessWidget {
  const SpeedBubble({super.key, required this.kmh});
  final double kmh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      label: '${kmh.round()} kilometres an hour',
      child: Container(
        width: 66,
        height: 66,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          shape: BoxShape.circle,
          border: Border.all(color: scheme.outlineVariant, width: 2),
          boxShadow: const [BoxShadow(blurRadius: 8, color: Color(0x44000000))],
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '${kmh.round()}',
              style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, height: 1),
            ),
            Text('km/h', style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

/// You, on the map: an arrow pointing the way you're going, with a soft
/// halo that breathes while guidance runs. [heading] is degrees from
/// north; the marker cancels the map's own rotation, so the arrow points
/// the right way whether the map is heading up or north up.
class DrivePuck extends StatefulWidget {
  const DrivePuck({super.key, required this.heading, required this.animate, this.lost = false});

  final double heading;
  final bool animate;

  /// Off the route or without a fix: drawn hollow.
  final bool lost;

  static const size = 64.0;

  @override
  State<DrivePuck> createState() => _DrivePuckState();
}

class _DrivePuckState extends State<DrivePuck> with SingleTickerProviderStateMixin {
  late final _breath = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

  @override
  void initState() {
    super.initState();
    if (widget.animate) _breath.repeat();
  }

  @override
  void didUpdateWidget(DrivePuck old) {
    super.didUpdateWidget(old);
    if (widget.animate && !_breath.isAnimating) _breath.repeat();
    if (!widget.animate && _breath.isAnimating) _breath.stop();
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rotation = MapCamera.maybeOf(context)?.rotation ?? 0;
    return Semantics(
      label: 'You',
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _breath,
          builder: (context, _) => CustomPaint(
            size: const Size.square(DrivePuck.size),
            painter: _PuckPainter(
              // The marker is drawn upright on screen; turn the arrow by
              // the heading plus however far the map is turned.
              angle: (widget.heading + rotation) * math.pi / 180,
              breath: widget.animate ? _breath.value : 0.4,
              fill: widget.lost ? scheme.outline : scheme.primary,
              edge: scheme.surface,
            ),
          ),
        ),
      ),
    );
  }
}

class _PuckPainter extends CustomPainter {
  _PuckPainter({required this.angle, required this.breath, required this.fill, required this.edge});

  final double angle, breath;
  final Color fill, edge;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    // The halo swells and fades, once every breath.
    canvas.drawCircle(c, 14 + 16 * breath, Paint()..color = fill.withValues(alpha: 0.30 * (1 - breath)));
    canvas.drawCircle(c, 17, Paint()..color = edge);
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(angle);
    // A chevron arrow: point forward, notch at the back.
    final arrow = ui.Path()
      ..moveTo(0, -14)
      ..lineTo(11, 11)
      ..lineTo(0, 5)
      ..lineTo(-11, 11)
      ..close();
    canvas.drawShadow(arrow, Colors.black, 3, false);
    canvas.drawPath(arrow, Paint()..color = fill);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PuckPainter old) =>
      old.angle != angle || old.breath != breath || old.fill != fill || old.edge != edge;
}

/// The route while guiding: the road ahead bold, the road behind faded,
/// and the destination flag.
List<Widget> driveRouteLayers(RouteTrack track, double along, ColorScheme scheme) {
  final ahead = track.slice(along, track.length);
  final behind = track.slice(0, along);
  return [
    PolylineLayer(
      polylines: [
        if (behind.length >= 2)
          Polyline(points: behind, strokeWidth: 6, color: scheme.onSurfaceVariant.withValues(alpha: 0.45)),
        if (ahead.length >= 2)
          Polyline(
            points: ahead,
            strokeWidth: 9,
            color: scheme.primary,
            borderStrokeWidth: 3,
            borderColor: scheme.surface,
          ),
      ],
    ),
    MarkerLayer(
      markers: [
        if (track.points.isNotEmpty)
          Marker(
            point: track.points.last,
            width: 40,
            height: 40,
            alignment: Alignment.topCenter,
            child: Icon(
              Icons.flag_rounded,
              size: 36,
              color: scheme.error,
              shadows: const [Shadow(blurRadius: 6, color: Color(0x66000000))],
            ),
          ),
      ],
    ),
  ];
}

/// The camera's zoom for guiding at [speedMps] in [mode]: close in on
/// foot, pulling back as a car speeds up so the next turn stays in view.
double driveZoom(TravelMode mode, double? speedMps) {
  final kmh = (speedMps ?? 0) * 3.6;
  return switch (mode) {
    TravelMode.walk => 18.0,
    TravelMode.bike => 17.4,
    TravelMode.train => 14.5,
    TravelMode.car => 17.6 - ((kmh - 20) / 60).clamp(0.0, 1.0) * 1.6,
  };
}

/// Where to centre the map so that [at] sits [pixels] below the middle of
/// the screen, looking along [heading]: more road ahead than behind.
LatLng lookAhead(LatLng at, double heading, double zoom, double pixels) {
  final metersPerPixel = 40075016.686 * math.cos(at.latitudeInRad) / (256 * math.pow(2, zoom));
  return const Distance().offset(at, metersPerPixel * pixels, heading);
}

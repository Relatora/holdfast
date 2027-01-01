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
import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';

import '../location/locator.dart';
import '../routing/directions_panel.dart' show turnIcon;
import '../routing/road_signs.dart';
import '../routing/router.dart';
import '../traffic/road_traffic.dart';
import '../routing/lanes.dart';
import 'lane_view.dart';
import 'other_ways.dart';
import 'route_track.dart';
import '../map/map_palette.dart';
import '../theme/app_theme.dart';
import '../theme/holdfast_colors.dart';
import '../theme/motion.dart';
import '../vehicle/vehicle.dart';
import '../vehicle/vehicle_model.dart';

/// "14:32", in the device's 24-hour or 12-hour style.
String formatClock(BuildContext context, DateTime time) => MaterialLocalizations.of(context)
    // Reports carry UTC times; the clock on the wall doesn't.
    .formatTimeOfDay(
      TimeOfDay.fromDateTime(time.toLocal()),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );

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
    final colors = HoldfastColors.of(context);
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
    final lanes = p?.state == NavState.guiding && problem == null ? p!.lanes : const <LaneHint>[];
    final foreground = colors.onChrome;
    return Semantics(
      liveRegion: true,
      label: [
        ?distance,
        overline,
        headline,
        if (laneWords(lanes) case final words?) 'use $words',
      ].join(', '),
      child: Material(
        color: colors.chrome,
        elevation: 4,
        shadowColor: Colors.black54,
        borderRadius: BorderRadius.circular(18),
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
                padding: const EdgeInsets.fromLTRB(10, 10, 18, 12),
                // As on a road sign: which way, how far, which road. Large
                // already, so only so much larger with the text size.
                child: MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.25,
                  child: Row(
                    children: [
                      Icon(icon, size: distance == null ? 64 : 92, color: foreground),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (distance != null)
                              Text(distance, maxLines: 1, style: _display(62, FontWeight.w700, foreground)),
                            if (overline.isNotEmpty)
                              Text(
                                overline,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 16,
                                  height: 1.2,
                                  fontWeight: FontWeight.w500,
                                  color: foreground.withValues(alpha: 0.8),
                                ),
                              ),
                            Text(
                              headline,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: _display(27, FontWeight.w600, foreground, height: 1.05),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: lanes.isEmpty
                  ? const SizedBox(width: double.infinity)
                  : Container(
                      width: double.infinity,
                      color: foreground.withValues(alpha: 0.1),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                      child: LaneRow(lanes, color: foreground),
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
                      color: foreground.withValues(alpha: 0.1),
                      padding: const EdgeInsets.fromLTRB(20, 6, 16, 8),
                      child: Row(
                        children: [
                          Text(
                            'Then',
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: foreground),
                          ),
                          const SizedBox(width: 8),
                          Icon(turnIcon(then.step.turn, then.kind), color: foreground, size: 22),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              signWords(then.step.instruction).$2,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: foreground),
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

  static TextStyle _display(double size, FontWeight weight, Color color, {double height = 0.95}) => TextStyle(
    fontFamily: AppTheme.displayFamily,
    fontSize: size,
    height: height,
    fontWeight: weight,
    color: color,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  static String _problemText(LocateProblem problem) => switch (problem) {
    LocateProblem.serviceOff => 'Location is switched off',
    LocateProblem.denied || LocateProblem.deniedForever => 'Holdfast may not use your location',
    LocateProblem.noFix => 'No fix yet: try where the sky is open',
    LocateProblem.unsupported => 'This device has no location service',
  };
}

/// Your speed, in a round gauge-like bubble. It turns to the colour of
/// danger when you go [over] the limit.
class SpeedBubble extends StatefulWidget {
  const SpeedBubble({super.key, required this.kmh, this.miles = false, this.over = false});
  final double kmh;
  final bool miles, over;

  static const size = 82.0;

  @override
  State<SpeedBubble> createState() => _SpeedBubbleState();
}

class _SpeedBubbleState extends State<SpeedBubble> with SingleTickerProviderStateMixin {
  // One ring as you go over, and no more: the colour stays, the fuss doesn't.
  late final _ring = AnimationController(vsync: this, duration: const Duration(milliseconds: 900), value: 1);

  @override
  void didUpdateWidget(SpeedBubble old) {
    super.didUpdateWidget(old);
    if (widget.over && !old.over && Motion.enabledNow(context)) _ring.forward(from: 0);
  }

  @override
  void dispose() {
    _ring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SpeedBubble(:kmh, :miles, :over) = widget;
    final colors = HoldfastColors.of(context), scheme = Theme.of(context).colorScheme;
    final speed = speedNumber(kmh, miles: miles);
    final ink = over ? scheme.onError : colors.onChrome;
    return Semantics(
      label: '$speed ${miles ? 'miles' : 'kilometres'} an hour${over ? ', over the limit' : ''}',
      excludeSemantics: true,
      child: CustomPaint(
        painter: _OverRing(_ring, scheme.error),
        child: TweenAnimationBuilder(
          tween: ColorTween(end: over ? scheme.error : colors.chrome),
          duration: const Duration(milliseconds: 350),
          builder: (context, ground, child) =>
              Material(color: ground, shape: const CircleBorder(), elevation: 4, child: child),
          child: SizedBox.square(
            dimension: SpeedBubble.size,
            child: MediaQuery.withNoTextScaling(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('$speed', style: ManeuverSign._display(36, FontWeight.w700, ink)),
                  Text(miles ? 'mph' : 'km/h', style: TextStyle(fontSize: 14, height: 1.1, color: ink)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OverRing extends CustomPainter {
  _OverRing(this.run, this.color) : super(repaint: run);
  final Animation<double> run;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (run.value == 1) return;
    final out = Curves.easeOutCubic.transform(run.value);
    canvas.drawCircle(
      size.center(Offset.zero),
      size.width / 2 + 22 * out,
      Paint()
        ..color = color.withValues(alpha: 0.6 * (1 - out))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8 * (1 - out) + 1,
    );
  }

  @override
  bool shouldRepaint(_OverRing old) => old.color != color;
}

/// You, on the map: your vehicle, facing the way you're going, on a disc of
/// light that breathes while guidance runs. [turn] is how far round from
/// straight up the screen it points: 0 when the map is heading up.
class DrivePuck extends StatefulWidget {
  const DrivePuck({
    super.key,
    required this.turn,
    required this.animate,
    this.vehicle = Vehicle.arrow,
    this.paint,
    this.moving = false,
    this.lost = false,
    this.lean = 0,
    this.night = false,
  });

  final double turn;
  final bool animate;
  final Vehicle vehicle;

  /// Its colour; the map's own ink when null.
  final Color? paint;

  /// Under way: somebody walking takes steps.
  final bool moving;

  /// Off the route or without a fix: drawn grey.
  final bool lost;

  /// How far the ground it stands on leans away, in radians.
  final double lean;

  /// Night vision: reds only.
  final bool night;

  static const size = 96.0;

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
    final map = HoldfastColors.of(context).map;
    return Semantics(
      label: 'You',
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _breath,
          builder: (context, _) => CustomPaint(
            size: const Size.square(DrivePuck.size),
            painter: _PuckPainter(
              vehicle: widget.vehicle,
              color: widget.lost ? const Color(0xFF8A9296) : widget.paint ?? map.ink,
              palette: map,
              angle: widget.turn * math.pi / 180,
              breath: widget.animate ? _breath.value : 0.4,
              // Two steps to a breath.
              stride: widget.animate && widget.moving ? math.sin(_breath.value * 4 * math.pi) : 0.6,
              lean: widget.lean,
              night: widget.night,
            ),
          ),
        ),
      ),
    );
  }
}

class _PuckPainter extends CustomPainter {
  _PuckPainter({
    required this.vehicle,
    required this.color,
    required this.palette,
    required this.angle,
    required this.breath,
    required this.stride,
    required this.lean,
    required this.night,
  });

  final Vehicle vehicle;
  final Color color;
  final MapPalette palette;
  final double angle, breath, stride, lean;
  final bool night;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(size.width / 2, size.height / 2);
    paintPuck(
      canvas,
      vehicle: vehicle,
      paint: color,
      palette: palette,
      angle: angle,
      lean: lean,
      breath: breath,
      stride: stride,
      night: night,
    );
  }

  @override
  bool shouldRepaint(_PuckPainter old) =>
      old.vehicle != vehicle ||
      old.color != color ||
      old.palette != palette ||
      old.angle != angle ||
      old.lean != lean ||
      old.breath != breath ||
      (vehicle == Vehicle.person && old.stride != stride) ||
      old.night != night;
}

/// Draws you at the origin: the breathing disc on the road, a chevron on
/// its rim that shows the way ahead whatever the vehicle, and the vehicle.
void paintPuck(
  Canvas canvas, {
  required Vehicle vehicle,
  required Color paint,
  required MapPalette palette,
  required double angle,
  required double lean,
  required double breath,
  double stride = 0.6,
  bool night = false,
}) {
  canvas.save();
  canvas.scale(1, math.cos(lean));
  canvas.drawCircle(
    Offset.zero,
    33 + 14 * breath,
    Paint()..color = palette.ink.withValues(alpha: 0.30 * (1 - breath)),
  );
  canvas.drawCircle(Offset.zero, 34, Paint()..color = Color.lerp(palette.halo, palette.ink, 0.24)!.withValues(alpha: 0.88));
  canvas.drawCircle(
    Offset.zero,
    34,
    Paint()
      ..color = palette.ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5,
  );
  if (vehicle != Vehicle.arrow) {
    canvas.rotate(angle);
    canvas.drawPath(
      ui.Path()
        ..moveTo(0, -47)
        ..lineTo(13, -33)
        ..lineTo(-13, -33)
        ..close(),
      Paint()..color = palette.ink,
    );
  }
  canvas.restore();
  VehicleModel.of(vehicle, paint, stride: stride, night: night).paint(canvas, angle: angle, lean: lean);
}

/// The route while guiding: the road ahead bold, the road behind faded.
/// The destination stands on the map as a sign (see tilt.dart).
List<Widget> driveRouteLayers(RouteTrack track, double along, MapPalette map) {
  final ahead = track.slice(along, track.length);
  final behind = track.slice(0, along);
  return [
    PolylineLayer(
      polylines: [
        if (behind.length >= 2) Polyline(points: behind, strokeWidth: 6, color: map.route.withValues(alpha: 0.35)),
        if (ahead.length >= 2)
          Polyline(points: ahead, strokeWidth: 9, color: map.route, borderStrokeWidth: 3, borderColor: map.routeCasing),
      ],
    ),
    if (track.traffic.isNotEmpty) trafficLayer(track, map, width: 9, from: along),
  ];
}

/// What the traffic runs into, over the route: its own colour, and on it
/// something that can be told without telling the colours apart, as night
/// vision has only one. Slow and standing traffic have a row of cars as dots,
/// some way apart or bumper to bumper; a closed road has the stripes of a
/// barrier; roadworks have neither.
Widget trafficLayer(
  RouteTrack track,
  MapPalette map, {
  required double width,
  double from = 0,
}) {
  final ahead = [
    for (final s in track.traffic)
      if (s.to > from + 1) (line: track.slice(math.max(from, s.from), s.to), traffic: s.traffic),
  ];
  return PolylineLayer(
    polylines: [
      for (final (:line, :traffic) in ahead)
        Polyline(
          points: line,
          strokeWidth: width,
          color: switch (traffic) {
            Traffic.works || Traffic.slow => map.slow,
            Traffic.standing || Traffic.closed => map.standing,
          },
        ),
      for (final (:line, :traffic) in ahead)
        if (traffic != Traffic.works)
          Polyline(
            points: line,
            strokeWidth: width * 0.6,
            strokeCap: traffic == Traffic.closed ? StrokeCap.butt : StrokeCap.round,
            color: traffic == Traffic.slow ? map.slowCars : map.standingCars,
            pattern: switch (traffic) {
              Traffic.closed => StrokePattern.dashed(segments: [width * 1.2, width * 1.2]),
              Traffic.standing => const StrokePattern.dotted(spacingFactor: 1.5),
              _ => const StrokePattern.dotted(spacingFactor: 3.8),
            },
          ),
    ],
  );
}

/// The other ways there, under the route and fainter than it.
Widget otherWaysLayer(Iterable<OtherWay> ways, MapPalette map) => PolylineLayer(
  polylines: [
    for (final way in ways)
      Polyline(
        points: way.line,
        strokeWidth: 7,
        color: Color.alphaBlend(map.route.withValues(alpha: 0.5), map.routeCasing),
        borderStrokeWidth: 2.5,
        borderColor: map.routeCasing.withValues(alpha: 0.8),
      ),
  ],
);

/// How much longer another way takes, standing where it turns off. Pressed,
/// it is the way you go.
class OtherWaySign extends StatelessWidget {
  const OtherWaySign(this.way, {super.key, required this.onTap});

  final OtherWay way;
  final VoidCallback onTap;

  static const size = Size(150, 54);

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    return Semantics(
      button: true,
      label: 'Another way, ${extraWords(way.extra)}. Go that way.',
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: CustomPaint(
            painter: _WayTagPainter(fill: colors.chrome, edge: colors.map.route),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 7, 14, 15),
              child: Text(
                way.label,
                maxLines: 1,
                textScaler: TextScaler.noScaling,
                style: TextStyle(color: colors.onChrome, fontSize: 18, height: 1.1, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A tag with a point at the bottom, on the road it is about.
class _WayTagPainter extends CustomPainter {
  const _WayTagPainter({required this.fill, required this.edge});
  final Color fill, edge;

  @override
  void paint(Canvas canvas, Size size) {
    const point = 8.0;
    final body = Rect.fromLTRB(1.5, 1.5, size.width - 1.5, size.height - point - 1.5), x = size.width / 2;
    final tag = Path.combine(
      PathOperation.union,
      Path()..addRRect(RRect.fromRectAndRadius(body, const Radius.circular(12))),
      Path()..addPolygon([Offset(x - 8, body.bottom - 1), Offset(x + 8, body.bottom - 1), Offset(x, size.height - 1)], true),
    );
    canvas
      ..drawShadow(tag, const Color(0xFF000000), 3, false)
      ..drawPath(tag, Paint()..color = fill)
      ..drawPath(
        tag,
        Paint()
          ..color = edge
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
  }

  @override
  bool shouldRepaint(_WayTagPainter old) => old.fill != fill || old.edge != edge;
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

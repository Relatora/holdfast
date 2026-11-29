import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../pois/poi.dart' show formatDistance;
import 'directions.dart';
import 'router.dart';

/// The arrow for a step, as on a road sign.
IconData turnIcon(Turn turn, LegKind kind) {
  if (kind == LegKind.rail && turn != Turn.arrive) return Icons.train_rounded;
  return switch (turn) {
    Turn.start => Icons.navigation_rounded,
    Turn.straight => Icons.straight_rounded,
    Turn.slightLeft => Icons.turn_slight_left_rounded,
    Turn.left => Icons.turn_left_rounded,
    Turn.sharpLeft => Icons.turn_sharp_left_rounded,
    Turn.slightRight => Icons.turn_slight_right_rounded,
    Turn.right => Icons.turn_right_rounded,
    Turn.sharpRight => Icons.turn_sharp_right_rounded,
    Turn.uTurn => Icons.u_turn_left_rounded,
    Turn.arrive => Icons.flag_rounded,
  };
}

/// The bottom panel while a route is shown, before setting off: how, from
/// where, how long, and **Go**.
///
/// The step list folds away behind "Steps", so the route on the map (the
/// point of the panel) stays in view; Go starts turn-by-turn guidance,
/// which reads the steps out one at a time instead.
class DirectionsPanel extends StatefulWidget {
  const DirectionsPanel({super.key, required this.directions, required this.onStepTap, this.onGo, this.onPreview});

  final Directions directions;

  /// Moves the map to a step.
  final ValueChanged<RouteStep> onStepTap;

  /// Starts live guidance from the device's position.
  final VoidCallback? onGo;

  /// Plays the trip back along the route.
  final VoidCallback? onPreview;

  static IconData iconFor(TravelMode mode) => switch (mode) {
    TravelMode.walk => Icons.directions_walk_rounded,
    TravelMode.bike => Icons.directions_bike_rounded,
    TravelMode.car => Icons.directions_car_rounded,
    TravelMode.train => Icons.train_rounded,
  };

  @override
  State<DirectionsPanel> createState() => _DirectionsPanelState();
}

class _DirectionsPanelState extends State<DirectionsPanel> {
  bool _steps = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final d = widget.directions;
    final plan = d.plan;
    final arrival = plan == null ? null : DateTime.now().add(plan.duration);
    return Material(
      color: scheme.surfaceContainerHigh,
      elevation: 6,
      borderRadius: BorderRadius.circular(28),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        // Never cover more than half the map: the route is the point.
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.5, maxWidth: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 4, 0),
              child: Row(
                children: [
                  Icon(Icons.flag_rounded, color: scheme.error),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'To ${d.destinationLabel}',
                      style: theme.textTheme.titleMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(tooltip: 'Close directions', onPressed: d.close, icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: SegmentedButton<TravelMode>(
                segments: [
                  for (final mode in TravelMode.values)
                    ButtonSegment(
                      value: mode,
                      icon: Icon(DirectionsPanel.iconFor(mode)),
                      tooltip: mode.label,
                      // Labels only on a wide panel; icons say it on a phone.
                      label: MediaQuery.sizeOf(context).width > 420 ? Text(mode.label) : null,
                    ),
                ],
                selected: {d.mode},
                showSelectedIcon: false,
                onSelectionChanged: (s) => d.setMode(s.first),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('From', style: theme.textTheme.labelLarge),
                  ChoiceChip(
                    avatar: const Icon(Icons.my_location_rounded, size: 18),
                    label: const Text('My location'),
                    selected: d.fromMyLocation,
                    onSelected: (_) => d.useMyLocation(true),
                  ),
                  ChoiceChip(
                    avatar: const Icon(Icons.center_focus_strong_rounded, size: 18),
                    label: const Text('Map centre'),
                    selected: !d.fromMyLocation,
                    onSelected: (_) => d.useMyLocation(false),
                  ),
                ],
              ),
            ),
            if (d.busy) const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator()),
            if (d.notice != null)
              _Note(icon: Icons.location_off_outlined, text: d.notice!, color: scheme.onSurfaceVariant),
            if (d.error != null) _Note(icon: Icons.info_outline_rounded, text: d.error!, color: scheme.error),
            if (plan != null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 16, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      _duration(plan.duration),
                      style: theme.textTheme.headlineMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(formatDistance(plan.meters), style: theme.textTheme.titleMedium),
                    const SizedBox(width: 10),
                    // The arrival time gives way first on a narrow screen
                    // or with large text: time and distance matter more.
                    Expanded(
                      child: Text(
                        'arrive ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(arrival!), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))}',
                        textAlign: TextAlign.end,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 2, 16, 0),
                child: plan.throughHazard
                    ? _Badge(
                        icon: Icons.warning_amber_rounded,
                        text: 'No route avoids every hazard. Take care on the way.',
                        color: scheme.error,
                      )
                    : plan.avoided > 0
                    ? _Badge(
                        icon: Icons.shield_outlined,
                        text: 'Avoiding ${plan.avoided} hazard area${plan.avoided == 1 ? '' : 's'}',
                        color: scheme.primary,
                      )
                    : const SizedBox.shrink(),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 12, 10),
                child: Row(
                  children: [
                    TextButton.icon(
                      onPressed: () => setState(() => _steps = !_steps),
                      icon: Icon(_steps ? Icons.expand_more_rounded : Icons.format_list_bulleted_rounded),
                      label: Text(_steps ? 'Hide steps' : 'Steps'),
                    ),
                    const Spacer(),
                    if (widget.onPreview != null)
                      Tooltip(
                        message: 'Play the trip along the route, faster than real time',
                        child: OutlinedButton.icon(
                          onPressed: widget.onPreview,
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: const Text('Preview'),
                        ),
                      ),
                    const SizedBox(width: 8),
                    // Live guidance follows the device, so it needs the route
                    // to start where the device is.
                    Tooltip(
                      message: d.fromMyLocation ? 'Start turn-by-turn guidance' : 'Start from My location to go live',
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(minimumSize: const Size(104, 48)),
                        onPressed: d.fromMyLocation ? widget.onGo : null,
                        icon: const Icon(Icons.navigation_rounded),
                        label: const Text('Go'),
                      ),
                    ),
                  ],
                ),
              ),
              if (_steps)
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 8),
                    children: [
                      const Divider(height: 1),
                      for (final leg in plan.legs)
                        for (final step in leg.steps)
                          ListTile(
                            dense: true,
                            leading: Icon(turnIcon(step.turn, leg.kind), color: scheme.onSurfaceVariant),
                            title: Text(step.instruction),
                            trailing: step.meters > 0 ? Text(formatDistance(step.meters)) : null,
                            onTap: () => widget.onStepTap(step),
                          ),
                    ],
                  ),
                ),
            ] else
              const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  static String _duration(Duration d) {
    if (d.inMinutes < 1) return '< 1 min';
    if (d.inMinutes < 60) return '${d.inMinutes} min';
    return '${d.inHours} h ${d.inMinutes % 60} min';
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text, required this.color});
  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color)),
        ),
      ],
    ),
  );
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon, required this.text, required this.color});
  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 18, color: color),
      const SizedBox(width: 6),
      Flexible(
        child: Text(
          text,
          style: TextStyle(color: color, fontWeight: FontWeight.w600),
        ),
      ),
    ],
  );
}

/// The route on the map: one line per leg (walking legs dotted, the train
/// leg thicker), plus start and destination markers.
List<Widget> routeLayers(RoutePlan plan, ColorScheme scheme) {
  final walkColor = scheme.primary, rideColor = scheme.tertiary;
  return [
    PolylineLayer(
      polylines: [
        for (final leg in plan.legs)
          Polyline(
            points: leg.points,
            strokeWidth: leg.kind == LegKind.rail ? 7 : 6,
            color: leg.kind == LegKind.rail ? rideColor : walkColor,
            borderStrokeWidth: 2.5,
            borderColor: scheme.surface,
            pattern: leg.kind == LegKind.walk && plan.mode == TravelMode.train
                ? StrokePattern.dotted(spacingFactor: 1.6)
                : const StrokePattern.solid(),
          ),
      ],
    ),
    MarkerLayer(
      markers: [
        _endpoint(plan.legs.first.points.first, Icons.trip_origin_rounded, scheme.primary, scheme.surface),
        _endpoint(plan.legs.last.points.last, Icons.flag_rounded, scheme.error, scheme.surface),
      ],
    ),
  ];
}

Marker _endpoint(LatLng at, IconData icon, Color color, Color background) => Marker(
  point: at,
  width: 32,
  height: 32,
  child: DecoratedBox(
    decoration: BoxDecoration(color: background, shape: BoxShape.circle),
    child: Icon(icon, color: color, size: 24),
  ),
);

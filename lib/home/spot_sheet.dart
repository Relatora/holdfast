/// "This spot": what a long-press (phone) or right-click (desktop) on the
/// map offers, with where the spot is said up front.
///
/// It replaces a plain list of four actions. The list didn't say *where*
/// it would act, and every action looked equally important. The sheet now
/// names the spot (its coordinates, which can be copied for a radio call,
/// and how far it is from you) and lays the actions out as large tiles,
/// directions first.
library;

import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../navigation/drive_view.dart' show formatClock;
import '../pois/opening_hours.dart';
import '../pois/poi.dart' show distanceMeters, formatDistance;
import 'package:provider/provider.dart';
import '../terrain/heights.dart';
import '../coach/coach_target.dart';
import '../theme/motion.dart';

/// What to do at the spot.
enum SpotAction {
  directions(Icons.directions_rounded, 'Directions', 'A route here, around hazards'),
  stop(Icons.add_location_alt_rounded, 'Add as a stop', 'On the way of the trip you have open'),
  report(Icons.add_alert_rounded, 'Report a hazard', 'Blocked road, fire, leak, eruption…'),
  reading(Icons.science_rounded, 'Add a reading', 'Soil or radiation'),
  sign(Icons.traffic_rounded, 'Add a missing sign', 'A traffic light or a stop sign'),
  parked(Icons.local_parking_rounded, 'I parked here', 'Find the way back to your car later'),
  keep(Icons.bookmark_add_rounded, 'Remember this place', 'As home, work or a name of your own, such as Sam\'s house'),
  save(Icons.download_for_offline_rounded, 'Save this area', 'Its map, places and directions, for when there is no connection');

  const SpotAction(this.icon, this.title, this.subtitle);
  final IconData icon;
  final String title, subtitle;
}

/// "45.42150° N, 75.69720° W": five decimals is about a metre, as precise
/// as a phone's position and short enough to read over a radio.
String formatCoordinates(LatLng p) {
  String part(double v, String positive, String negative) =>
      '${v.abs().toStringAsFixed(5)}° ${v >= 0 ? positive : negative}';
  return '${part(p.latitude, 'N', 'S')}, ${part(p.longitude, 'E', 'W')}';
}

/// Shows the sheet for [point]. [from] is where you are, when known, for
/// the distance. [canSave]: there is somewhere to keep an area. Returns the
/// chosen action, or null when dismissed.
/// [title] and [address] are for a spot that was found by its address, and
/// [hours] for a business, as the map writes them.
/// [onTrip]: there is a trip to add a stop to. [canKeep]: places can be saved.
/// [canPark]: so can the spot where the car is. [canSign]: signs can be added.
Future<SpotAction?> showSpotSheet(
  BuildContext context,
  LatLng point, {
  LatLng? from,
  bool canSave = false,
  bool canKeep = false,
  bool canPark = false,
  bool canSign = false,
  bool onTrip = false,
  String title = 'This spot',
  String? address,
  String? hours,
}) {
  return showModalBottomSheet<SpotAction>(
    context: context,
    isScrollControlled: true,
    builder: (context) => _SpotSheet(
      point: point,
      from: from,
      title: title,
      address: address,
      hours: hours,
      actions: [
        for (final action in SpotAction.values)
          if (switch (action) {
            SpotAction.stop => onTrip,
            SpotAction.keep => canKeep,
            SpotAction.parked => canPark,
            SpotAction.sign => canSign,
            SpotAction.save => canSave,
            _ => true,
          })
            action,
      ],
    ),
  );
}

class _SpotSheet extends StatelessWidget {
  const _SpotSheet({
    required this.point,
    required this.from,
    required this.title,
    required this.address,
    required this.hours,
    required this.actions,
  });

  final LatLng point;
  final LatLng? from;
  final String title;
  final String? address, hours;
  final List<SpotAction> actions;

  /// Those that take a row to themselves.
  static const _wide = {SpotAction.directions, SpotAction.stop, SpotAction.sign, SpotAction.parked, SpotAction.keep, SpotAction.save};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final animate = Motion.enabled(context);
    final here = from;
    final coordinates = formatCoordinates(point);
    final away = here == null
        ? null
        : formatDistance(distanceMeters(here.latitude, here.longitude, point.latitude, point.longitude));
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.push_pin_rounded, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleLarge),
                      if (address case final address? when address.isNotEmpty) Text(address),
                      if (openNow(hours, longitude: point.longitude, now: DateTime.now(), clock: (t) => formatClock(context, t))
                          case final open?)
                        Text(open, style: const TextStyle(fontWeight: FontWeight.w700)),
                      if (hours case final hours?) Text(hoursByLine(hours)),
                      Text(
                        away == null ? coordinates : '$coordinates  ·  $away from you',
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                      _HeightLine(point),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Copy coordinates',
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: coordinates));
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      SnackBar(content: Text('Copied $coordinates'), duration: const Duration(seconds: 2)),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 14),
            // Directions, the most common, lead across both columns and are
            // filled with the accent; the next two share the row below.
            LayoutBuilder(
              builder: (context, constraints) {
                final width = (constraints.maxWidth - 10) / 2;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final (i, action) in actions.indexed)
                      SizedBox(
                        width: _wide.contains(action) ? constraints.maxWidth : width,
                        child: switch (CoachTarget('spot.${action.name}', child: _ActionTile(action: action, primary: i == 0))) {
                          final tile when animate => tile
                              .animate(delay: (40 * i).ms)
                              .fadeIn(duration: 220.ms)
                              .moveY(begin: 10, end: 0, curve: Curves.easeOutCubic),
                          final tile => tile,
                        },
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({required this.action, required this.primary});

  final SpotAction action;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final background = primary ? scheme.primaryContainer : scheme.surfaceContainerHighest;
    final foreground = primary ? scheme.onPrimaryContainer : scheme.onSurface;
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => Navigator.pop(context, action),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(action.icon, color: primary ? scheme.primary : scheme.onSurfaceVariant),
              const SizedBox(height: 10),
              Text(action.title, style: theme.textTheme.titleSmall?.copyWith(color: foreground)),
              const SizedBox(height: 2),
              Text(
                action.subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: foreground.withValues(alpha: 0.75)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// How high the ground is there: what a flood or a tsunami comes down to.
class _HeightLine extends StatefulWidget {
  const _HeightLine(this.point);
  final LatLng point;

  @override
  State<_HeightLine> createState() => _HeightLineState();
}

class _HeightLineState extends State<_HeightLine> {
  late final Future<double?>? _height = context.read<Heights?>()?.at(widget.point);

  @override
  Widget build(BuildContext context) => FutureBuilder<double?>(
    future: _height,
    builder: (context, snapshot) {
      final height = snapshot.data;
      if (height == null) return const SizedBox.shrink();
      final theme = Theme.of(context);
      final meters = height.round();
      return Text(
        meters < 0 ? '${-meters} m below sea level' : '$meters m above sea level',
        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      );
    },
  );
}

import 'package:material_ui/material_ui.dart';

import '../favorites/star_button.dart';
import '../coach/coach_target.dart';
import '../hazards/aviation_impact.dart';
import '../map/hazard_marker.dart';
import '../navigation/drive_view.dart' show formatClock;
import '../theme/night_filter.dart';
import 'opening_hours.dart';
import 'poi.dart';

/// Details for one supply location. [onDirections], when given, adds a
/// Directions button that closes the sheet and plans a route there.
///
/// For an airport, [impacts] are the hazards likely to close it, and
/// [alternative] the nearest airport none of them reaches, opened with
/// [onAlternative].
Future<void> showPlaceSheet(
  BuildContext context,
  Poi poi, {
  double? meters,
  VoidCallback? onDirections,
  VoidCallback? onAddStop,
  List<AirportImpact> impacts = const [],
  Poi? alternative,
  VoidCallback? onAlternative,
}) {
  return showModalBottomSheet<void>(
    context: context,
    // A long name in two languages and large letters need more than half the
    // screen of a small phone.
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) {
      final theme = Theme.of(context);
      final rows = <(IconData, String)>[
        if (poi.parkingFacts case final facts?) (Icons.info_outline_rounded, facts),
        if (poi.address != null) (Icons.place_outlined, poi.address!),
        if (poi.tags['opening_hours'] case final hours?)
          (Icons.schedule_rounded, [?openNow(poi.hours, longitude: poi.longitude, now: DateTime.now(), clock: (t) => formatClock(context, t)), hoursByLine(hours)].join('\n')),
        if (poi.tags['phone'] != null) (Icons.call_outlined, poi.tags['phone']!),
        if (poi.tags['generator:source'] != null) (Icons.bolt_rounded, 'Generator: ${poi.tags['generator:source']}'),
      ];
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 24,
                      backgroundColor: nightSafe(context, poi.category.color),
                      child: Icon(poi.icon, color: nightSafe(context, Colors.white)),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(poi.title, style: theme.textTheme.titleLarge),
                          if (poi.english case final english?) Text(english, style: theme.textTheme.titleMedium),
                          Text([poi.kind, if (meters != null) formatDistance(meters)].join(' · ')),
                        ],
                      ),
                    ),
                    StarButton(poi: poi),
                  ],
                ),
                for (final impact in impacts)
                  Card(
                    margin: const EdgeInsets.only(top: 12),
                    color: nightSafe(context, impact.hazard.type.color).withValues(alpha: 0.16),
                    child: ListTile(
                      leading: Icon(impact.hazard.type.icon, color: nightSafe(context, impact.hazard.type.color)),
                      title: Text(impact.consequence),
                      subtitle: Text('${impact.hazard.type.label} · ${impact.band.label.toLowerCase()}'),
                    ),
                  ),
                if (impacts.isNotEmpty && alternative != null)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.flight_land_rounded),
                    title: Text('Nearest clear airport: ${alternative.title}'),
                    subtitle: Text('${formatDistance(distanceMeters(poi.latitude, poi.longitude, alternative.latitude, alternative.longitude))} '
                        'from here. Airlifts may need to use it instead.'),
                    trailing: onAlternative == null ? null : const Icon(Icons.chevron_right_rounded),
                    onTap: onAlternative == null
                        ? null
                        : () {
                            Navigator.pop(context);
                            onAlternative();
                          },
                  ),
                if (onDirections != null) ...[
                  const SizedBox(height: 12),
                  CoachTarget('place.directions', child: FilledButton.tonalIcon(
                    onPressed: () {
                      Navigator.pop(context);
                      onDirections();
                    },
                    icon: const Icon(Icons.directions_rounded),
                    label: const Text('Directions'),
                  )),
                ],
                if (onAddStop != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        onAddStop();
                      },
                      icon: const Icon(Icons.add_location_alt_rounded),
                      label: const Text('Add as a stop'),
                    ),
                  ),
                const SizedBox(height: 12),
                for (final (icon, text) in rows)
                  ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(icon), title: Text(text)),
                const SizedBox(height: 8),
                Text(
                  poi.category == PoiCategory.parking
                      ? 'The map can\'t tell whether there is a free space. Check the signs for hours and prices.'
                      : '${poi.tags['opening_hours'] == null ? '' : 'Those are the hours of a normal day. '}'
                  'In an emergency it may be closed or out of stock.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// One event in the world, for who tapped it on the home screen: what it is,
/// what to know about such a thing, whose word it is, and the way to more.
library;

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../credits/ripe_credit.dart';
import 'outages_view.dart';
import 'world_event.dart';
import 'world_feed.dart';
import 'world_lines.dart';

/// The event called [id], or the group of fires; null when it is over.
WorldEvent? worldEvent(WorldPicture? picture, String id, DateTime now) {
  final events = picture?.events ?? const <WorldEvent>[];
  final one = events.where((e) => e.id == id && e.showsAt(now)).firstOrNull;
  if (one != null || !id.startsWith('fires:')) return one;
  final fires = [for (final e in events) if (e.kind == WorldKind.fire) e];
  return FireGroup.of(fires).where((g) => g.id == id).firstOrNull?.at(now);
}

/// Shows the event, or everything of its kind when it isn't there any more.
Future<void> showWorldEvent(
  BuildContext context,
  WorldFeed feed, {
  required String id,
  required String kind,
  required void Function(LatLng at) onMap,
}) async {
  final known = WorldKind.values.asNameMap()[kind], picture = feed.picture;
  if (known == null || picture == null) return;
  final event = worldEvent(picture, id, DateTime.now());
  // One sheet at a time: it closes with where to go from there.
  final next = event == null
      ? _Next.all
      : await showModalBottomSheet<_Next>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          showDragHandle: true,
          builder: (context) => ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
            child: WorldEventSheet(
              event: event,
              now: DateTime.now(),
              checked: picture.now,
              onMap: event.isPlace ? () => Navigator.pop(context, _Next.map) : null,
              onAll: () => Navigator.pop(context, _Next.all),
            ),
          ),
        );
  if (!context.mounted) return;
  switch (next) {
    case _Next.map:
      onMap(LatLng(event!.lat, event.lon));
    case _Next.all:
      await (known == WorldKind.outage ? showOutagesSheet(context, feed) : showWorldSheet(context, feed, known));
    case null:
  }
}

enum _Next { map, all }

class WorldEventSheet extends StatelessWidget {
  const WorldEventSheet({
    super.key,
    required this.event,
    required this.now,
    required this.checked,
    required this.onAll,
    this.onMap,
  });

  final WorldEvent event;
  final DateTime now;

  /// How old the picture is that it comes from.
  final DateTime checked;
  final VoidCallback onAll;

  /// Null for what is on no one spot.
  final VoidCallback? onMap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), quiet = theme.colorScheme.onSurfaceVariant, old = now.difference(checked);
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      children: [
        Row(
          children: [
            Icon(event.kind.icon, color: theme.colorScheme.primary, size: 28),
            const SizedBox(width: 12),
            Expanded(child: Text(event.title, style: theme.textTheme.titleLarge)),
          ],
        ),
        const SizedBox(height: 12),
        Text('${event.detail}.', style: theme.textTheme.bodyLarge),
        const SizedBox(height: 4),
        Text('${event.when(now)}.', style: theme.textTheme.bodyMedium?.copyWith(color: quiet)),
        const SizedBox(height: 12),
        Text(event.kind.advice),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (onMap != null)
              FilledButton.icon(
                onPressed: onMap,
                icon: const Icon(Icons.map_rounded),
                label: const Text('Show on the map'),
              ),
            OutlinedButton(onPressed: onAll, child: Text('All ${event.kind.plural.toLowerCase()}')),
            if (event.url case final url? when url.isScheme('https') || url.isScheme('http'))
              TextButton.icon(
                onPressed: () => launchUrl(url, mode: LaunchMode.externalApplication),
                icon: const Icon(Icons.open_in_new_rounded),
                label: const Text('Read more'),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          '${event.source.isEmpty ? '' : 'Source: ${event.source}. '}'
          '${old > const Duration(minutes: 20) ? 'Last checked' : 'Checked'} ${ago(old).toLowerCase()}.',
          style: theme.textTheme.bodySmall?.copyWith(color: quiet),
        ),
        if (event.kind == WorldKind.outage) ...[const SizedBox(height: 12), const RipeCredit()],
      ],
    );
  }
}

/// The rows of [RecentPlaces] in a search, and the question before one goes.
library;

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../map/distance.dart';
import '../platform/feel.dart';
import '../pois/poi.dart' show formatDistance;
import '../routing/trip_stops.dart';
import 'recent_places.dart';
import 'saved_places.dart';

/// Where you navigated to lately. With a [query] only what matches it, and no
/// heading: then it is the start of a longer list.
class RecentPlacesList extends StatefulWidget {
  const RecentPlacesList({super.key, required this.onSelected, this.query = '', this.near});

  final ValueChanged<TripStop> onSelected;
  final String query;

  /// What distances are counted from.
  final LatLng? near;

  @override
  State<RecentPlacesList> createState() => _RecentPlacesListState();
}

class _RecentPlacesListState extends State<RecentPlacesList> {
  /// So many show at first: home and work belong in sight as well.
  static const _few = 3;
  bool _showsAll = false;

  @override
  Widget build(BuildContext context) {
    final recent = context.read<RecentPlaces?>(), saved = context.read<SavedPlaces?>();
    if (recent == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([recent, saved]),
      builder: (context, _) {
        final browsing = widget.query.isEmpty;
        final all = browsing ? recent.besides(saved) : recent.matching(widget.query, saved: saved);
        if (all.isEmpty) return const SizedBox.shrink();
        final shown = browsing && _showsAll ? all : all.take(_few).toList();
        final theme = Theme.of(context);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (browsing)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(header: true, child: Text('Recent trips', style: theme.textTheme.titleSmall)),
                    ),
                    TextButton(onPressed: () => _clear(recent), child: const Text('Clear all')),
                  ],
                ),
              ),
            for (final place in shown)
              ListTile(
                leading: const Icon(Icons.history_rounded),
                title: Text(place.label, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: switch (widget.near) {
                  final near? => Text(
                    formatDistance(distanceMeters(near.latitude, near.longitude, place.at.latitude, place.at.longitude)),
                  ),
                  null => null,
                },
                trailing: IconButton(
                  tooltip: 'Remove ${place.label}',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => _remove(recent, place),
                ),
                onTap: () => widget.onSelected(place),
              ),
            if (browsing && all.length > shown.length)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: TextButton.icon(
                    onPressed: () => setState(() => _showsAll = true),
                    icon: const Icon(Icons.expand_more_rounded),
                    label: Text('Show all ${all.length}'),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _remove(RecentPlaces recent, TripStop place) async {
    if (await _sure('Remove this recent trip?', '“${place.label}” goes from the list on this device.', 'Remove')) {
      recent.remove(place);
    }
  }

  Future<void> _clear(RecentPlaces recent) async {
    const what = 'The list of where you went lately is emptied. Home, work and saved places stay.';
    if (await _sure('Clear all recent trips?', what, 'Clear all')) recent.clear();
  }

  Future<bool> _sure(String question, String what, String yes) async {
    Feel.tick();
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(question),
            content: Text(what),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(yes)),
            ],
          ),
        ) ??
        false;
  }
}

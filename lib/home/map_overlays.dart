/// The small floating widgets layered over the map.
library;

import 'package:flutter_animate/flutter_animate.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../favorites/favorites_store.dart';
import '../favorites/star_button.dart';
import '../hazards/hazard_repository.dart';
import '../pois/poi.dart';
import '../pois/poi_index.dart';
import '../regions/region.dart';

/// Search over the active region's supply locations, fully offline.
///
/// With nothing typed, the search view shows the person's favourites:
/// saved searches as chips (tap to rerun) and starred places (tap to fly
/// there). While typing, the first row saves the query and every result
/// carries a star.
class PlaceSearchBar extends StatelessWidget {
  const PlaceSearchBar({
    super.key,
    required this.index,
    required this.onSelected,
    required this.onOpenSettings,
    this.controller,
  });

  final PoiIndex index;

  /// Lets the map screen open the search from a keyboard shortcut.
  final SearchController? controller;
  final ValueChanged<Poi> onSelected;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    return SearchAnchor(
      searchController: controller,
      builder: (context, controller) => SearchBar(
        controller: controller,
        hintText: index.isEmpty ? 'Download a map to search' : 'Search Walmart, pharmacy, water…',
        leading: const Icon(Icons.search_rounded),
        elevation: const WidgetStatePropertyAll(3),
        onTap: controller.openView,
        onChanged: (_) => controller.openView(),
        trailing: [
          IconButton(tooltip: 'Settings', onPressed: onOpenSettings, icon: const Icon(Icons.tune_rounded)),
        ],
      ),
      suggestionsBuilder: (context, controller) {
        void select(Poi poi) {
          controller.closeView(poi.title);
          // Closing the search view leaves the bar focused, and the keyboard
          // would cover the place sheet and the directions panel.
          FocusManager.instance.primaryFocus?.unfocus();
          onSelected(poi);
        }

        final query = controller.text.trim();
        if (query.isEmpty) {
          return [_FavoritesView(index: index, controller: controller, onSelected: select)];
        }
        final matches = index.filter(query: query).take(30);
        return [
          _SaveSearchTile(query: query),
          for (final poi in matches)
            ListTile(
              leading: Icon(poi.category.icon, color: poi.category.color),
              title: Text(poi.title),
              subtitle: Text([poi.category.label, ?poi.address].join(' · ')),
              trailing: StarButton(poi: poi),
              onTap: () => select(poi),
            ),
          if (matches.isEmpty)
            const ListTile(
              leading: Icon(Icons.search_off_rounded),
              title: Text('No places match in this map'),
            ),
        ];
      },
    );
  }
}

/// "Save this search" / "Search saved": the first row while typing.
class _SaveSearchTile extends StatelessWidget {
  const _SaveSearchTile({required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    final store = context.read<FavoritesStore>();
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final saved = store.isSaved(query);
        return ListTile(
          leading: Icon(
            saved ? Icons.bookmark_rounded : Icons.bookmark_add_outlined,
            color: saved ? scheme.primary : null,
          ),
          title: Text(saved ? 'Search saved' : 'Save this search'),
          subtitle: Text('“$query”'),
          trailing: saved ? const Text('Tap to remove') : null,
          onTap: () => saved ? store.removeSearch(query) : store.saveSearch(query),
        );
      },
    );
  }
}

/// The empty-query view: saved searches, then starred places.
///
/// One widget listening to the store, rather than a list of suggestions,
/// because the search view does not rebuild suggestions when favourites
/// change, only when the text does.
class _FavoritesView extends StatelessWidget {
  const _FavoritesView({required this.index, required this.controller, required this.onSelected});

  final PoiIndex index;
  final SearchController controller;
  final ValueChanged<Poi> onSelected;

  void _rerun(String query) {
    // Setting the value (not just the text) puts the cursor at the end, so
    // the person can keep typing to narrow the search.
    controller.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.read<FavoritesStore>();
    final theme = Theme.of(context);
    Widget header(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(text, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
        );

    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final searches = store.searches;
        final places = store.places;
        if (searches.isEmpty && places.isEmpty) {
          return const ListTile(
            leading: Icon(Icons.star_outline_rounded),
            title: Text('No favourites yet'),
            subtitle: Text('Star a place or save a search, and it will be waiting here, offline.'),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (searches.isNotEmpty) ...[
              header('Saved searches'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final query in searches)
                      InputChip(
                        avatar: const Icon(Icons.bookmark_rounded, size: 18),
                        label: Text(query),
                        onPressed: () => _rerun(query),
                        onDeleted: () => store.removeSearch(query),
                        deleteButtonTooltipMessage: 'Remove saved search',
                      ),
                  ],
                ),
              ),
            ],
            if (places.isNotEmpty) ...[
              header('Starred places'),
              for (final saved in places)
                // Prefer the live copy so a refreshed pack's data wins; fall
                // back to the snapshot when this map doesn't have the place.
                _StarredPlaceTile(saved: saved, live: index.byId(saved.id), onSelected: onSelected),
            ],
          ],
        );
      },
    );
  }
}

class _StarredPlaceTile extends StatelessWidget {
  const _StarredPlaceTile({required this.saved, required this.live, required this.onSelected});

  final Poi saved;
  final Poi? live;
  final ValueChanged<Poi> onSelected;

  @override
  Widget build(BuildContext context) {
    final poi = live ?? saved;
    return ListTile(
      leading: Icon(poi.category.icon, color: poi.category.color),
      title: Text(poi.title),
      subtitle: Text([
        poi.category.label,
        if (live == null) 'not in this map' else ?poi.address,
      ].join(' · ')),
      trailing: StarButton(poi: poi),
      onTap: () => onSelected(poi),
    );
  }
}

/// One-tap category filters. With none selected, every place shows once the
/// map is zoomed in far enough.
class CategoryChips extends StatelessWidget {
  const CategoryChips({
    super.key,
    required this.selected,
    required this.onToggle,
    required this.animate,
    this.nightVision = false,
  });

  final Set<PoiCategory> selected;
  final ValueChanged<PoiCategory> onToggle;
  final bool animate;

  /// Category colours include greens and blues; night vision drops them.
  final bool nightVision;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 42,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: PoiCategory.values.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final category = PoiCategory.values[i];
          final chip = FilterChip(
            avatar: Icon(
              category.icon,
              size: 18,
              color: selected.contains(category) || nightVision ? null : category.color,
            ),
            label: Text(category.shortLabel),
            selected: selected.contains(category),
            showCheckmark: false,
            onSelected: (_) => onToggle(category),
          );
          return animate
              ? chip.animate(delay: (40 * i).ms).fadeIn(duration: 300.ms).slideX(begin: 0.4, end: 0, curve: Curves.easeOutCubic)
              : chip;
        },
      ),
    );
  }
}

/// Zoom in and out, stacked in one pill so they read as a pair.
class ZoomButtons extends StatelessWidget {
  const ZoomButtons({super.key, required this.onZoomIn, required this.onZoomOut});

  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      elevation: 3,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(tooltip: 'Zoom in', onPressed: onZoomIn, icon: const Icon(Icons.add_rounded)),
          SizedBox(width: 24, child: Divider(height: 1, color: scheme.outlineVariant)),
          IconButton(tooltip: 'Zoom out', onPressed: onZoomOut, icon: const Icon(Icons.remove_rounded)),
        ],
      ),
    );
  }
}

/// "Go to my location". Shows a spinner while looking, and a filled icon
/// once the device has been found.
class MyLocationButton extends StatelessWidget {
  const MyLocationButton({super.key, required this.busy, required this.located, required this.onPressed});

  final bool busy;
  final bool located;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FloatingActionButton.small(
      heroTag: 'myLocation',
      tooltip: busy ? 'Finding your location' : 'Go to my location',
      onPressed: busy ? null : onPressed,
      child: busy
          // In the button's own foreground colour (the icon theme the FAB
          // sets): the default, primary, vanishes on a primary button.
          ? Builder(
              builder: (context) => SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2.5, color: IconTheme.of(context).color),
              ),
            )
          : Icon(located ? Icons.my_location_rounded : Icons.location_searching_rounded),
    );
  }
}

/// A vertical pill of map tools that belong together, separated by short
/// rules: one quiet surface instead of a column of loud buttons, so the
/// one accented control below it (your location) is the one that stands out.
class ToolRail extends StatelessWidget {
  const ToolRail({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      elevation: 3,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, child) in children.indexed) ...[
              if (i > 0) SizedBox(width: 24, child: Divider(height: 1, color: scheme.outlineVariant)),
              child,
            ],
          ],
        ),
      ),
    );
  }
}

/// A rounded, translucent capsule used for the status lines.
class _Capsule extends StatelessWidget {
  const _Capsule({required this.child, this.onTap, this.dense = false});

  final Widget child;
  final VoidCallback? onTap;

  /// The smaller size, for lines that must be there but needn't be read
  /// often (the map credits).
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh.withValues(alpha: dense ? 0.8 : 0.94),
      shape: const StadiumBorder(),
      elevation: dense ? 0 : 2,
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: dense
              ? const EdgeInsets.symmetric(horizontal: 9, vertical: 3)
              : const EdgeInsets.fromLTRB(12, 7, 8, 7),
          child: child,
        ),
      ),
    );
  }
}

/// What the map part of the status line says: the map on screen, whether
/// it is saved offline or streamed, and waiting updates, which lead
/// because long names are cut off at the end. An update names the map
/// that has it, which may not be the one on screen.
(IconData, String) regionStatus({
  required Region? region,
  required bool offline,
  List<Region> updates = const [],
  bool streaming = false,
  Region? centerRegion,
}) {
  final r = region;
  if (r == null && streaming && updates.isEmpty) return (Icons.cloud_outlined, 'Streaming: no map saved offline yet');
  if (r == null) return (Icons.map_outlined, 'No map yet');
  return switch (updates) {
    [final only] => (Icons.update_rounded, 'Map update ready: ${only.name}'),
    [_, _, ...] => (Icons.update_rounded, '${updates.length} map updates ready'),
    _ when streaming => switch (centerRegion) {
        final here? => (Icons.offline_pin_rounded, 'Offline map: ${here.name}'),
        null => (Icons.cloud_outlined, 'Streaming: not saved offline'),
      },
    _ when offline => (Icons.offline_pin_rounded, 'Offline map: ${r.name}'),
    _ => (Icons.public_rounded, 'Streaming: ${r.name}'),
  };
}

/// How report syncing is going: an icon, a colour and the words for it.
(IconData, String, Color?) syncStatus(SyncStatus status, ColorScheme scheme) => switch (status) {
      SyncStatus.idle => (Icons.cloud_queue_rounded, 'Reports not synced yet', null),
      SyncStatus.syncing => (Icons.sync_rounded, 'Syncing reports', scheme.primary),
      SyncStatus.synced => (Icons.cloud_done_rounded, 'Reports synced', scheme.primary),
      SyncStatus.offline => (Icons.cloud_off_rounded, 'No connection: reports will sync later', scheme.error),
      // Chosen, not a fault: no alarming colour.
      SyncStatus.paused => (Icons.airplanemode_active_rounded, 'Offline mode: reports wait on this device', null),
    };

/// The one status line over the map: which map you're on (tap for My
/// maps) and, at its end, how report syncing is going (tap the icon to
/// read it). The map gets the words because it is what people look for;
/// syncing gets an icon, unless it has a problem worth reading.
class StatusLine extends StatelessWidget {
  const StatusLine({
    super.key,
    required this.sync,
    required this.region,
    required this.offline,
    this.updates = const [],
    this.streaming = false,
    this.centerRegion,
    this.onTap,
  });

  final SyncStatus sync;
  final Region? region;
  final bool offline;
  final List<Region> updates;
  final bool streaming;
  final Region? centerRegion;

  /// Opens the "My maps" switcher.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (icon, text) = regionStatus(
      region: region,
      offline: offline,
      updates: updates,
      streaming: streaming,
      centerRegion: centerRegion,
    );
    final (syncIcon, syncText, syncColor) = syncStatus(sync, scheme);
    final problem = sync == SyncStatus.offline;
    final shown = problem ? syncText : text;
    return _Capsule(
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: updates.isEmpty ? scheme.onSurfaceVariant : scheme.primary),
          const SizedBox(width: 6),
          Flexible(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.centerLeft,
                children: [...previous, ?current],
              ),
              child: Text(
                shown,
                key: ValueKey(shown),
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium,
              ),
            ),
          ),
          Container(
            width: 1,
            height: 14,
            margin: const EdgeInsets.symmetric(horizontal: 8),
            color: scheme.outlineVariant,
          ),
          Tooltip(
            message: syncText,
            triggerMode: TooltipTriggerMode.tap,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: Icon(
                syncIcon,
                key: ValueKey(sync),
                size: 16,
                color: syncColor ?? scheme.onSurfaceVariant,
                semanticLabel: syncText,
              ),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

/// OpenStreetMap's licence requires visible attribution on the map. It
/// stays on screen, one size down from the status line.
class AttributionChip extends StatelessWidget {
  const AttributionChip({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Capsule(
      dense: true,
      onTap: () => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Map data'),
          content: const Text(
            'Map data © OpenStreetMap contributors, available under the Open '
            'Database License (ODbL 1.0) at openstreetmap.org/copyright.\n\n'
            'Basemap tiles and styles by Protomaps (protomaps.com), styles CC0.\n\n'
            'Cell-tower positions, for finding you when GPS can\'t: OpenCelliD '
            '(opencellid.org), CC BY-SA 4.0.\n\n'
            'Online address search: Photon by Komoot (photon.komoot.io), built on '
            'OpenStreetMap data.\n\n'
            'Hazard reports come from Holdfast users and may be wrong or out of '
            'date. Always follow instructions from local authorities.',
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
        ),
      ),
      child: Text(
        '© OpenStreetMap · Protomaps',
        style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      ),
    );
  }
}

/// Shown over the contour background until the first map is downloaded.
class NoMapCard extends StatelessWidget {
  const NoMapCard({super.key, required this.onChoose});

  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Card(
        margin: const EdgeInsets.all(24),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.map_rounded, size: 48, color: theme.colorScheme.primary),
              const SizedBox(height: 12),
              Text('No offline map yet', style: theme.textTheme.titleLarge),
              const SizedBox(height: 8),
              const Text(
                'Download a city, province, country, continent or the whole world. '
                'It keeps working when the network does not.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: onChoose,
                icon: const Icon(Icons.download_rounded),
                label: const Text('Choose a map'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

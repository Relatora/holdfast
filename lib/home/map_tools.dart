import 'package:material_ui/material_ui.dart';

import '../coach/coach_target.dart';
import '../pois/poi.dart';
import '../theme/holdfast_colors.dart';
import '../theme/night_filter.dart';

/// How far down they are on a phone, and so are those of the world: its button
/// and the one that leads back are on the same spot.
const mapToolsTop = 122.0;

/// The world, Layers and Hazards, stacked in one pill at the side of the map. The
/// number is how many hazards are around, so a glance is enough.
class MapTools extends StatelessWidget {
  const MapTools({
    super.key,
    required this.hazards,
    required this.filtered,
    required this.onLayers,
    required this.onHazards,
    this.onGlobe,
    this.low = false,
  });

  /// How many are within [nearbyMeters].
  final int hazards;

  /// Some hazards are hidden by a filter.
  final bool filtered;
  final VoidCallback onLayers, onHazards;

  /// Opens the whole world. Null where there is another way to it.
  final VoidCallback? onGlobe;

  /// On a phone on its side there is less height for them.
  final bool low;

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final room = BoxConstraints.tightFor(width: 52, height: low ? 44 : 50);
    final tight = low ? IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap) : null;
    return Material(
      color: colors.chrome,
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onGlobe case final onGlobe?) ...[
            IconButton(
              tooltip: 'The world',
              constraints: room,
              style: tight,
              onPressed: onGlobe,
              color: colors.onChrome,
              icon: const Icon(Icons.public_rounded),
            ),
            SizedBox(width: 24, child: Divider(height: 1, color: colors.onChrome.withValues(alpha: 0.25))),
          ],
          IconButton(
            tooltip: 'Layers: what the map shows',
            constraints: room,
            style: tight,
            onPressed: onLayers,
            color: colors.onChrome,
            icon: const Icon(Icons.layers_rounded),
          ),
          SizedBox(width: 24, child: Divider(height: 1, color: colors.onChrome.withValues(alpha: 0.25))),
          CoachTarget(
            'hazards',
            child: IconButton(
              tooltip: hazards == 0
                  ? 'Hazards: none within 50 km'
                  : '$hazards hazard${hazards == 1 ? '' : 's'} within 50 km${filtered ? ', filtered' : ''}',
              constraints: room,
              style: tight,
              onPressed: onHazards,
              color: colors.onChrome,
              icon: Badge(
                isLabelVisible: hazards > 0,
                backgroundColor: scheme.error,
                textColor: scheme.onError,
                label: Text(hazards > 99 ? '99+' : '$hazards'),
                child: Icon(filtered ? Icons.warning_amber_rounded : Icons.warning_rounded),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The kinds of place, one tap each: "Water" leaves only water on the map.
/// Tapping more adds them, and tapping the last one again brings
/// everything back.
///
/// What people run out of first comes first. Parking isn't among them: a city
/// full of P signs helps nobody. It shows where a trip ends, and all of it is
/// a layer.
class PlaceFilters extends StatelessWidget {
  const PlaceFilters({
    super.key,
    required this.selected,
    required this.onToggle,
    required this.onAll,
    this.wrap = false,
  });

  static const order = [
    PoiCategory.water,
    PoiCategory.medical,
    PoiCategory.grocery,
    PoiCategory.shelter,
    PoiCategory.fuel,
    PoiCategory.hardware,
    PoiCategory.bigbox,
    PoiCategory.outdoor,
    PoiCategory.airport,
  ];

  final Set<PoiCategory> selected;
  final ValueChanged<PoiCategory> onToggle;
  final VoidCallback onAll;

  /// Several rows, where a mouse can't swipe along one.
  final bool wrap;

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    Widget chip({
      required Widget icon,
      required String label,
      required bool on,
      required VoidCallback onTap,
      String? hint,
    }) {
      final ink = on ? colors.chrome : colors.onChrome;
      return Semantics(
        button: true,
        selected: on,
        hint: hint,
        child: Padding(
          // The finger gets more than the eye sees.
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Material(
            color: on ? colors.onChrome : colors.chrome,
            elevation: 1.5,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Container(
                constraints: const BoxConstraints(minHeight: 38),
                padding: const EdgeInsets.fromLTRB(10, 0, 14, 0),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconTheme(
                      data: IconThemeData(size: 20, color: ink),
                      child: icon,
                    ),
                    const SizedBox(width: 6),
                    MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.4,
                      child: Text(
                        label,
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: ink),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final chips = [
      if (selected.isNotEmpty)
        chip(icon: const Icon(Icons.close_rounded), label: 'All places', on: false, onTap: onAll),
      for (final category in order)
        CoachTarget(
          'filter.${category.name}',
          child: chip(
            icon: Icon(category.icon, color: selected.contains(category) ? null : nightSafe(context, category.color)),
            label: category.shortLabel,
            on: selected.contains(category),
            hint: selected.contains(category) ? 'Tap to stop showing these' : 'Shows only these on the map',
            onTap: () => onToggle(category),
          ),
        ),
    ];
    if (wrap) return Wrap(spacing: 8, children: chips);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(spacing: 8, children: chips),
    );
  }
}

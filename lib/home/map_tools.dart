import 'package:material_ui/material_ui.dart';

import '../coach/coach_target.dart';
import '../pois/poi.dart';
import '../theme/holdfast_colors.dart';
import '../theme/night_filter.dart';

/// How far down they are on a phone, and so are those of the world: its button
/// and the one that leads back are on the same spot.
const mapToolsTop = 120.0;

/// Which of the map's buttons fit in the height a phone has left above the
/// panel, and on which side.
///
/// The panel is as tall as its words, so this height changes by a line at any
/// moment. It is worked out from the sizes of the buttons themselves: a number
/// picked by eye is wrong as soon as one more button joins them.
class MapButtonsFit {
  /// [room] is the map's height between the status bar and the panel. [zoom]
  /// says whether there are zoom buttons, [kinds] whether the kinds of place are
  /// under the search bar, and [tools] how many are in the pill. [wasRight] is
  /// where the pill is now.
  factory MapButtonsFit(
    double room, {
    required bool zoom,
    required bool kinds,
    required int tools,
    required bool wasRight,
  }) {
    final pill = mapToolsTop + MapTools.heightOf(tools);
    final column = below + (zoom ? _zoom + between : 0) + _here;
    // The way to where you are comes and goes as the map moves. Its place is
    // kept, or the pill would change sides under a finger.
    final both = pill + _apart + column;
    return MapButtonsFit._(
      toolsRight: room >= both + (wasRight ? 0 : line),
      tools: room >= mapToolsTop + MapTools.heightOf(tools) + _apart,
      creditAside: room < pill + _apart + _credit,
      zoom: zoom && room >= (kinds ? _kindsEnd : _barEnd) + _apart + column,
      alwaysAll: room >= both + line,
    );
  }

  const MapButtonsFit._({
    required this.toolsRight,
    required this.tools,
    required this.creditAside,
    required this.zoom,
    required this.alwaysAll,
  });

  /// Between the lowest button and the panel, and between two of them.
  static const below = 8.0, between = 8.0;

  /// One line more in the panel. A pill that had to go to the left comes back
  /// only with this to spare, or it would hop from side to side as you turn
  /// the dial and the words under it change.
  static const line = 32.0;

  static const _apart = 6.0, _zoom = 97.0, _here = 56.0, _barEnd = 72.0, _kindsEnd = 116.0, _credit = 36.0;

  /// The pill is above the zoom buttons. Else it is on the other side.
  final bool toolsRight;

  /// There is room for the pill at all, and for the zoom buttons.
  final bool tools, zoom;

  /// The pill on the left reaches down to the map's credit, which goes beside
  /// it.
  final bool creditAside;

  /// Everything fits, wherever the pill was.
  final bool alwaysAll;
}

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

  /// How tall the pill is with [count] buttons in it, on a phone held upright.
  static double heightOf(int count) => count * tall + count - 1;
  static const tall = 48.0;

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final room = BoxConstraints.tightFor(width: 52, height: low ? 44 : tall);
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
    PoiCategory.lodging,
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

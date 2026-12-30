/// The world's events on the street map, for as long as the globe has sent it
/// somewhere. Whoever zooms in on a flood has to find it there.
library;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../hazards/hazard.dart';
import '../map/world_markers.dart';
import '../theme/night_filter.dart';
import 'centre_look.dart';
import 'globe/globe_view.dart';
import 'home_link.dart';
import 'world_event.dart';
import 'world_model.dart';

/// How close, in degrees, two marks are the same event.
const _same = 0.25;

HazardType? _typeOf(WorldKind kind) => switch (kind) {
  WorldKind.quake => HazardType.earthquake,
  WorldKind.eruption => HazardType.volcanicEruption,
  WorldKind.fire => HazardType.fire,
  WorldKind.flood => HazardType.flood,
  _ => null,
};

/// The events going on that the map doesn't have among its own hazards,
/// [drawn].
Iterable<WorldEvent> eventsBeside(WorldModel model, List<Hazard> drawn) => model.all.where(
  (event) =>
      event.hazard == null &&
      event.isPlace &&
      (!event.isMinor || event.id == model.chosen?.id) &&
      model.watches(event.kind) &&
      event.showsAt(model.time) &&
      !drawn.any(
        (h) =>
            h.official &&
            h.type == _typeOf(event.kind) &&
            (h.latitude - event.lat).abs() < _same &&
            lonFrom(h.longitude, event.lon).abs() < _same,
      ),
);

/// The one closest to [at], if it is close enough for "all clear" to be the
/// wrong thing to say. The world's events are a point each, however large
/// the flood, so this is generous. But a volcano that has rumbled for years is
/// its neighbours' concern, not that of everybody three hours away.
({WorldEvent event, double meters})? eventNear(WorldModel model, List<Hazard> drawn, LatLng at) {
  ({WorldEvent event, double meters})? best;
  for (final event in eventsBeside(model, drawn)) {
    final meters = degreesBetween(at.longitude, at.latitude, event.lon, event.lat) * 111195;
    final close = event.sinceYear == null ? 300000 : 30000;
    if (meters <= close && meters < (best?.meters ?? double.infinity)) best = (event: event, meters: meters);
  }
  return best;
}

class WorldOnMap extends StatelessWidget {
  const WorldOnMap({super.key, required this.link, required this.drawn, required this.zoom, required this.night});

  final HomeLink link;

  /// What the map shows already, as hazards of its own.
  final List<Hazard> drawn;
  final double zoom;
  final bool night;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: link.away,
    builder: (context, away, _) {
      // Only there with the command centre around the map.
      final model = away ? context.watch<WorldModel?>() : null;
      if (model == null) return const SizedBox.shrink();
      final dark = Theme.of(context).brightness == Brightness.dark, chosen = model.chosen?.id;
      return NightFilter(
        on: night,
        child: WorldMarkerLayer(
          markers: [
            for (final event in eventsBeside(model, drawn))
              Marker(
                key: ValueKey(event.id),
                point: LatLng(event.lat, event.lon),
                width: 200,
                height: 84,
                child: _Mark(
                  event: event,
                  dark: dark,
                  // A hundred fires have no room for a hundred names.
                  named: event.level > 1 || event.id == chosen || zoom >= 7,
                  onTap: () => link.onEvent(event),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _Mark extends StatelessWidget {
  const _Mark({required this.event, required this.dark, required this.named, required this.onTap});
  final WorldEvent event;
  final bool dark, named;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final look = CentreLook.of(context), kind = event.kind;
    return Stack(
      alignment: Alignment.center,
      children: [
        Tooltip(
          message: '${event.title}\n${event.detail}\nSee it on the globe',
          child: Semantics(
            button: true,
            label: event.title,
            child: Material(
              color: dark ? kind.onDark : kind.onLight,
              shape: CircleBorder(side: BorderSide(color: dark ? Colors.black : Colors.white, width: 2)),
              elevation: 3,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.all(7),
                  child: Icon(kind.icon, size: 22, color: dark ? Colors.black : Colors.white),
                ),
              ),
            ),
          ),
        ),
        if (named)
          Align(
            alignment: Alignment.bottomCenter,
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: DecoratedBox(
                  decoration: BoxDecoration(color: look.slab, borderRadius: BorderRadius.circular(6)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    child: Text(
                      event.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: look.ink),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

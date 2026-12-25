import 'package:latlong2/latlong.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import '../hazards/hazard.dart';
import '../theme/night_filter.dart';
import 'hazard_marker.dart';
import 'world_markers.dart';

/// The other places a hazard was reported at, as small dots in its colour: a
/// flood three people saw from three streets is one mark, and still in all
/// three. Directions keep out of each, so each has to be on the map.
class AlsoAtLayer extends StatelessWidget {
  const AlsoAtLayer({super.key, required this.hazards});

  final Iterable<Hazard> hazards;

  static const _size = 16.0;

  /// Closer to its mark than this, in pixels, a dot would only spoil the
  /// picture: zoom in, and it steps out from under it.
  static const _clear = (HazardMarker.size + _size) / 2;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    Offset onScreen(Hazard h) => camera.projectAtZoom(LatLng(h.latitude, h.longitude));
    return WorldMarkerLayer(
      markers: [
        for (final hazard in hazards)
          for (final place in hazard.alsoAt)
            if ((onScreen(place) - onScreen(hazard)).distance >= _clear)
              Marker(
                key: ValueKey('also-${place.id}'),
                point: LatLng(place.latitude, place.longitude),
                width: _size,
                height: _size,
                child: Semantics(
                  label: '${hazard.type.label}, also reported here',
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: nightSafe(context, hazard.type.color),
                      border: Border.all(color: nightSafe(context, Colors.white), width: 2.5),
                      boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 4)],
                    ),
                  ),
                ),
              ),
      ],
    );
  }
}

import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../hazards/hazard.dart';
import '../hazards/hazard_details.dart';
import '../outlook/outlook_text.dart' show describeFire;
import 'hazard_marker.dart';

/// From this zoom on (a phone shows about 150 km) every official wildfire
/// gets the full marker.
const fireMarkerZoom = 8.0;

/// Fires closer together on the screen than this would hide each other.
const _crowdedPixels = 60.0;

/// The official wildfires among [hazards] to draw as dots at [zoom], by id:
/// the ones whose markers would overlap.
///
/// Hundreds of fires burn at once in summer, and full markers would cover a
/// continent with one orange heap. Dots show where they are and how large. A
/// fire on its own keeps its marker, however far out the map is, and so does
/// what people report, since it is there to be confirmed.
Set<String> fireDotIds(Iterable<Hazard> hazards, double zoom) {
  if (zoom >= fireMarkerZoom) return const {};
  // Sorted into squares, so each fire is only compared with those around it.
  final squares = <(int, int), List<({String id, Offset at})>>{};
  for (final fire in hazards) {
    if (fire.wildfire == null) continue;
    final at = const Epsg3857().latLngToOffset(LatLng(fire.latitude, fire.longitude), zoom);
    squares.putIfAbsent((at.dx ~/ _crowdedPixels, at.dy ~/ _crowdedPixels), () => []).add((id: fire.id, at: at));
  }
  bool crowded((int, int) square, ({String id, Offset at}) fire) {
    for (var x = square.$1 - 1; x <= square.$1 + 1; x++) {
      for (var y = square.$2 - 1; y <= square.$2 + 1; y++) {
        for (final other in squares[(x, y)] ?? const <({String id, Offset at})>[]) {
          if (other.id != fire.id && (other.at - fire.at).distance < _crowdedPixels) return true;
        }
      }
    }
    return false;
  }

  return {
    for (final MapEntry(key: square, value: fires) in squares.entries)
      for (final fire in fires)
        if (crowded(square, fire)) fire.id,
  };
}

/// 7 px across for 1 ha, 12 for 1,000 ha, 17 for a million, up close. The
/// further out, the smaller: at the size of a continent they are specks, so
/// a bad summer still reads as where the fires are and not as one heap.
double fireDotSize(double hectares, double zoom) =>
    (7 + 5 / 3 * math.log(math.max(1, hectares)) / math.ln10) * ((zoom - 1) / 6).clamp(0.45, 1.0);

/// One still dot per fire, the largest on top.
Widget fireDotLayer(
  BuildContext context,
  Iterable<Hazard> fires, {
  required double zoom,
  required void Function(Hazard) onTap,
  bool nightVision = false,
}) {
  final scheme = Theme.of(context).colorScheme;
  final sorted = fires.toList()..sort((a, b) => a.wildfire!.hectares.compareTo(b.wildfire!.hectares));
  return MarkerLayer(
    markers: [
      for (final fire in sorted)
        Marker(
          key: ValueKey('dot-${fire.id}'),
          point: LatLng(fire.latitude, fire.longitude),
          width: 28,
          height: 28,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onTap(fire),
            child: Semantics(
              button: true,
              label: sentenceCase(describeFire(fire.wildfire!)),
              child: Center(
                child: Container(
                  width: fireDotSize(fire.wildfire!.hectares, zoom),
                  height: fireDotSize(fire.wildfire!.hectares, zoom),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: nightVision ? scheme.primary : fire.type.color,
                    border: Border.all(color: scheme.surface, width: zoom < 5 ? 0.75 : 1.5),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

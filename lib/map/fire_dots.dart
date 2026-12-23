import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../hazards/hazard.dart';
import '../hazards/hazard_details.dart';
import '../outlook/outlook_text.dart' show describeFire;
import 'hazard_marker.dart';

/// From this zoom on (a phone shows about 150 km) an official wildfire gets
/// the full marker.
const fireMarkerZoom = 8.0;

/// Whether [hazard] is drawn as a dot at [zoom].
///
/// Hundreds of wildfires burn at once in summer. Full markers would cover a
/// continent with one orange heap; dots show where they are and how large.
/// What people report keeps its marker, since it is there to be confirmed.
bool isFireDot(Hazard hazard, double zoom) => zoom < fireMarkerZoom && hazard.wildfire != null;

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

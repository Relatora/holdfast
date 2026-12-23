import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import '../location/locator.dart';
import 'map_palette.dart';

/// The device's position on the map: a dot for a GPS fix, inside a circle
/// as wide as its likely error.
///
/// A rough fix (cell towers, network) gets a hollow, dashed-looking ring
/// and no solid dot, so a position that may be kilometres off never reads
/// as "you are exactly here".
List<Widget> locationLayers(Fix? fix, MapPalette map) {
  if (fix == null) return const [];
  final color = map.ink;
  // Neither layer may catch taps. People report where they stand, so markers
  // lie right under the dot; and a rough fix's circle is kilometres wide.
  return [
    IgnorePointer(
      child: CircleLayer(
        circles: [
          CircleMarker(
            point: fix.at,
            radius: fix.accuracyMeters,
            useRadiusInMeter: true,
            color: color.withValues(alpha: fix.approximate ? 0.10 : 0.15),
            borderColor: color.withValues(alpha: 0.7),
            borderStrokeWidth: fix.approximate ? 2 : 1,
          ),
        ],
      ),
    ),
    MarkerLayer(
      markers: [
        Marker(
          point: fix.at,
          width: 26,
          height: 26,
          child: Semantics(
            label: fix.approximate
                ? 'Your approximate location, from ${fix.source.label.toLowerCase()}, '
                      'within ${formatAccuracy(fix.accuracyMeters)}'
                : 'Your location, within ${formatAccuracy(fix.accuracyMeters)}',
            child: IgnorePointer(
              child: _Dot(color: color, edge: map.halo, hollow: fix.approximate),
            ),
          ),
        ),
      ],
    ),
  ];
}

/// "±40 m" or "±1.8 km".
String formatAccuracy(double meters) =>
    meters < 1000 ? '±${meters.round()} m' : '±${(meters / 1000).toStringAsFixed(1)} km';

class _Dot extends StatelessWidget {
  const _Dot({required this.color, required this.edge, required this.hollow});

  final Color color, edge;
  final bool hollow;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: hollow ? edge.withValues(alpha: 0.85) : color,
        border: Border.all(color: hollow ? color : edge, width: 3),
        boxShadow: const [BoxShadow(blurRadius: 4, color: Color(0x55000000))],
      ),
    );
  }
}

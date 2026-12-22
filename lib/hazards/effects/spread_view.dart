import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../map/hazard_marker.dart';
import '../../map/map_palette.dart';
import '../../outlook/outlook.dart';
import '../hazard.dart';
import '../hazard_details.dart';
import 'spread.dart';

/// How far ahead the dotted edges are drawn, the same marks as the dial's.
const _edges = [Duration(minutes: 15), Duration(hours: 1), Duration(hours: 3), Duration(hours: 6)];

/// The downwind cloud of every drifting hazard: filled as far as it is
/// thought to reach [ahead] of [now], with dotted edges where it is going,
/// each labelled with the time it gets there.
///
/// It is the cloud the panel's sentence and the directions work from, so
/// what is drawn is what is said.
List<Widget> spreadLayers(
  Iterable<Hazard> hazards, {
  required MapPalette map,
  required DateTime now,
  required Duration ahead,
  required String Function(DateTime) clock,
}) {
  final polygons = <Polygon>[];
  final labels = <Marker>[];
  for (final hazard in hazards) {
    if (!plumeDrifts(hazard) || hazard.wind == null) continue;
    final color = driftColor(hazard.type);
    // A planned release hasn't started: count its edges from when it will.
    final start = hazardStart(hazard);
    final base = start.isAfter(now) ? start : now;
    double? length;
    for (final edge in _edges.reversed) {
      final hours = hoursSinceStart(hazard, base.add(edge));
      final plume = hours > plumeHours.last ? null : plumeAfter(hazard, hours);
      // It stops growing once it has thinned out: one edge there, not three.
      if (plume == null || plume.lengthMeters == length) continue;
      length = plume.lengthMeters;
      polygons.add(
        Polygon(
          points: plume.outline,
          color: color.withValues(alpha: 0.05),
          borderColor: color.withValues(alpha: 0.85),
          borderStrokeWidth: 2,
          pattern: const StrokePattern.dotted(spacingFactor: 2.2),
        ),
      );
      labels.add(_label(hazard, plume, clock(base.add(edge)), map));
    }
    if (plumeAfter(hazard, hoursSinceStart(hazard, now.add(ahead))) case final cloud?) {
      polygons.add(
        Polygon(
          points: cloud.outline,
          color: color.withValues(alpha: 0.36),
          borderColor: color,
          borderStrokeWidth: 2.5,
        ),
      );
    }
  }
  return [PolygonLayer(polygons: polygons), MarkerLayer(markers: labels)];
}

/// The cloud's colour: the hazard's own, lifted where that is too dark to
/// see on a dark map.
Color driftColor(HazardType type) => switch (type) {
  HazardType.leadDust => const Color(0xFF7EA3C7),
  HazardType.chemicalSpill => const Color(0xFF3FC47A),
  HazardType.gasLeak => const Color(0xFFB07FEB),
  HazardType.radiation => const Color(0xFFD9BE1E),
  HazardType.fire => const Color(0xFFE08A5A),
  HazardType.volcanicAsh || HazardType.volcanicEruption => const Color(0xFF93A5AE),
  _ => type.color,
};

/// The time, standing on the far end of the edge it belongs to.
Marker _label(Hazard hazard, Plume plume, String text, MapPalette map) {
  final from = LatLng(hazard.latitude, hazard.longitude);
  const distance = Distance();
  final tip = plume.outline.reduce((a, b) => distance(from, b) > distance(from, a) ? b : a);
  return Marker(
    point: tip,
    width: 90,
    height: 20,
    child: Center(
      child: Text(
        text,
        maxLines: 1,
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          color: map.ink,
          fontSize: 14,
          height: 1,
          fontWeight: FontWeight.w600,
          shadows: [
            for (final o in const [Offset(1, 1), Offset(-1, 1), Offset(1, -1), Offset(-1, -1)])
              Shadow(color: map.halo, offset: o, blurRadius: 2),
          ],
        ),
      ),
    ),
  );
}

/// Turns everything drawn through it to shades of red, for night vision:
/// the colours of hazards and readings are full of the blue and green that
/// undo the eyes' dark adaptation. Bright stays bright, so a danger area
/// still stands out from the ground.
class NightFilter extends StatelessWidget {
  const NightFilter({super.key, required this.on, required this.child});
  final bool on;
  final Widget child;

  static const _toRed = ColorFilter.matrix([
    0.45, 0.45, 0.25, 0, 0, //
    0.04, 0.05, 0.02, 0, 0, //
    0, 0, 0, 0, 0, //
    0, 0, 0, 1, 0, //
  ]);

  @override
  Widget build(BuildContext context) => on ? ColorFiltered(colorFilter: _toRed, child: child) : child;
}

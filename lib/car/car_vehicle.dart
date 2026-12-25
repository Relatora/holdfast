/// Your vehicle for the car's own map: the outlines it is stacked up from,
/// as numbers. The car draws them itself (see CarVehicle.kt), because a phone
/// with its screen off may not be able to make a picture.
library;

import 'dart:typed_data';
import 'dart:ui';

import '../vehicle/vehicle.dart';
import '../vehicle/vehicle_model.dart';

Map<String, Object?> carVehicle(Vehicle vehicle, Color paint) {
  final model = VehicleModel.of(vehicle, paint);
  return {
    'length': model.length,
    'width': model.width,
    'size': model.size,
    'slices': [
      for (final (z, shapes) in model.slices)
        {
          'z': z,
          'shapes': [
            for (final (path, color) in shapes) {..._outline(path), 'color': color.toARGB32()},
          ],
        },
    ],
  };
}

/// [path] as corners: x, y, x, y… and the index after each closed part's last.
Map<String, Object> _outline(Path path) {
  final points = <double>[];
  final ends = <int>[];
  for (final part in path.computeMetrics()) {
    final steps = (part.length / 0.75).ceil().clamp(8, 400);
    final all = [for (var i = 0; i < steps; i++) part.getTangentForOffset(part.length * i / steps)!.position];
    // Straight edges need only their ends.
    var kept = all.first;
    points.addAll([kept.dx, kept.dy]);
    for (var i = 1; i < all.length; i++) {
      final next = all[(i + 1) % all.length], way = next - kept, here = all[i] - kept;
      final off = way.distance == 0 ? 1.0 : (way.dx * here.dy - way.dy * here.dx).abs() / way.distance;
      if (off < 0.05) continue;
      kept = all[i];
      points.addAll([kept.dx, kept.dy]);
    }
    ends.add(points.length ~/ 2);
  }
  return {'points': Float64List.fromList(points), 'ends': Int32List.fromList(ends)};
}

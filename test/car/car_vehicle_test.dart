import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/car_vehicle.dart';
import 'package:holdfast/vehicle/vehicle.dart';
import 'package:holdfast/vehicle/vehicle_model.dart';

void main() {
  test('every vehicle travels as outlines the size it is', () {
    for (final vehicle in Vehicle.values) {
      final sent = carVehicle(vehicle, VehicleColor.red.color);
      final model = VehicleModel.of(vehicle, VehicleColor.red.color);
      final slices = (sent['slices']! as List).cast<Map<String, Object?>>();
      expect(slices, hasLength(model.slices.length), reason: vehicle.name);
      var corners = 0;
      for (final slice in slices) {
        for (final shape in (slice['shapes']! as List).cast<Map<String, Object?>>()) {
          final points = shape['points']! as Float64List, ends = shape['ends']! as Int32List;
          expect(ends.last * 2, points.length);
          expect(points.every((p) => p.abs() < model.length), isTrue, reason: '${vehicle.name}: $points');
          corners += ends.last;
        }
      }
      expect(corners, greaterThan(30), reason: vehicle.name);
      final bytes = const StandardMethodCodec().encodeMethodCall(MethodCall('vehicle', sent)).lengthInBytes;
      expect(bytes, lessThan(150000), reason: '${vehicle.name} is a lot to send');
    }
  });

  test('a straight edge is only its ends', () {
    // The plain arrow: four corners, give or take where the outline was met.
    final slices = carVehicle(Vehicle.arrow, VehicleColor.white.color)['slices']! as List;
    final outline = ((slices.first as Map)['shapes'] as List).first as Map;
    expect((outline['ends'] as Int32List).last, lessThan(12));
  });
}

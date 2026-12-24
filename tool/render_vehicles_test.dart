/// Draws every vehicle from all sides, to look at.
///
///     flutter test tool/render_vehicles_test.dart
///
/// Writes build/vehicles-light.png, -dark and -nightVision: a row for each
/// kind, turning on the tilted map, then flat from above, then its colours.
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/map/map_palette.dart';
import 'package:holdfast/navigation/drive_view.dart';
import 'package:holdfast/theme/app_theme_mode.dart';
import 'package:holdfast/vehicle/vehicle.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final mode in AppThemeMode.values.where((m) => m != AppThemeMode.system)) {
    test('vehicles, ${mode.name}', () async {
      const cell = 100.0;
      final palette = MapPalette.of(mode), night = mode == AppThemeMode.nightVision;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..drawColor(palette.land, BlendMode.src);
      canvas.scale(1.5);
      for (final (row, vehicle) in Vehicle.values.indexed) {
        for (var column = 0; column < 10; column++) {
          final colors = VehicleColor.values;
          final x = (column + 0.5) * cell, y = (row + 0.5) * cell;
          canvas.drawRect(
            Rect.fromCenter(center: Offset(x, y), width: 14, height: cell),
            Paint()..color = palette.roads[1],
          );
          canvas.save();
          canvas.translate(x, y);
          paintPuck(
            canvas,
            vehicle: vehicle,
            paint: colors[column < 6 ? 0 : (row + column) % colors.length].color,
            palette: palette,
            angle: column < 5 ? column * math.pi / 4 : 0,
            lean: column == 5 ? 0 : 46 * math.pi / 180,
            breath: column / 10,
            stride: math.sin(column * 1.3),
            night: night,
          );
          canvas.restore();
        }
      }
      final image = await recorder.endRecording().toImage(
        (10 * cell * 1.5).toInt(),
        (Vehicle.values.length * cell * 1.5).toInt(),
      );
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('build/vehicles-${mode.name}.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    });
  }
}

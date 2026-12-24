/// Draws every hazard's moving picture, to look at.
///
///     flutter test tool/render_scenes_test.dart
///
/// Writes build/scenes-light.png, -dark and -nightVision: for each kind of
/// hazard six moments of its loop on the map's land, then at the size of a
/// marker on land and on water, and as small as a crowd gets.
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/map/map_palette.dart';
import 'package:holdfast/map/scenes/hazard_scene.dart';
import 'package:holdfast/theme/app_theme_mode.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final mode in AppThemeMode.values.where((m) => m != AppThemeMode.system)) {
    test('scenes, ${mode.name}', () async {
      const cell = 104.0, across = 8, rows = 14;
      final palette = MapPalette.of(mode), night = mode == AppThemeMode.nightVision;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..drawColor(palette.land, BlendMode.src);
      for (final (i, type) in HazardType.values.indexed) {
        final left = (i ~/ rows) * across * cell, y = (i % rows + 0.5) * cell;
        for (var f = 0; f < 6; f++) {
          paintHazardScene(canvas, Offset(left + (f + 0.5) * cell, y), 48, type, f / 6, night: night);
        }
        canvas.drawRect(Rect.fromLTWH(left + 7 * cell, y - cell / 2, cell, cell), Paint()..color = palette.water);
        final fire = type == HazardType.fire;
        for (final column in [6.5, 7.5]) {
          final x = left + column * cell;
          paintHazardScene(canvas, Offset(x, y - 20), 20, type, stillScene, night: night);
          paintHazardScene(canvas, Offset(x - 20, y + 26), 11, type, stillScene, night: night, disc: !fire);
          paintHazardScene(canvas, Offset(x + 16, y + 26), 6, type, stillScene, night: night, disc: !fire);
        }
      }
      final image = await recorder.endRecording().toImage((2 * across * cell).toInt(), (rows * cell).toInt());
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('build/scenes-${mode.name}.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    });
  }
}

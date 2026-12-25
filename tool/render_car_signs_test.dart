/// Films the phone's moving hazard scenes, for the car to play.
///
///     flutter test tool/render_car_signs_test.dart
///     python tool/pack_car_signs.py
///
/// The car's map is drawn by Android code, with no Flutter screen to borrow.
/// Rather than draw all 28 scenes a second time in Kotlin, one loop of each is
/// filmed here: 24 frames, six across and four down, in build/car-signs. The
/// second step packs them small into the Android app. Run both again after
/// changing a scene; test/car/hazard_signs_test.dart notices a missing one.
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/map/scenes/hazard_scene.dart';
import 'package:material_ui/material_ui.dart';

const cell = 128.0, across = 6, down = 4;

void main() {
  test('films every scene', () async {
    for (final type in HazardType.values) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      for (var i = 0; i < across * down; i++) {
        final middle = Offset((i % across + 0.5) * cell, (i ~/ across + 0.5) * cell);
        // A hair inside its cell, so no frame bleeds into the next.
        paintHazardScene(canvas, middle, cell / 2 - 1, type, i / (across * down));
      }
      final image = await recorder.endRecording().toImage((across * cell).toInt(), (down * cell).toInt());
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('build/car-signs/${type.name}.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    }
  });
}

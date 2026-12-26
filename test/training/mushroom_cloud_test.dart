import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/training/mushroom_cloud.dart';
import 'package:material_ui/material_ui.dart';

/// A moment of the whole explosion on black, as pixels.
Future<Uint8List> _frame(SmokeSheet sheet, double t, {bool night = false}) async {
  const size = Size(200, 200), ground = Offset(100, 170);
  final recorder = ui.PictureRecorder(), canvas = Canvas(recorder);
  canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black);
  paintBlast(canvas, size, ground, 140, 90, t, night: night);
  paintMushroomCloud(canvas, ground, 140, t, sheet: sheet, night: night);
  paintBlastFront(canvas, size, ground, 140, t, night: night);
  final image = await recorder.endRecording().toImage(200, 200);
  return (await image.toByteData())!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SmokeSheet sheet;
  setUpAll(() async => sheet = await SmokeSheet.make());

  test('the shock wave only runs outwards, and reaches the last ring', () {
    var last = shockFront(0);
    expect(last, 0);
    for (var t = 0.05; t < BlastTimes.end; t += 0.05) {
      expect(shockFront(t), greaterThanOrEqualTo(last));
      last = shockFront(t);
    }
    expect(last, 1);
    expect(BlastTimes.front < BlastTimes.grown && BlastTimes.grown < BlastTimes.end, isTrue);
  });

  test('night vision gets nothing but red, and no flash over the map', () async {
    for (final t in [0.06, 0.3, 1.0, 2.5, 5.0, 60.0]) {
      final seen = await _frame(sheet, t, night: true);
      var green = 0, blue = 0;
      for (var i = 0; i < seen.length; i += 4) {
        if (seen[i + 1] > green) green = seen[i + 1];
        if (seen[i + 2] > blue) blue = seen[i + 2];
      }
      expect((green, blue), (0, 0), reason: 'at $t s');
      // The far corner, where only the flash reaches.
      expect(seen[0], lessThan(8), reason: 'at $t s');
    }
    expect((await _frame(sheet, 0.06))[0], greaterThan(200), reason: 'by day it does flash');
  });

  test('the cloud stands on its ground and is as tall as asked for, however long it has rolled', () async {
    for (final t in [6.4, 90.0, 7200.0]) {
      final seen = await _frame(sheet, t);
      final rows = [
        for (var y = 0; y < 200; y++)
          if ([for (var x = 0; x < 200; x++) seen[(y * 200 + x) * 4]].any((red) => red > 60)) y,
      ];
      expect(rows.first, inInclusiveRange(22, 48), reason: 'its top at $t s');
      expect(rows.last, inInclusiveRange(160, 184), reason: 'its foot at $t s');
    }
  });
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/map/hazard_marker.dart';
import 'package:material_ui/material_ui.dart';

/// The car draws its own signs, in Kotlin. A kind of hazard added on the phone
/// must not turn up there as a grey "something".
void main() {
  const car = 'android/app/src/main/kotlin/dev/holdfast/holdfast/car';

  test('the car has a picture, and the phone\'s colour, for every kind of hazard', () {
    final pictures = File('$car/CarIcons.kt').readAsStringSync();
    final signs = File('$car/HazardSigns.kt').readAsStringSync();
    final colors = {
      for (final m in RegExp(r'"(\w+)" to 0x([0-9A-F]{8})').allMatches(signs)) m[1]!: Color(int.parse(m[2]!, radix: 16)),
    };
    expect(colors, {for (final type in HazardType.values) type.name: type.color});
    for (final type in HazardType.values) {
      if (type != HazardType.other) expect(pictures, contains('"${type.name}" to "M'), reason: type.name);
      for (final folder in ['signs', 'stills']) {
        final picture = File('android/app/src/main/assets/car/$folder/${type.name}.webp');
        expect(picture.existsSync(), isTrue, reason: '${type.name}: run tool/render_car_signs_test.dart and tool/pack_car_signs.py');
      }
    }
  });
}

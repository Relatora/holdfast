import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/vehicle/vehicle.dart';
import 'package:holdfast/vehicle/vehicle_model.dart';
import 'package:holdfast/vehicle/vehicle_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The colour in the middle of a vehicle's roof, seen from above.
Future<Color> _roof(Vehicle vehicle, Color paint, {bool night = false}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..translate(48, 48);
  VehicleModel.of(vehicle, paint, night: night).paint(canvas, angle: 0, lean: 0);
  final image = await recorder.endRecording().toImage(96, 96);
  final bytes = (await image.toByteData())!;
  final i = (51 * 96 + 48) * 4;
  return Color.fromARGB(bytes.getUint8(i + 3), bytes.getUint8(i), bytes.getUint8(i + 1), bytes.getUint8(i + 2));
}

void main() {
  test('by car you are what you chose; otherwise what you travel by', () {
    expect(Vehicle.on(LegKind.car, Vehicle.pickup), Vehicle.pickup);
    expect(Vehicle.on(LegKind.walk, Vehicle.pickup), Vehicle.person);
    expect(Vehicle.on(LegKind.bike, Vehicle.pickup), Vehicle.bike);
    expect(Vehicle.on(LegKind.rail, Vehicle.pickup), Vehicle.train);
  });

  test('takes the paint, and at night only reds', () async {
    final blue = await _roof(Vehicle.car, VehicleColor.blue.color);
    expect(blue.b, greaterThan(blue.r));
    for (final v in Vehicle.values) {
      final red = await _roof(v, VehicleColor.blue.color, night: true);
      expect(red.r, greaterThan(red.b), reason: '${v.name} at night');
      expect(red.r, greaterThan(red.g), reason: '${v.name} at night');
    }
  });

  testWidgets('the sheet changes what you are and its colour', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    settings.batterySaver = true;
    expect(settings.vehicle, Vehicle.car);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: settings,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(onPressed: () => showVehicleSheet(context), child: const Text('Open')),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Train'), findsNothing, reason: 'a train is not driven');
    await tester.tap(find.bySemanticsLabel('Van'));
    await tester.tap(find.bySemanticsLabel('Teal'));
    await tester.pump();
    expect(settings.vehicle, Vehicle.van);
    expect(settings.vehicleColor, VehicleColor.teal);
    expect((await AppSettings.load()).vehicle, Vehicle.van);
  });
}

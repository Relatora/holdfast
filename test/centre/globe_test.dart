import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/globe/globe.dart';
import 'package:holdfast/centre/globe/globe_controller.dart';
import 'package:holdfast/centre/globe/globe_painter.dart' show sunAbove;
import 'package:holdfast/centre/globe/world_outline.dart';
import 'package:holdfast/centre/world_event.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final outline = WorldOutline.decode(ByteData.sublistView(File('assets/world/outline.bin').readAsBytesSync()));
  final now = DateTime.utc(2026, 12, 24, 12);
  final quake = WorldEvent(
    id: 'q',
    kind: WorldKind.quake,
    name: 'Here',
    lat: 10,
    lon: 20,
    level: 3,
    from: now,
    at: now,
    facts: const {'magnitude': 7},
  );

  test('the sun is where it is', () {
    final (lon, lat) = sunAbove(DateTime.utc(2026, 12, 21, 12));
    expect(lat, closeTo(-23.4, 0.3));
    expect(lon, closeTo(0, 1.5));
    expect(sunAbove(DateTime.utc(2026, 6, 21, 0)).$2, closeTo(23.4, 0.3));
    expect(sunAbove(DateTime.utc(2026, 6, 21, 0)).$1.abs(), closeTo(180, 1.5));
    expect(sunAbove(DateTime.utc(2026, 3, 20, 6)).$1, closeTo(90, 2.5));
  });

  late GlobeController controller;
  late List<WorldEvent?> selected;
  late List<LatLng> dives;

  Future<void> show(WidgetTester tester, {bool still = false}) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    controller = GlobeController(20, 10);
    selected = [];
    dives = [];
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: settings,
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(size: const Size(800, 600), disableAnimations: still),
            child: Globe(
              controller: controller,
              events: [quake],
              time: now,
              outline: outline,
              onSelect: selected.add,
              onDive: dives.add,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> run(WidgetTester tester, [double seconds = 3]) async {
    for (var i = 0; i < seconds * 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('a click chooses what is under it, or nothing', (tester) async {
    await show(tester);
    await run(tester);
    await tester.tapAt(const Offset(400, 300));
    expect(selected, [quake]);
    await tester.tapAt(const Offset(520, 380));
    expect(selected, [quake, null]);
  });

  testWidgets('it turns with the pointer, and comes to rest', (tester) async {
    await show(tester);
    await run(tester);
    await tester.fling(find.byType(Globe), const Offset(-120, 0), 900);
    final let = controller.lon;
    expect(let, greaterThan(20));
    await run(tester, 0.5);
    expect(controller.lon, greaterThan(let + 1), reason: 'it goes on turning');
    await run(tester, 5);
    expect(controller.isBusy, isFalse);
    expect(controller.held, isTrue);
  });

  testWidgets('the wheel comes closer to what is under the pointer, then hands over to the map', (tester) async {
    await show(tester);
    await run(tester);
    const at = Offset(470, 250);
    LatLng under() => controller.view(const Size(800, 600)).placeAt(at)!;
    final before = under();
    final mouse = TestPointer(1, PointerDeviceKind.mouse)..hover(at);
    for (var i = 0; i < 4; i++) {
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -100)));
      await run(tester, 0.6);
    }
    expect(controller.zoom, greaterThan(1.7));
    expect(under().latitude, closeTo(before.latitude, 1.5));
    expect(under().longitude, closeTo(before.longitude, 1.5));
    expect(dives, isEmpty);
    for (var i = 0; i < 25 && dives.isEmpty; i++) {
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -100)));
      await run(tester, 0.6);
    }
    expect(dives.single.latitude, closeTo(before.latitude, 2));
  });

  testWidgets('it flies the short way round, and unrolls', (tester) async {
    await show(tester);
    await run(tester);
    controller.flyTo(-170, -20, zoom: 2);
    await run(tester);
    expect((controller.lon, controller.lat, controller.zoom), (-170, -20, 2));
    controller.isFlat = true;
    await run(tester, 0.6);
    expect(controller.view(const Size(800, 600)).flat, inExclusiveRange(0, 1));
    await run(tester);
    expect(controller.view(const Size(800, 600)).isFlat, isTrue);
  });

  testWidgets('with motion off it is there at once and nothing runs', (tester) async {
    await show(tester, still: true);
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
    expect(controller.view(const Size(800, 600)).grown, 1);
    controller.flyTo(100, 30);
    controller.isFlat = true;
    expect((controller.lon, controller.lat), (100, 30));
    expect(controller.view(const Size(800, 600)).isFlat, isTrue);
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
  });
}

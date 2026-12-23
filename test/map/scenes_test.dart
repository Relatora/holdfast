import 'dart:ui' as ui;

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/map/scenes/crowd_layer.dart';
import 'package:holdfast/map/scenes/hazard_scene.dart';
import 'package:holdfast/map/scenes/scene_clock.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

const _here = LatLng(50, -100);

Hazard _fire(String id, {double km = 0, double hectares = 12, bool official = true}) {
  final at = const Distance().offset(_here, km * 1000, 0);
  return Hazard(
    id: id,
    type: HazardType.fire,
    severity: HazardSeverity.moderate,
    latitude: at.latitude,
    longitude: at.longitude,
    reportedBy: 'nrcan',
    reportedAt: DateTime.utc(2026, 12, 23),
    official: official,
    details: official
        ? hazardDetails(
            wildfire: FireDetails(name: 'Fire $id', hectares: hectares),
          )
        : const {},
  );
}

Future<List<int>> _pixels(HazardType type, double t, {bool night = false}) async {
  final recorder = ui.PictureRecorder();
  paintHazardScene(Canvas(recorder), const Offset(24, 24), 24, type, t, night: night);
  final image = await recorder.endRecording().toImage(48, 48);
  return (await image.toByteData())!.buffer.asUint8List();
}

void main() {
  group('every hazard', () {
    for (final type in HazardType.values) {
      test('${type.label} moves, and loops without a seam', () async {
        final start = await _pixels(type, 0);
        expect(await _pixels(type, 0.4), isNot(start));
        final end = await _pixels(type, 0.99999);
        var changed = 0;
        for (var i = 0; i < start.length; i++) {
          if ((start[i] - end[i]).abs() > 24) changed++;
        }
        expect(changed, lessThan(start.length ~/ 100), reason: 'the end of the loop joins its start');
      });

      test('${type.label} is only ever red in night vision', () async {
        final pixels = await _pixels(type, stillScene, night: true);
        for (var i = 0; i < pixels.length; i += 4) {
          expect(pixels[i + 1], lessThan(40), reason: 'green');
          expect(pixels[i + 2], lessThan(20), reason: 'blue');
        }
      });

      test('${type.label} is clear in night vision, whatever the moment', () async {
        for (final t in const [0.0, 0.2, 0.4, 0.6, 0.8]) {
          final pixels = await _pixels(type, t, night: true);
          var bright = 0;
          // Inside the rim, which is bright whatever the scene does.
          for (var y = 0; y < 48; y++) {
            for (var x = 0; x < 48; x++) {
              if ((Offset(x - 23.5, y - 23.5)).distance > 20) continue;
              if (pixels[(y * 48 + x) * 4] > 130) bright++;
            }
          }
          expect(bright, greaterThan(40), reason: 'at $t');
        }
      });
    }
  });

  group('crowds', () {
    test('official hazards that would hide each other are drawn small; one on its own never is', () {
      final crowd = [_fire('a'), _fire('b', km: 20), _fire('far', km: 900), _fire('me', official: false)];
      expect(crowdedIds(crowd, 5).keys, {'a', 'b'});
      expect(crowdedIds(crowd, fullMarkerZoom), isEmpty);
      expect(crowdedIds(crowd, 2).keys, {'a', 'b', 'far'}, reason: 'from space, 900 km is close');
    });

    test('a larger fire is a larger flame, and all shrink with the map', () {
      expect(crowdSize(_fire('a', hectares: 1), 7), 13);
      expect(crowdSize(_fire('a', hectares: 1000), 7), closeTo(20, 0.01));
      expect(crowdSize(_fire('a', hectares: 310000), 3), lessThan(14));
    });

    test('the more of them, the smaller, but never too small to make out', () {
      final ids = crowdedIds([for (var i = 0; i < 200; i++) _fire('$i', km: i / 2)], 2);
      expect(ids['0'], 200);
      expect(crowdSize(_fire('a', hectares: 1000), 2, among: 200), lessThan(8));
      expect(crowdSize(_fire('a', hectares: 1), 2, among: 200), 6);
    });

    Widget map({required bool animate, void Function(Hazard)? onTap}) => MaterialApp(
      home: FlutterMap(
        options: const MapOptions(initialCenter: _here, initialZoom: 5),
        children: [
          CrowdLayer(
            crowd: [(hazard: _fire('a'), among: 2), (hazard: _fire('b', km: 20), among: 2)],
            zoom: 5,
            animate: animate,
            onTap: onTap ?? (_) {},
          ),
        ],
      ),
    );

    testWidgets('a flame says which fire it is, and opens it', (tester) async {
      Hazard? opened;
      await tester.pumpWidget(map(animate: false, onTap: (hazard) => opened = hazard));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel(RegExp('Fire b, about 12 ha')));
      // The map waits to see whether a second tap follows.
      await tester.pump(const Duration(milliseconds: 400));
      expect(opened?.id, 'b');
    });

    testWidgets('the clock runs only while something moves', (tester) async {
      double now() => SceneClock.instance.turn(sceneLoop);
      await tester.pumpWidget(map(animate: true));
      await tester.pump();
      final before = now();
      await tester.pump(const Duration(milliseconds: 500));
      expect(now(), isNot(before));

      await tester.pumpWidget(map(animate: false));
      await tester.pump();
      final still = now();
      await tester.pump(const Duration(seconds: 1));
      expect(now(), still);
    });
  });
}

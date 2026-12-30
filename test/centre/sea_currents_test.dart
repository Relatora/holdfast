/// How the sea flows: what the picture says, where the lines go, and what is
/// said where somebody asks.
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/globe/globe_currents.dart';
import 'package:holdfast/centre/globe/globe_view.dart';
import 'package:holdfast/centre/sea_currents.dart';

/// The picture that server/sea_currents.go makes of [flow].
SeaCurrents seaOf(({double east, double north})? Function(double lon, double lat) flow) {
  const wide = 720, high = 360;
  final bytes = Uint8List(wide * high * 4);
  int byte(double v) => (128 + v.sign * math.sqrt(math.min(v.abs(), 3) / 3) * 127).round();
  for (var y = 0; y < high; y++) {
    for (var x = 0; x < wide; x++) {
      final i = (y * wide + x) * 4, f = flow(-179.875 + x / 2, -89.875 + (high - 1 - y) / 2);
      bytes[i + 3] = 255;
      if (f == null) continue;
      bytes[i] = byte(f.east);
      bytes[i + 1] = byte(f.north);
      bytes[i + 2] = 255;
    }
  }
  return SeaCurrents(wide, high, bytes);
}

void main() {
  final day = DateTime.utc(2026, 12, 29);

  test('the numbers come back out of the colours, at the right place', () {
    // Faster the further east, and north of the equator northwards.
    final sea = seaOf((lon, lat) => (east: (lon + 180) / 360 * 2, north: lat > 0 ? 0.5 : -0.5));
    for (final (lon, lat) in [(-100.0, 30.0), (0.0, -45.5), (179.9, 12.3), (-179.99, 12.3), (20.0, 89.99), (20.0, -89.99)]) {
      final flow = sea.at(lon, lat)!;
      if (lon.abs() < 179) expect(flow.east, closeTo((lon + 180) / 180, 0.03), reason: '$lon');
      expect(flow.north, closeTo(lat > 0 ? 0.5 : -0.5, 0.02));
    }
    expect(seaOf((_, _) => (east: 1, north: 0)).at(5, 5)!.towards, closeTo(90, 1));
    expect(seaOf((_, _) => (east: -1, north: -1)).at(5, 5)!.towards, closeTo(225, 1));
    expect(seaOf((_, _) => (east: 0, north: 1.0)).at(5, 5)!.knots, closeTo(1.94, 0.04));
  });

  test('reads what the server writes', () async {
    // Also checked by server/sea_currents_test.go.
    final codec = await ui.instantiateImageCodec(File('server/testdata/currents.png').readAsBytesSync());
    final sea = (await SeaCurrents.read((await codec.getNextFrame()).image))!;
    final gulf = sea.at(-70, 38)!, agulhas = sea.at(28, -34)!;
    expect(gulf.east, closeTo(1.2, 0.04));
    expect(gulf.north, closeTo(0.6, 0.03));
    expect(agulhas.east, closeTo(-0.9, 0.03));
    expect(agulhas.north, closeTo(-0.7, 0.03));
    expect(sea.at(20, 10), isNull);
    expect(sea.at(-150, 0)!.east, closeTo(0.1, 0.01));
  });

  test('across the date line it is one sea', () {
    final sea = seaOf((lon, _) => lon.abs() > 175 ? (east: 1, north: 0) : null);
    for (final lon in [179.8, 179.95, 180.0, -180.0, -179.95]) {
      expect(sea.at(lon, 0)?.east, closeTo(1, 0.02), reason: '$lon');
    }
    expect(sea.at(170, 0), isNull);
    final line = sea.lines(1.1, 150, 0).firstWhere((l) => l.points.first > 179);
    expect(line.points[line.points.length - 2], greaterThan(180), reason: 'it goes on, and not back round the world');
  });

  test('no line crosses land, and still water has none', () {
    final sea = seaOf((lon, lat) => lon > 0 && lon < 20 ? null : lon > 60 ? (east: 0.02, north: 0) : (east: 0.8, north: 0));
    final lines = [for (final west in [-30, 0, 30, 60]) ...sea.lines(2.5, west, -30)];
    expect(lines, isNotEmpty);
    for (final line in lines) {
      for (var i = 0; i < line.points.length; i += 2) {
        expect(line.points[i] > 1.5 && line.points[i] < 19 || line.points[i] > 62, isFalse, reason: '${line.points}');
      }
    }
    expect(identical(sea.lines(2.5, 0, 0), sea.lines(2.5, 0, 0)), isTrue, reason: 'worked out once');
  });

  test('what it says', () {
    final sea = seaOf((lon, lat) => lon < 0 ? null : (east: 0.7, north: 0.7));
    final says = seaStatement(sea, day, 30, 10);
    expect(says.title, '1.9 knots, going north-east');
    expect(says.detail, contains('29 Dec'));
    expect(says.detail, contains('not for navigation'));
    expect(says.detail, contains('Tides, and what the wind adds, are not in it'));
    expect(seaStatement(sea, day, -30, 10).title, 'No current known here');
    expect(seaStatement(seaOf((_, _) => (east: 0.02, north: 0)), day, 0, 0).title, 'Hardly any current');
  });

  test('a picture of another shape is not taken', () async {
    Future<ui.Image> image(int w, int h) {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(const ui.Color(0xFF000000), ui.BlendMode.src);
      return recorder.endRecording().toImage(w, h);
    }

    expect(await SeaCurrents.read(await image(40, 40)), isNull);
    expect(await SeaCurrents.read(await image(80, 40)), isNotNull);
  });

  // The sizes of a phone's globe and of a large window's.
  for (final size in const [ui.Size(400, 500), ui.Size(1100, 900)]) test('it draws on the globe, half way and on the map, moving or not, and quickly ($size)', () {
    for (final flat in [0.0, 0.5, 1.0]) {
      for (final zoom in [1.0, 3.0, 8.0]) {
        for (final moving in [true, false]) {
          SeaCurrents fresh() =>
              seaOf((lon, lat) => lat.abs() > 70 ? null : (east: math.cos(lat / 9), north: math.sin(lon / 9)));
          final view = GlobeView(size: size, lon: 170, lat: 20, zoom: zoom, flat: flat);
          final recorder = ui.PictureRecorder(), canvas = ui.Canvas(recorder);
          void draw(SeaCurrents sea) =>
              paintCurrents(canvas, sea, view, color: const ui.Color(0xFFFFFFFF), seconds: 3, moving: moving);
          // Once for the code itself, which a test compiles as it goes and the
          // app doesn't.
          draw(fresh());
          // The first has lines to work out. Moving, it leaves some for later.
          // The best of three: another program can only make it look slower.
          final watch = Stopwatch();
          var first = double.infinity;
          for (var i = 0; i < 3; i++) {
            final sea = fresh();
            watch
              ..reset()
              ..start();
            draw(sea);
            first = math.min(first, watch.elapsedMicroseconds / 1000);
          }
          if (const bool.fromEnvironment('TIMES')) print('first, flat $flat zoom $zoom moving $moving: $first ms');
          if (moving) expect(first, lessThan(33), reason: 'flat $flat zoom $zoom');
          final sea = fresh();
          void frame() => draw(sea);
          for (var i = 0; i < 30; i++) {
            frame();
          }
          watch.reset();
          for (var i = 0; i < 10; i++) {
            frame();
          }
          if (const bool.fromEnvironment('TIMES')) print('each, flat $flat zoom $zoom moving $moving: ${watch.elapsedMilliseconds / 10} ms');
          // Half of what thirty frames a second leave, on a slow machine.
          expect(watch.elapsedMilliseconds / 10, lessThan(16), reason: 'flat $flat zoom $zoom');
          recorder.endRecording().dispose();
        }
      }
    }
  });
}

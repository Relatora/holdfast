/// Draws the terrain layer over a few real places, to look at.
///
///     flutter test tool/render_relief_test.dart
///
/// Needs a connection the first time; the heights are kept in
/// build/heights. Writes one picture for each place and look.
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/map/map_palette.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/terrain/height_shelf_io.dart';
import 'package:holdfast/terrain/height_tile.dart';
import 'package:holdfast/terrain/heights.dart';
import 'package:holdfast/terrain/relief_layer.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/theme/app_theme_mode.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

const _places = {
  'whistler-13': (LatLng(50.08, -122.95), 13),
  'whistler-9': (LatLng(50.08, -122.95), 9),
  'ottawa-14': (LatLng(45.49, -75.86), 14),
  'sarnia-13': (LatLng(42.975, -82.40), 13),
  'sarnia-16': (LatLng(42.975, -82.40), 16),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Tests are kept off the network unless they ask.
  HttpOverrides.global = null;
  setUpAll(() async {
    final font = FontLoader(AppTheme.bodyFamily)
      ..addFont(File('assets/fonts/Barlow-Bold.ttf').readAsBytes().then((b) => b.buffer.asByteData()));
    await font.load();
  });

  for (final MapEntry(key: name, value: (place, zoom)) in _places.entries) {
    test(name, () async {
      final heights = Heights(
        gate: NetworkGate(),
        shelf: DeviceHeightShelf(home: () => Directory('build/heights').create(recursive: true)),
      );
      for (final mode in [AppThemeMode.light, AppThemeMode.dark, AppThemeMode.nightVision]) {
        final tiles = ReliefTiles(heights, ReliefLayer.inkFor(mode));
        final spot = tileSpot(place, zoom);
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder)..drawColor(MapPalette.of(mode).land, BlendMode.src);
        final clock = Stopwatch()..start();
        for (var dx = 0; dx < 2; dx++) {
          for (var dy = 0; dy < 2; dy++) {
            final image = await tiles.draw(zoom, spot.x.floor() + dx, spot.y.floor() + dy, () => false);
            canvas.drawImage(image, Offset(dx * 512, dy * 512), Paint());
          }
        }
        // ignore: avoid_print
        print('$name ${mode.name}: ${clock.elapsedMilliseconds ~/ 4} ms a tile');
        final png = await (await recorder.endRecording().toImage(1024, 1024)).toByteData(format: ui.ImageByteFormat.png);
        File('build/relief-$name-${mode.name}.png').writeAsBytesSync(png!.buffer.asUint8List());
      }
      // ignore: avoid_print
      print('$name is ${(await heights.at(place))?.round()} m up');
    });
  }
}

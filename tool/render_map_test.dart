/// Renders the map style to images, one per look, from a downloaded map:
/// a way to see a change to basemap_style.dart in seconds, without a device.
///
///     flutter test tool/render_map_test.dart \
///       --dart-define=MAP=regions/sarnia.pmtiles --dart-define=AT=42.975,-82.40 --dart-define=ZOOM=14
///
/// Writes one map-LOOK.png per look into build. Under tool/ so the normal test run skips it.
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/map/basemap_style.dart';
import 'package:holdfast/map/resilient_tile_provider.dart';
import 'package:holdfast/theme/app_theme_mode.dart';
import 'package:vector_tile_renderer/vector_tile_renderer.dart' as vtr;

const _map = String.fromEnvironment('MAP', defaultValue: 'regions/sarnia.pmtiles');
const _at = String.fromEnvironment('AT', defaultValue: '42.975,-82.40');
const _zoom = int.fromEnvironment('ZOOM', defaultValue: 14);
const _columns = 3, _rows = 5;

void main() {
  test('render the map in each look', () async {
    for (final (family, files) in [
      ('Barlow', ['Barlow-Medium.ttf']),
      ('Barlow Condensed', ['BarlowCondensed-SemiBold.ttf']),
    ]) {
      final loader = FontLoader(family);
      for (final f in files) {
        loader.addFont(File('assets/fonts/$f').readAsBytes().then((b) => ByteData.sublistView(b)));
      }
      await loader.load();
    }
    final archive = await PmTilesTileArchive.open(_map);
    final [lat, lon] = _at.split(',').map(double.parse).toList();
    final tiles = 1 << _zoom;
    final x0 = ((lon + 180) / 360 * tiles).floor() - _columns ~/ 2;
    final rad = lat * math.pi / 180;
    final y0 = ((1 - math.log(math.tan(rad) + 1 / math.cos(rad)) / math.pi) / 2 * tiles).floor() - _rows ~/ 2;
    // Past the archive's last zoom, part of a tile is drawn larger.
    final source = math.min(_zoom, archive.maxZoom);
    final factor = 1 << (_zoom - source);

    for (final mode in [AppThemeMode.dark, AppThemeMode.light, AppThemeMode.nightVision]) {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder)..scale(2);
      {
        final theme = basemapStyleFor(mode);
        final renderer = vtr.Renderer(theme: theme);
        final factory = vtr.TileFactory(theme, const vtr.Logger.noop());
        for (var i = 0; i < _columns * _rows; i++) {
          final x = x0 + i % _columns, y = y0 + i ~/ _columns;
          final List<int> bytes;
          try {
            bytes = await archive.tileBytes(source, x ~/ factor, y ~/ factor);
          } on MissingTileException {
            continue;
          }
          final tile = factory.create(vtr.VectorTileReader().read(Uint8List.fromList(bytes)));
          final part = ui.Offset((x % factor).toDouble(), (y % factor).toDouble()) * 256 / factor.toDouble();
          canvas
            ..save()
            ..translate((i % _columns) * 256, (i ~/ _columns) * 256)
            ..clipRect(const ui.Rect.fromLTWH(0, 0, 256, 256))
            ..scale(factor.toDouble())
            ..translate(-part.dx, -part.dy);
          renderer.render(
            canvas,
            vtr.TileSource(tileset: vtr.Tileset({basemapSource: tile})),
            clip: part & ui.Size.square(256 / factor),
            zoomScaleFactor: factor.toDouble(),
            zoom: _zoom.toDouble(),
            rotation: 0,
          );
          canvas.restore();
        }
      }
      final image = await recorder.endRecording().toImage(_columns * 512, _rows * 512);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('build/map-${mode.name}.png').writeAsBytesSync(png!.buffer.asUint8List());
    }
  });
}

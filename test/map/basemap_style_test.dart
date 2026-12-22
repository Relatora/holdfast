import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/map/basemap_style.dart';
import 'package:holdfast/map/map_palette.dart';
import 'package:holdfast/theme/app_theme_mode.dart';

void main() {
  const modes = [AppThemeMode.light, AppThemeMode.dark, AppThemeMode.nightVision];

  test('every colour of the night-vision map is a red', () {
    final layers = jsonEncode([...groundLayers(MapPalette.night), ...nameLayers(MapPalette.night)]);
    final colours = RegExp('#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})').allMatches(layers).toList();
    expect(colours, isNotEmpty);
    for (final c in colours) {
      final [red, green, blue] = [for (var i = 1; i <= 3; i++) int.parse(c[i]!, radix: 16)];
      expect(blue, 0, reason: c[0]);
      expect(green * 5, lessThanOrEqualTo(red), reason: c[0]);
    }
  });

  test('each map style has its own cache id', () {
    // Regression: the renderer caches tiles per theme id, and shared ids
    // left grey tiles on screen after switching to night vision.
    expect({for (final mode in modes) basemapStyleFor(mode).id}, hasLength(3));
  });

  test('streets, towns and water have names the renderer can read (#26)', () {
    // The renderer drops a text layer whose rule it can't evaluate, with
    // nothing but a log line: that is how the map had no names for months.
    for (final mode in modes) {
      final drawn = basemapStyleFor(mode).layers.map((l) => l.id).toSet();
      for (final layer in nameLayers(MapPalette.of(mode))) {
        expect(drawn, contains(layer['id']));
        expect((layer['layout']! as Map)['text-field'], ['get', 'name']);
      }
    }
  });

  test('only areas of water are filled, never the lines of streams', () {
    // Filling a line joins its ends: dark triangles over dry land.
    final water = groundLayers(MapPalette.dusk).firstWhere((l) => l['id'] == 'water');
    expect(water['filter'], ['==', r'$type', 'Polygon']);
    expect(basemapStyleFor(AppThemeMode.dark).layers.map((l) => l.id), contains('water'));
  });
}

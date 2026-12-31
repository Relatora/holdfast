/// Holdfast's own map style, over Protomaps tiles: quiet land, and roads graded
/// by how far they'll take you.
///
/// It is written here rather than taken from a package for two reasons. The
/// map has to sit under coloured hazard clouds and stay readable, which
/// asks for few colours. And names drawn into the map turn with it: they are a
/// layer of their own, see map_names_layer.dart.
library;

import 'package:material_ui/material_ui.dart' show Color;
import 'package:vector_tile_renderer/vector_tile_renderer.dart' as vtr;

import '../theme/app_theme_mode.dart';
import 'map_palette.dart';

/// The source name the tile provider is registered under.
const basemapSource = 'protomaps';

/// The style for a resolved mode (never [AppThemeMode.system]).
///
/// Every style has its own id. The renderer caches tiles by it, and with a
/// shared one a theme switch re-used tiles drawn in the old colours. Change
/// the number when the style changes, for the same reason.
vtr.Theme basemapStyleFor(AppThemeMode resolved) => _styles.putIfAbsent(resolved, () {
  final palette = MapPalette.of(resolved);
  return vtr.ThemeReader().read({
    'id': 'holdfast-4-${resolved.name}',
    'version': 8,
    'sources': {
      basemapSource: {'type': 'vector'},
    },
    'layers': groundLayers(palette),
  });
});

/// Reading a style is far slower than switching between ones already read.
final _styles = <AppThemeMode, vtr.Theme>{};

String _hex(Color color) => '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// A width that grows with the zoom: pairs of zoom and pixels.
List<Object> _width(List<num> stops) => [
  'interpolate',
  ['exponential', 1.6],
  ['zoom'],
  ...stops,
];

/// The road classes, least important first so the main ones lie on top.
/// `level` indexes [MapPalette.roads].
const _roadClasses = [
  (id: 'path', level: 3, filter: ['in', 'kind', 'other', 'path'], width: [14, 0, 15, 0.8, 18, 3, 20, 7]),
  (
    id: 'service',
    level: 3,
    filter: [
      'all',
      ['==', 'kind', 'minor_road'],
      ['==', 'kind_detail', 'service'],
    ],
    width: [13, 0, 14, 0.7, 18, 8],
  ),
  (
    id: 'street',
    level: 2,
    filter: [
      'all',
      ['==', 'kind', 'minor_road'],
      ['!=', 'kind_detail', 'service'],
    ],
    width: [11, 0, 12.5, 0.6, 15, 2.6, 18, 13],
  ),
  (id: 'ramp', level: 1, filter: ['has', 'is_link'], width: [12, 0, 13.5, 1.2, 18, 11]),
  (
    id: 'main',
    level: 1,
    filter: [
      'all',
      ['==', 'kind', 'major_road'],
      ['!has', 'is_link'],
    ],
    width: [6, 0, 10, 1.1, 12, 2, 15, 4.5, 18, 16],
  ),
  (
    id: 'highway',
    level: 0,
    filter: [
      'all',
      ['==', 'kind', 'highway'],
      ['!has', 'is_link'],
    ],
    width: [3, 0, 6, 1.2, 12, 2.6, 15, 6.5, 18, 20],
  ),
];

/// Land, water, woods, buildings, roads, rails and borders.
List<Map<String, Object>> groundLayers(MapPalette p) {
  Map<String, Object> fill(String id, String layer, Color color, {Object? filter, double? opacity, num? from}) => {
    'id': id,
    'type': 'fill',
    'source': basemapSource,
    'source-layer': layer,
    'filter': ?filter,
    'minzoom': ?from,
    'paint': {'fill-color': _hex(color), 'fill-opacity': ?opacity},
  };
  Map<String, Object> line(
    String id,
    String layer,
    Color color,
    Object width, {
    Object? filter,
    num? from,
    List<num>? dash,
    double? opacity,
  }) => {
    'id': id,
    'type': 'line',
    'source': basemapSource,
    'source-layer': layer,
    'filter': ?filter,
    'minzoom': ?from,
    'layout': {if (dash == null) 'line-cap': 'round', 'line-join': 'round'},
    'paint': {'line-color': _hex(color), 'line-width': width, 'line-dasharray': ?dash, 'line-opacity': ?opacity},
  };

  return [
    {
      'id': 'background',
      'type': 'background',
      'paint': {'background-color': _hex(p.water)},
    },
    fill('land', 'earth', p.land),
    fill(
      'green',
      'landuse',
      p.green,
      filter: [
        'in', 'kind', 'national_park', 'park', 'cemetery', 'protected_area', 'nature_reserve', 'forest', //
        'wood', 'golf_course', 'village_green', 'playground', 'zoo', 'grassland',
      ],
    ),
    fill('buildings', 'buildings', p.building, from: 14),
    // Only what is an area: the layer also holds streams as lines, and
    // filling a line joins its ends across dry land.
    fill('water', 'water', p.water, filter: ['==', '\$type', 'Polygon']),
    line('river', 'water', p.water, _width([9, 0, 9.5, 1, 18, 12]), filter: ['in', 'kind', 'river'], from: 9),
    line('stream', 'water', p.water, 1, filter: ['in', 'kind', 'stream'], from: 13),
    // Runways are where an airlift lands: they read as roads.
    fill('runway-area', 'landuse', p.roads[2], filter: ['in', 'kind', 'runway', 'taxiway']),
    line('runway', 'roads', p.roads[1], _width([10, 0, 12, 4, 18, 30]), filter: ['==', 'kind_detail', 'runway']),
    line('rail', 'roads', p.rail, _width([8, 0.4, 14, 1.4, 18, 4]), filter: ['==', 'kind', 'rail'], dash: [4, 2]),
    for (final road in _roadClasses)
      line('road-${road.id}', 'roads', p.roads[road.level], _width(road.width), filter: road.filter),
    line('border', 'boundaries', p.text, 1.2, dash: [4, 3], opacity: 0.45),
  ];
}

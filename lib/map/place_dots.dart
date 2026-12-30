/// Which places get a pin where there isn't room for all of them.
///
/// Downtown has a clinic, a shop or a fuel pump every few metres, and pins on
/// top of each other hide one another and the streets. Where they would, one
/// keeps its pin and the rest become dots in the colour of their kind: still
/// there, still to be pressed, and pins again a little closer in.
library;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart' show Offset;

import '../pois/poi.dart';

/// Pins closer together on the screen than this cover each other.
const _roomPixels = 34.0;

/// Those of [places] to draw as a dot at [zoom], by id.
///
/// It goes by the places alone, not by where the map is centred, so pins
/// don't turn into dots and back as it moves. A hospital goes before a shop,
/// a place with a name before one without.
Set<String> dotsAmong(Iterable<Poi> places, double zoom) {
  final order = [for (final poi in places) (poi: poi, rank: _rank(poi))]
    ..sort((a, b) => a.rank != b.rank ? a.rank - b.rank : a.poi.id.compareTo(b.poi.id));
  // The pins so far, sorted into squares, so each place is only compared
  // with those around it.
  final squares = <(int, int), List<Offset>>{};
  final dots = <String>{};
  for (final (:poi, rank: _) in order) {
    final at = const Epsg3857().latLngToOffset(LatLng(poi.latitude, poi.longitude), zoom);
    final x = at.dx ~/ _roomPixels, y = at.dy ~/ _roomPixels;
    final taken = [
      for (var i = x - 1; i <= x + 1; i++)
        for (var j = y - 1; j <= y + 1; j++) ...?squares[(i, j)],
    ].any((pin) => (pin - at).distance < _roomPixels);
    if (taken) {
      dots.add(poi.id);
    } else {
      squares.putIfAbsent((x, y), () => []).add(at);
    }
  }
  return dots;
}

int _rank(Poi poi) => switch (poi) {
  Poi(forAnimals: true) => 4,
  Poi(category: PoiCategory.medical, :final name) when _hospital.hasMatch(name) => 0,
  Poi(category: PoiCategory.shelter || PoiCategory.water || PoiCategory.airport) => 1,
  // A city has hundreds, and they are asked for by name or on their own.
  Poi(name: '') || Poi(category: PoiCategory.lodging) => 3,
  _ => 2,
};

final _hospital = RegExp(r'hospital|h[oô]pital', caseSensitive: false);

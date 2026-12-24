import 'package:latlong2/latlong.dart';

import '../map/resilient_tile_provider.dart' show TileArchive;
import '../pois/poi.dart';
import 'border_reader.dart';
import 'borders.dart';

/// Keeps the borders around the places people ask about, so a card can be
/// drawn again without reading the map again.
class BorderWatch {
  BorderWatch(this.openMap);

  /// The basemap to read, or null while there is none.
  final Future<TileArchive?> Function() openMap;

  static const _kept = 4;
  final List<({LatLng at, double reach, TileArchive map, Borders borders})> _read = [];
  TileArchive? _map;

  /// The borders within [reach] metres of [at]. None when the map can't be
  /// read: a place is then taken to be on this side, as on any other map.
  Future<Borders> around(LatLng at, double reach) async {
    try {
      final map = await openMap();
      if (!identical(map, _map)) _read.clear();
      _map = map;
      if (map == null) return Borders.none;
      if (known(at, reach) case final borders?) return borders;
      // Some more than asked for, so the next place along needs no reading.
      final wide = reach * 1.3 + 5000;
      final borders = await bordersAround(map, [at], margin: wide);
      if (identical(map, _map)) {
        _read.insert(0, (at: at, reach: wide, map: map, borders: borders));
        if (_read.length > _kept) _read.removeLast();
      }
      return borders;
    } on Exception {
      return Borders.none;
    }
  }

  /// What is already read that covers it. Not something much wider: the
  /// wider the piece of map, the coarser its lines.
  Borders? known(LatLng at, double reach) {
    for (final piece in _read) {
      final off = const Distance().distance(piece.at, at);
      if (off + reach <= piece.reach && piece.reach <= reach * 6 + 60000) return piece.borders;
    }
    return null;
  }

  /// Which of [places] are in another country than [from].
  Future<Set<Poi>> acrossFrom(LatLng from, Iterable<Poi> places) async {
    var reach = 0.0;
    for (final poi in places) {
      final away = metersBetween(from, poi);
      if (away > reach) reach = away;
    }
    final borders = await around(from, reach);
    return {
      for (final poi in places)
        if (borders.between(from, LatLng(poi.latitude, poi.longitude))) poi,
    };
  }
}

double metersBetween(LatLng from, Poi poi) => const Distance().distance(from, LatLng(poi.latitude, poi.longitude));

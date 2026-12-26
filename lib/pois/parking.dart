/// Where a car can be left.
///
/// A city has more parking lots than shops and clinics together, and they
/// matter only to whoever is about to park. So they are not in the list of
/// places: a map keeps them as bare numbers, some 20 bytes each, and one
/// becomes a [Poi] when it is asked for.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'poi.dart';

class ParkingLots {
  ParkingLots._(this._at, this._flags, this._spaces, this._names, this._prices);

  static final none = ParkingLots._(Float64List(0), Uint8List(0), Uint16List(0), const {}, const {});

  /// Reads what `tool/import_pois.py` writes: `[lat, lon, flags, spaces,
  /// name, price]` for each, without the zeros and blanks at the end.
  factory ParkingLots.fromPack(List<Object?> raw) {
    final at = Float64List(raw.length * 2);
    final flags = Uint8List(raw.length), spaces = Uint16List(raw.length);
    final names = <int, String>{}, prices = <int, String>{};
    for (final (i, item) in raw.indexed) {
      final lot = item! as List<Object?>;
      at[i * 2] = (lot[0]! as num).toDouble();
      at[i * 2 + 1] = (lot[1]! as num).toDouble();
      if (lot.length > 2) flags[i] = (lot[2]! as num).toInt();
      if (lot.length > 3) spaces[i] = math.min((lot[3]! as num).toInt(), 65535);
      if (lot.length > 4 && lot[4] != '') names[i] = lot[4]! as String;
      if (lot.length > 5) prices[i] = lot[5]! as String;
    }
    return ParkingLots._(at, flags, spaces, names, prices);
  }

  /// The bits of a lot's flags, as `tool/import_pois.py` sets them.
  static const _free = 1, _paid = 2, _customers = 4, _garage = 8, _underground = 16;

  final Float64List _at;
  final Uint8List _flags;
  final Uint16List _spaces;
  final Map<int, String> _names, _prices;

  int get length => _flags.length;

  Poi _lot(int i) {
    final lat = _at[i * 2], lon = _at[i * 2 + 1], flags = _flags[i];
    bool has(int bit) => flags & bit != 0;
    return Poi(
      // Where it is tells it from any other, in every map that has it.
      id: 'p$lat,$lon',
      category: PoiCategory.parking,
      name: _names[i] ?? '',
      latitude: lat,
      longitude: lon,
      tags: {
        'amenity': 'parking',
        if (has(_free)) 'fee': 'no' else if (has(_paid)) 'fee': 'yes',
        'charge': ?_prices[i],
        if (has(_customers)) 'access': 'customers',
        if (has(_garage)) 'parking': 'multi-storey' else if (has(_underground)) 'parking': 'underground',
        if (_spaces[i] > 0) 'capacity': '${_spaces[i]}',
      },
    );
  }

  /// Those inside a box of the map.
  Iterable<Poi> within({required double south, required double west, required double north, required double east}) sync* {
    for (var i = 0; i < length; i++) {
      final lat = _at[i * 2], lon = _at[i * 2 + 1];
      if (lat >= south && lat <= north && lon >= west && lon <= east) yield _lot(i);
    }
  }

  /// The [limit] closest to a point and no further than [meters], nearest
  /// first. [where] is only asked about those close enough to make the list.
  List<({Poi poi, double meters})> near(
    double latitude,
    double longitude, {
    int limit = 10,
    double meters = double.infinity,
    bool Function(Poi)? where,
  }) {
    // Close by first: it is rarely necessary to measure a whole province.
    for (final reach in [2000.0, 30000.0, double.infinity]) {
      final radius = math.min(reach, meters);
      final close = <({int i, double meters})>[];
      for (var i = 0; i < length; i++) {
        final lat = _at[i * 2];
        if ((lat - latitude).abs() * 111000 > radius) continue;
        final away = distanceMeters(latitude, longitude, lat, _at[i * 2 + 1]);
        if (away <= radius) close.add((i: i, meters: away));
      }
      close.sort((a, b) => a.meters.compareTo(b.meters));
      final found = <({Poi poi, double meters})>[];
      for (final (:i, meters: away) in close) {
        final lot = _lot(i);
        if (where?.call(lot) ?? true) found.add((poi: lot, meters: away));
        if (found.length == limit) return found;
      }
      if (radius == meters) return found;
    }
    return const [];
  }

  /// Those whose own name has [needle], in lower case, in it.
  Iterable<Poi> named(String needle) => [
    for (final MapEntry(key: i, value: name) in _names.entries)
      if (name.toLowerCase().contains(needle)) _lot(i),
  ];
}

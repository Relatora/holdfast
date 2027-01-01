import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../areas/square.dart';
import '../placement/address_search.dart';
import '../regions/region_files.dart';
import 'router.dart';
import 'trip_streets.dart';

/// The streets of a saved area, on this device in one file for each of its
/// squares. They are read away from the screen: a big city's take seconds.
class AreaStreets {
  const AreaStreets(this.sources);

  /// Where each square's file is, by its id.
  final Map<String, String> sources;

  /// Whether a trip can start or end at [point]. Roads run on a little past
  /// the edge of the last square, and so may you.
  bool covers(LatLng point) =>
      sources.keys.any((id) => (Square.parse(id)?.metersFrom(point) ?? double.infinity) <= Router.maxSnapMeters);

  /// The streets for a trip between [ends], or around one place.
  Future<TripStreets> between(List<LatLng> ends, {StreetLimits limits = const StreetLimits()}) =>
      compute(_join, (sources, ends, limits));

  static TripStreets _join((Map<String, String>, List<LatLng>, StreetLimits) asked) {
    final (sources, ends, limits) = asked;
    return TripStreets.join([...sources.keys], (id) => readSource(sources[id]!), ends, limits: limits);
  }

  /// Streets and crossings called [query], those closest to [near] first.
  /// [house] is what became of the number in it.
  Future<List<AddressResult>> search(
    String query, {
    required LatLng near,
    HouseNumber house = HouseNumber.unknown,
    int? most,
  }) => compute(_search, (sources, query, near, house, most));

  static List<AddressResult> _search((Map<String, String>, String, LatLng, HouseNumber, int?) asked) {
    final (sources, query, near, house, most) = asked;
    List<AddressResult> among(Iterable<String> squares) {
      final graph = streetsNamed([...squares], (id) => readSource(sources[id]!), StreetIndex.asksFor(query));
      return StreetIndex(graph).search(query, near: near, house: house, most: most);
    }

    // Going through a whole country takes seconds, at every letter. The closest
    // come first anyway: the others are looked at when those are few.
    if (sources.length > 2 * _nearby) {
      final away = {for (final id in sources.keys) id: Square.parse(id)?.metersFrom(near) ?? double.infinity};
      final closest = [...sources.keys]..sort((a, b) => away[a]!.compareTo(away[b]!));
      final found = among(closest.take(_nearby));
      if (found.length >= _enough) return found;
    }
    return among(sources.keys);
  }

  /// So many squares hold a city and what is around it.
  static const _nearby = 12, _enough = 4;
}

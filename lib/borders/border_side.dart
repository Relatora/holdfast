import 'package:latlong2/latlong.dart';

import '../pois/poi.dart';
import 'border_watch.dart';

/// The best place on your side of the border and the best one anywhere, as
/// [find] ranks them.
///
/// [find] is given a test for places to leave in. What it finds on this side
/// may be farther off than the borders read so far, so they are read again
/// until they reach it.
Future<({T here, T anywhere, bool Function(Poi) isAcross})> bothSides<T>(
  BorderWatch watch,
  LatLng from,
  T Function(bool Function(Poi)? where) find,
  Iterable<Poi> Function(T) placesIn,
) async {
  final anywhere = find(null);
  double farthest(T found) =>
      placesIn(found).fold(0.0, (most, poi) => metersBetween(from, poi) > most ? metersBetween(from, poi) : most);

  var reach = farthest(anywhere);
  while (true) {
    final borders = await watch.around(from, reach);
    bool isAcross(Poi poi) => borders.between(from, LatLng(poi.latitude, poi.longitude));
    if (borders.isEmpty || !placesIn(anywhere).any(isAcross)) {
      return (here: anywhere, anywhere: anywhere, isAcross: isAcross);
    }
    final here = find((poi) => !isAcross(poi));
    final needed = farthest(here);
    if (needed <= reach) return (here: here, anywhere: anywhere, isAcross: isAcross);
    reach = needed;
  }
}

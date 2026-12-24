import 'package:latlong2/latlong.dart';

import '../regions/region.dart';
import 'poi.dart';
import 'poi_index.dart';

/// The places of one region.
typedef PlacePack = ({Region region, PoiIndex index});

/// How far outside a region you can be for its places to count as near.
/// Inside one there is no limit: in the north of a province the nearest
/// clinic can be 200 km away, and that is worth knowing.
const nearbyMeters = 50000.0;

/// How far [at] is from [region]: zero inside it.
double metersFrom(Region region, LatLng at) => distanceMeters(
  at.latitude,
  at.longitude,
  at.latitude.clamp(region.south, region.north),
  at.longitude.clamp(region.west, region.east),
);

/// Those of [packs] that know the places around [at]. A map of another city
/// always has a "nearest" place too, a day's drive away.
List<PlacePack> packsNear(Iterable<PlacePack> packs, LatLng at) => [
  for (final pack in packs)
    if (!pack.index.isEmpty && metersFrom(pack.region, at) <= nearbyMeters) pack,
];

/// The closest places to [from] in all of [packs]: the ten nearest of
/// [categories], or the nearest of every kind when that is empty. A place in
/// two overlapping maps is listed once. [where] leaves places out.
List<PoiHit> nearestIn(
  Iterable<PlacePack> packs,
  LatLng from, {
  Set<PoiCategory> categories = const {},
  bool Function(Poi)? where,
}) {
  final found = [
    for (final pack in packs)
      ...categories.isEmpty
          ? pack.index.nearestPerCategory(from.latitude, from.longitude, where: where)
          : pack.index.nearest(from.latitude, from.longitude, categories: categories, where: where),
  ]..sort((a, b) => a.meters.compareTo(b.meters));
  final seen = <Object>{};
  return found.where((hit) => seen.add(categories.isEmpty ? hit.poi.category : hit.poi.id)).take(10).toList();
}

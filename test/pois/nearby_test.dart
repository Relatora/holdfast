import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/pois/nearby.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/pois/poi_index.dart';
import 'package:holdfast/regions/region.dart';
import 'package:latlong2/latlong.dart';

const _ottawa = LatLng(45.4215, -75.6972);

Region _region(String id, double west, double south, double east, double north) => Region(
  id: id,
  name: id,
  level: RegionLevel.city,
  west: west,
  south: south,
  east: east,
  north: north,
  approxBytes: 1,
);

Poi _poi(String id, PoiCategory category, double lat, double lon) =>
    Poi(id: id, category: category, name: id, latitude: lat, longitude: lon);

void main() {
  final sarnia = (
    region: _region('sarnia', -82.5, 42.8, -82.0, 43.1),
    index: PoiIndex([_poi('Sarnia shop', PoiCategory.grocery, 42.98, -82.35)]),
  );
  final ottawa = (
    region: _region('ottawa', -76.0, 45.2, -75.4, 45.6),
    index: PoiIndex([
      _poi('Bank St shop', PoiCategory.grocery, 45.418, -75.697),
      _poi('Far shop', PoiCategory.grocery, 45.30, -75.90),
      _poi('Clinic', PoiCategory.medical, 45.43, -75.69),
    ]),
  );
  final ontario = (
    region: _region('ontario', -95.2, 41.6, -74.3, 56.9),
    index: PoiIndex([
      _poi('Bank St shop', PoiCategory.grocery, 45.418, -75.697),
      _poi('Province water', PoiCategory.water, 45.422, -75.698),
    ]),
  );

  test('a map of another city has nothing near', () {
    expect(packsNear([sarnia], _ottawa), isEmpty);
    expect(packsNear([sarnia, ottawa], _ottawa), [ottawa]);
  });

  test('just outside a map still counts, and inside there is no limit', () {
    expect(metersFrom(ottawa.region, _ottawa), 0);
    expect(packsNear([ottawa], const LatLng(45.0, -75.7)), hasLength(1), reason: '22 km south of it');
    expect(packsNear([ottawa], const LatLng(44.6, -75.7)), isEmpty, reason: '67 km south of it');
    expect(packsNear([ontario], const LatLng(54, -90)), hasLength(1));
  });

  test('a map without places covers nothing', () {
    expect(packsNear([(region: ottawa.region, index: PoiIndex.empty)], _ottawa), isEmpty);
  });

  test('the nearest of each kind comes from whichever map has it', () {
    expect(nearestIn([ottawa, ontario], _ottawa).map((h) => h.poi.title), ['Province water', 'Bank St shop', 'Clinic']);
  });

  test('of one kind, a place in two maps is listed once', () {
    expect(nearestIn([ottawa, ontario], _ottawa, categories: {PoiCategory.grocery}).map((h) => h.poi.title), [
      'Bank St shop',
      'Far shop',
    ]);
  });
}

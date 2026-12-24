import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/home/home_deck.dart';
import 'package:holdfast/pois/nearby.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/pois/poi_index.dart';
import 'package:holdfast/regions/region.dart';
import 'package:latlong2/latlong.dart';

const _me = LatLng(42.98, -82.40);

Poi _clinic(String name, double lat, [Map<String, String> tags = const {}]) =>
    Poi(id: name, category: PoiCategory.medical, name: name, latitude: lat, longitude: -82.40, tags: tags);

void main() {
  test('tells clinics for animals by tag or, on older maps, by name', () {
    for (final name in [
      'College Park Animal Hospital',
      "Bright's Grove Animal Hosptial",
      'Lakeshore Veterinary Clinic',
      'Hôpital Vétérinaire de Gatineau',
      'Clinique des animaux',
      'Lakeshore Pet Theraplay',
      'Sarnia Vet',
    ]) {
      expect(_clinic(name, 43).forAnimals, isTrue, reason: name);
    }
    expect(_clinic('Main Street', 43, {'amenity': 'veterinary'}).forAnimals, isTrue);
    for (final name in ['McLaren Port Huron Hospital', 'Vet Center', 'PET/CT Imaging', 'Petawawa Clinic', '']) {
      expect(_clinic(name, 43).forAnimals, isFalse, reason: name);
    }
    const shop = Poi(id: 's', category: PoiCategory.bigbox, name: 'Pet Valu', latitude: 43, longitude: -82);
    expect(shop.forAnimals, isFalse, reason: 'only clinics can be mistaken for one');
  });

  final index = PoiIndex([
    _clinic('Animal Hospital', 42.981),
    _clinic('St Mary Hospitality Rooms', 42.99),
    _clinic('Far General Hospital', 43.20),
    _clinic('Near General Hospital', 43.00),
    _clinic('Rexall', 42.985),
  ]);

  test('hospital finds hospitals for people first, the closest one first', () {
    expect(index.search('hospital', near: _me).map((p) => p.name), [
      'St Mary Hospitality Rooms',
      'Near General Hospital',
      'Far General Hospital',
      'Animal Hospital',
    ]);
    expect(index.search('animal', near: _me).first.name, 'Animal Hospital');
    expect(index.search('spital').last.name, 'Animal Hospital');
    expect(index.search('hospital', limit: 1), hasLength(1));
  });

  test('finds a hospital that is not called one, on maps that say what it is', () {
    final index = PoiIndex([
      _clinic('General Hospital', 42.99, {'amenity': 'hospital'}),
      _clinic('Bluewater Health', 42.985, {'amenity': 'hospital'}),
      _clinic('Hospital Road Pharmacy', 42.981, {'amenity': 'pharmacy'}),
      _clinic('Animal Hospital', 42.98, {'amenity': 'veterinary'}),
      _clinic('Lakeshore Clinic', 42.98, {'amenity': 'clinic'}),
    ]);
    expect(index.search('Hospital', near: _me).map((p) => p.name), [
      'Bluewater Health',
      'General Hospital',
      'Hospital Road Pharmacy',
      'Animal Hospital',
    ]);
    final hospital = index.search('hosp', near: _me).first;
    expect((hospital.name, hospital.kind, hospital.shortKind), ('Bluewater Health', 'Hospital', 'Hospital'));
    expect(index.search('vet').single.name, 'Animal Hospital');
    final names = index.search('ho').map((p) => p.name);
    expect(names, isNot(contains('Bluewater Health')), reason: 'two letters are not a kind of place yet');
  });

  test('a vet next door is never the nearest medical help, and is still listed', () {
    final here = (
      region: const Region(
        id: 'r', name: 'r', level: RegionLevel.city, west: -83, south: 42, east: -82, north: 44, approxBytes: 1,
      ),
      index: index,
    );
    expect(nearestIn([here], _me).single.poi.name, 'Rexall');
    expect(index.nearestPerCategory(_me.latitude, _me.longitude, where: (_) => true).single.poi.name, 'Rexall');
    final medical = nearestIn([here], _me, categories: {PoiCategory.medical});
    expect(medical.map((h) => h.poi.name).first, 'Rexall');
    expect(medical.map((h) => h.poi.name).last, 'Animal Hospital');
    expect(medical.last.poi.kind, contains('animals'));
    expect(wayOutFrom(_me, index.pois, const [], now: DateTime.utc(2026, 12, 24))?.name, 'Rexall');
  });
}

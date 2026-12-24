import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/pois/poi_index.dart';

/// As tool/import_pois.py writes them, without the blanks at the end.
final _index = PoiIndex.fromPack({
  'pois': [
    {'id': 'n1', 'cat': 'fuel', 'name': 'Pump', 'lat': 45.0, 'lon': -75.0},
  ],
  'parking': [
    [45.001, -75.0],
    [45.002, -75.0, 1, 45],
    [45.003, -75.0, 14, 0, 'Harbour Garage'],
    [46.0, -75.0, 18],
  ],
});

void main() {
  test('what the map knows of a lot is said in words', () {
    final lots = [for (final hit in _index.parking.near(45, -75)) hit.poi];
    expect(lots.map((p) => p.title), ['Parking lot', 'Parking lot', 'Harbour Garage', 'Underground parking']);
    expect(lots.map((p) => p.parkingFacts), [null, 'Free, 45 spaces', 'Paid, customers only', 'Paid']);
    expect(lots[2].kind, 'Parking garage');
    // A starred one is saved on its own.
    expect(Poi.fromJson(lots[1].toJson())!.parkingFacts, 'Free, 45 spaces');
  });

  test('it shows only when it is asked for', () {
    expect(_index.nearest(45, -75).map((h) => h.poi.title), ['Pump']);
    expect(_index.nearestPerCategory(45, -75).map((h) => h.poi.title), ['Pump']);
    expect(_index.nearest(45, -75, categories: {PoiCategory.parking}, limit: 2), hasLength(2));
    expect(_index.nearest(45, -75, categories: {PoiCategory.parking, PoiCategory.fuel}).first.poi.title, 'Pump');
    expect(_index.search('parking').where((p) => p.category == PoiCategory.parking), isEmpty, reason: 'near where?');
    expect(_index.search('harbour').single.title, 'Harbour Garage');
  });

  test('near keeps to the distance, the number and what is asked', () {
    expect(_index.parking.near(45, -75, meters: 250), hasLength(2));
    expect(_index.parking.near(45, -75, limit: 1).single.meters, closeTo(111, 2));
    final paid = _index.parking.near(45, -75, limit: 1, where: (p) => p.tags['fee'] == 'yes');
    expect(paid.single.poi.name, 'Harbour Garage');
    expect(_index.parking.within(south: 45, west: -76, north: 45.0025, east: -74), hasLength(2));
  });

  test('a map from before knows it doesn\'t know', () {
    expect(_index.knowsParking, isTrue);
    expect(PoiIndex.fromPack({'pois': const []}).knowsParking, isFalse);
    expect(PoiIndex.empty.parking.near(45, -75), isEmpty);
  });
}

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
  test('what parking costs is shown as it was written, only tidier', () {
    String? short(String text) => ParkingPrice(text).short;
    // All of these are on the map, in Ontario, Michigan or Tokyo.
    expect(short('4 CAD/hour'), '4 CAD/hour');
    expect(short(r'$4CAD/hour'), '4 CAD/hour');
    expect(short('1.50 CAD/Hour'), '1.50 CAD/hour');
    expect(short('1.75 CAD/30 minutes'), '1.75 CAD/30 min');
    expect(short('4 Cad'), '4 CAD');
    expect(short(r'$3'), r'$3');
    expect(short('1.25 USD per hour'), '1.25 USD/hour');
    expect(short('300yen'), '300 yen');
    expect(short('500jpy'), '500 JPY');
    expect(short('200 JPY / 40 minutes'), '200 JPY/40 min');
    expect(short('700 JPY/24 hours'), '700 JPY/24 hours');
    expect(short('400 JPY/days'), '400 JPY/day');
    expect(short('2,50 €/hour'), '2,50 €/hour');
    // More to it than fits: the dots say so.
    expect(short(r'$2/hr;$5 max'), r'$2/hour…');
    expect(short('1.00 USD/hour;5.00 USD/day'), '1.00 USD/hour…');
    // Half of these would be a lie.
    expect(short('First 15 min free, 5.50 CAD/30 min, 12.25 CAD/day max'), isNull);
    expect(short('08:00-22:00 220 JPY/30minutes;22:00-08:00 100 JPY/1hour'), isNull);
    expect(short(r'$18 a day weekdays'), isNull);
    expect(short('昼 200円/30分(最大1700円)、夜 100円/60分'), isNull);
    expect(ParkingPrice('1.00 USD/hour;5.00 USD/day').text, '1.00 USD/hour; 5.00 USD/day');
  });

  test('a lot with a price says it instead of Paid', () {
    final index = PoiIndex.fromPack({
      'pois': <Object>[],
      'parking': [
        [47.0, -75.0, 2, 0, '', '4 CAD / 1 hour'],
        [47.001, -75.0, 2, 60, '', 'First 15 min free, 5.50 CAD/30 min'],
      ],
    });
    final lots = [for (final hit in index.parking.near(47, -75)) hit.poi];
    expect(lots.map((p) => p.name), ['', '']);
    expect(lots.map((p) => p.parkingFacts), ['Paid: 4 CAD/hour', 'Paid: First 15 min free, 5.50 CAD/30 min, 60 spaces']);
    expect(lots.map((p) => p.parkingFactsShort), ['Paid: 4 CAD/hour', 'Paid, 60 spaces']);
    expect(Poi.fromJson(lots[0].toJson())!.parkingPrice!.short, '4 CAD/hour');
  });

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
    expect(_index.knowsHotels, isFalse, reason: 'from before format 3');
    String square(int format) => '{"format":$format,"pois":[]}';
    expect(PoiIndex.fromPacks([square(3), square(3)]).knowsHotels, isTrue);
    expect(PoiIndex.fromPacks([square(3), square(2)]).knowsHotels, isFalse, reason: 'one of its squares is older');
    expect(PoiIndex.fromPack({'pois': const []}).knowsParking, isFalse);
    expect(PoiIndex.empty.parking.near(45, -75), isEmpty);
  });
}

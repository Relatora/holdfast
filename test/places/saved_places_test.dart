import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/places/saved_places.dart';
import 'package:holdfast/placement/address_finder.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const at = LatLng(43.65, -79.38);
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  test('home, work and friends are still there the next time', () {
    SavedPlaces.from(prefs)
      ..save(const SavedPlace(kind: PlaceKind.other, name: "Sam's house", at: at, address: '12 Elm St'))
      ..save(const SavedPlace(kind: PlaceKind.work, name: 'Work', at: at))
      ..save(const SavedPlace(kind: PlaceKind.home, name: 'Home', at: at));
    final again = SavedPlaces.from(prefs);
    expect(again.all.map((p) => p.name), ['Home', 'Work', "Sam's house"]);
    expect(again.others.single.address, '12 Elm St');
    expect(again.home!.at, at);
  });

  test('there is one home, and one of each name', () {
    final places = SavedPlaces.from(prefs)
      ..save(const SavedPlace(kind: PlaceKind.home, name: 'Home', at: at))
      ..save(const SavedPlace(kind: PlaceKind.home, name: 'Home', at: LatLng(1, 2)))
      ..save(const SavedPlace(kind: PlaceKind.other, name: 'Sam', at: at))
      ..save(const SavedPlace(kind: PlaceKind.other, name: 'sam', at: LatLng(3, 4)));
    expect(places.all, hasLength(2));
    expect(places.home!.at, const LatLng(1, 2));
  });

  test('a word of the name finds it', () {
    final places = SavedPlaces.from(prefs)
      ..save(const SavedPlace(kind: PlaceKind.other, name: "Sam's house", at: at))
      ..save(const SavedPlace(kind: PlaceKind.home, name: 'Home', at: at));
    expect(places.matching('sam').single.name, "Sam's house");
    expect(places.matching('hou').single.name, "Sam's house");
    expect(places.matching('ho').map((p) => p.name), ['Home', "Sam's house"]);
    expect(places.matching('am'), isEmpty);
    expect(places.matching(' '), isEmpty);
  });

  test('one that is damaged does not take the others with it', () async {
    await prefs.setStringList('savedPlaces', [
      'not json',
      '{"name": "Nowhere", "lat": 200, "lon": 0}',
      '{"kind": "of a later version", "name": "Sam", "lat": 1, "lon": 2}',
    ]);
    expect(SavedPlaces.from(prefs).all.single.name, 'Sam');
  });

  test('an address is told from a name', () {
    for (final address in ['12 Elm Street', '221b Baker St', 'Hauptstraße 5', 'rue de Rivoli 99', '1-2 Main Street']) {
      expect(AddressFinder.looksLikeAddress(address), address != '1-2 Main Street', reason: address);
    }
    for (final name in ['7-Eleven', 'pharmacy', '24', 'Pier 39', 'A1']) {
      expect(AddressFinder.looksLikeAddress(name), name == 'Pier 39', reason: name);
    }
  });
}

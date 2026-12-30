import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/pois/poi_index.dart';
import 'package:latlong2/latlong.dart';

void main() {
  test('every category id parses back to itself', () {
    for (final category in PoiCategory.values) {
      expect(PoiCategory.tryParse(category.id), category);
    }
  });

  test('airports from a supply pack become airport places', () {
    final json = {'id': 'w1', 'cat': 'airport', 'name': '', 'lat': 42.99, 'lon': -82.31};
    // People go in at the terminal where the map knows it, and a starred
    // place remembers that.
    final terminal = Poi.fromJson({...json, 'door': [42.98, -82.3]})!;
    expect(terminal.latitude, 42.99);
    expect(Poi.fromJson(terminal.toJson())!.wayIn.latitude, 42.98);
    expect(Poi.fromJson(json)!.wayIn.latitude, 42.99);
    final poi = Poi.fromJson(json);
    expect(poi?.category, PoiCategory.airport);
    // Small strips are often unnamed in OSM; they still get a readable title.
    expect(poi?.title, 'Airport & airfield');
  });

  test('a place to sleep says what it is, and is never called closed', () {
    Poi bed(String tourism, [String name = '']) => Poi.fromJson({
      'id': 'n1', 'cat': 'lodging', 'name': name, 'lat': 45.0, 'lon': -75.0,
      'tags': {'tourism': tourism, 'opening_hours': '08:00-22:00'},
    })!;
    expect([for (final t in ['hotel', 'motel', 'hostel', 'guest_house']) bed(t).title], ['Hotel', 'Motel', 'Hostel', 'Guest house']);
    expect((bed('motel', 'Lamplight').title, bed('motel', 'Lamplight').shortKind), ('Lamplight', 'Motel'));
    expect(bed('guest_house').isKind('guest h'), isTrue);
    expect(bed('hotel').isKind('motel'), isFalse);
    expect(bed('hotel').hours, isNull, reason: 'those of the desk');
  });

  test('"hos" is a hospital before it is the hostel next door', () {
    Poi at(String id, String category, double lat, Map<String, String> tags) =>
        Poi.fromJson({'id': id, 'cat': category, 'name': '', 'lat': lat, 'lon': -75.0, 'tags': tags})!;
    final index = PoiIndex([
      at('bed', 'lodging', 45.001, {'tourism': 'hostel'}),
      at('care', 'medical', 45.05, {'amenity': 'hospital'}),
    ]);
    List<String> found(String words) => [for (final poi in index.search(words, near: const LatLng(45, -75))) poi.id];
    expect(found('hos'), ['care', 'bed']);
    expect(found('hostel'), ['bed']);
  });

  test('category ids are unique, since packs store them', () {
    final ids = PoiCategory.values.map((c) => c.id).toList();
    expect(ids.toSet(), hasLength(ids.length));
  });
}

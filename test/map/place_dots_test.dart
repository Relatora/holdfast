import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/map/place_dots.dart';
import 'package:holdfast/pois/poi.dart';

Poi _poi(String id, double lon, {String? name, PoiCategory category = PoiCategory.grocery}) =>
    Poi(id: id, category: category, name: name ?? id, latitude: 45.42, longitude: lon);

void main() {
  // At zoom 14 a degree of longitude is about 11,650 pixels.
  final street = [for (var i = 0; i < 60; i++) _poi('p$i', -75.70 + i * 0.0004)];

  test('one place of a crowd keeps its pin, and every other is a dot', () {
    final dots = dotsAmong(street, 14);
    final pins = street.where((p) => !dots.contains(p.id)).toList();
    expect(pins.length, inInclusiveRange(4, 9));
    for (final a in pins) {
      for (final b in pins) {
        if (a.id != b.id) expect((a.longitude - b.longitude).abs() * 11650, greaterThan(33));
      }
    }
    expect(dotsAmong(street, 18).length, lessThan(dots.length));
  });

  test('places far enough apart all keep theirs', () {
    expect(dotsAmong([_poi('a', -75.70), _poi('b', -75.60)], 14), isEmpty);
  });

  test('who keeps a pin does not hang on the order they come in', () {
    expect(dotsAmong(street.reversed, 14), dotsAmong(street, 14));
  });

  test('a hospital goes first, a vet last', () {
    final here = [
      _poi('a', -75.70, name: 'Animal Hospital', category: PoiCategory.medical),
      _poi('b', -75.70, name: 'Corner shop'),
      _poi('c', -75.70, name: 'General Hospital', category: PoiCategory.medical),
    ];
    expect(dotsAmong(here, 14), {'a', 'b'});
    expect(dotsAmong(here.take(2), 14), {'a'});
  });
}

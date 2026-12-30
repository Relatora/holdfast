import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/placement/address_search.dart';
import 'package:holdfast/placement/business_book.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:latlong2/latlong.dart';

/// Made by the map server: `server/osm/business_test.go` says what is in it,
/// and fails when it would make another.
Uint8List get _elmford => File('test/placement/elmford.businesses.bin').readAsBytesSync();

const _near = LatLng(43, -82.001);

List<String> _found(String query, {LatLng near = _near}) => [
  for (final hit in businessesIn([_elmford], query, near: near)) hit.title,
];

Poi _poi(String name, double lat, {String amenity = 'hospital'}) => Poi(
  id: name,
  category: PoiCategory.medical,
  name: name,
  latitude: lat,
  longitude: -82.001,
  tags: {'amenity': amenity},
);

void main() {
  group('a business is found offline', () {
    test('by its name, however that is typed', () {
      for (final typed in ['Bean There', 'bean', 'BEAN THERE', 'the bean there near me', ' bean  there ']) {
        expect(_found(typed), ['Bean There'], reason: typed);
      }
      final hit = businessesIn([_elmford], 'bean there', near: _near).single;
      expect(hit.subtitle, 'Cafe · 10 Oak Street, Elmford');
      expect(hit.point.latitude, closeTo(43.001, 1e-5));
      expect(hit.source, AddressSource.business);
      expect(_found('mcdonalds'), ["McDonald's Café"]);
      expect(_found('McDonald’s cafe'), ["McDonald's Café"]);
      expect(_found('muller'), ['Müller']);
      expect(_found('mueller'), ['Müller']);
      expect(_found('ean'), isEmpty, reason: 'the middle of a word is no beginning');
    });

    test('in another alphabet, and in Latin letters', () {
      for (final typed in ['スターバックス', 'バックス', 'starbucks']) {
        expect(_found(typed), ['スターバックス'], reason: typed);
      }
    });

    test('by what sort of business it is, the closest first', () {
      expect(_found('coffee'), ['Bean There', 'スターバックス', "McDonald's Café"]);
      expect(_found('coffee shops nearby').first, 'Bean There');
      expect(_found('coffee', near: const LatLng(43.03, -82.001)).first, "McDonald's Café");
      expect(_found('pizza'), ['Roma']);
      expect(_found('restaurants'), ['Roma']);
      expect(_found('barber'), ['Müller']);
      expect(_found('hotels'), ['Hotel Astoria']);
      expect(_found('mosque'), ['Al-Noor']);
      expect(_found('church'), isEmpty, reason: 'a mosque is none');
      expect(_found('train station'), ['Elmford Central']);
      expect(_found('atm'), ['ATM'], reason: 'one is as good as another, so it needs no name');
      expect(_found('cash'), ['Bank of Elmford', 'ATM']);
    });

    test('with the street or the town it is in', () {
      expect(_found('bean there oak street'), ['Bean There']);
      expect(_found('bean elmford'), ['Bean There']);
      expect(_found('cafe 川市'), ['スターバックス']);
      expect(_found('bean high street'), isEmpty);
    });

    test('but not in place of an address or a street', () {
      expect(_found('10 Oak Street'), isEmpty);
      expect(_found('oak street'), isEmpty, reason: 'that is a street');
      expect(_found(''), isEmpty);
      expect(_found('a'), isEmpty);
    });

    test('over the date line it is close by', () {
      final hits = businessesIn([_elmford], 'coffee', near: const LatLng(43, 179.9), limit: 1);
      expect(hits, hasLength(1));
    });
  });

  test('what has just that name comes before what is in it', () {
    AddressResult at(String title, String kind, {double lat = 43.01}) =>
        AddressResult(title: title, subtitle: '', point: LatLng(lat, -82.001), source: AddressSource.business, kind: kind);
    List<String> order(String query, List<AddressResult> all) => [
      for (final p in withBusinesses(query, const [], all, near: _near)) '${p.business!.title}, ${p.business!.kind}',
    ];
    // All at one door, as they are on the map.
    expect(
      order('elm mall', [at('Elm Mall Food Court', 'food_court'), at('Elm Mall', 'toilets'), at('Elm Mall', 'mall')]),
      ['Elm Mall, mall', 'Elm Mall, toilets', 'Elm Mall Food Court, food_court'],
    );
    expect(
      order('Rideau Centre', [at('Post in Rideau Centre', 'post_office'), at('CF Rideau Centre', 'mall')]).first,
      'CF Rideau Centre, mall',
    );
    // But of a chain the closest is meant, whatever it adds to its name.
    expect(
      order('burger barn', [at('Burger Barn', 'fast_food', lat: 43.05), at('Burger Barn Express', 'fast_food')]).first,
      'Burger Barn Express, fast_food',
    );
  });

  test('what is broken or newer costs only itself', () {
    final cut = Uint8List.sublistView(_elmford, 0, 200);
    final newer = Uint8List.fromList(_elmford)..[4] = 9;
    expect(businessesIn([cut, null, newer, Uint8List(0), _elmford], 'pizza', near: _near), hasLength(1));
  });

  group('opening hours', () {
    const cafe = LatLng(43.001, -82.001);

    test('come with what a search finds', () {
      final hits = businessesIn([_elmford], 'elmford', near: _near);
      expect({for (final hit in hits) hit.title: hit.hours}, containsPair('Bank of Elmford', 'Mo-Fr 09:30-16:00'));
      expect(businessesIn([_elmford], 'bean there', near: _near).single.hours, 'Mo-Fr 08:00-17:00; Sa 09:00-13:00');
      expect(businessesIn([_elmford], 'roma', near: _near).single.hours, isNull);
    });

    test('are found by the name of a place and where it is', () {
      expect(hoursIn(_elmford, cafe, 'Bean There'), 'Mo-Fr 08:00-17:00; Sa 09:00-13:00');
      expect(hoursIn(_elmford, const LatLng(43.0013, -82.0013), 'bean there'), isNotNull, reason: 'at its door');
      expect(hoursIn(_elmford, const LatLng(43.003, -82.001), 'Bean There'), isNull, reason: 'that is the bank');
      expect(hoursIn(_elmford, cafe, 'Roma'), isNull);
      expect(hoursIn(_elmford, const LatLng(43.004, -82.001), 'Roma'), isNull, reason: 'nobody has said');
    });

    test('are missing from an older map, which works as it did', () {
      final tail = ByteData.sublistView(_elmford).getUint32(_elmford.length - 8, Endian.little) + 8;
      final older = Uint8List.sublistView(_elmford, 0, _elmford.length - tail);
      expect(businessesIn([older], 'bean there', near: _near).single.hours, isNull);
      expect(hoursIn(older, cafe, 'Bean There'), isNull);
      // Nor does half a file throw.
      expect(hoursIn(Uint8List.sublistView(_elmford, 0, 200), cafe, 'Bean There'), isNull);
      expect(hoursIn(Uint8List(0), cafe, 'Bean There'), isNull);
    });
  });

  group('one list with the places people live on', () {
    final businesses = businessesIn([_elmford], 'elmford', near: _near);

    test('goes by distance', () {
      final list = withBusinesses('elmford', [_poi('Elmford Clinic', 43.005)], businesses, near: _near);
      expect([for (final p in list) p.poi?.title ?? p.business!.title], [
        'Bank of Elmford', 'Elmford Clinic', 'Elmford Central', //
      ]);
    });

    test('a hotel, which is on both, is there once', () {
      Poi bed(String name, double lat) => Poi(id: '$lat', category: PoiCategory.lodging, name: name, latitude: lat, longitude: -82.001);
      AddressResult at(String title, double lat) => AddressResult(
        title: title, subtitle: '', point: LatLng(lat, -82.001), source: AddressSource.business, kind: 'hotel', //
      );
      final list = withBusinesses(
        'astoria',
        [bed('Hotel Astoria', 43.005)],
        [at('Hotel ASTORIA', 43.0051), at('Hotel Astoria', 43.02), at('Astoria Bar', 43.005)],
        near: _near,
      );
      expect(list.where((p) => p.poi != null), hasLength(1));
      expect([for (final p in list) if (p.business case final hit?) (hit.title, hit.point.latitude)], unorderedEquals([
        ('Hotel Astoria', 43.02), // Another one, across town.
        ('Astoria Bar', 43.005),
      ]));
    });

    test('a hospital stays above whoever has it in the name', () {
      const shop = AddressResult(
        title: 'Hospital Gift Shop',
        subtitle: '',
        point: _near,
        source: AddressSource.business,
        kind: 'gift',
      );
      final list = withBusinesses('hospital', [_poi('General', 43.2)], [shop], near: _near);
      expect([for (final p in list) p.poi?.title ?? p.business!.title], ['General', 'Hospital Gift Shop']);
    });
  });

  test('kinds are called what people call them', () {
    expect(businessLabel('restaurant/pizza;italian'), 'Restaurant, pizza');
    expect(businessLabel('fast_food'), 'Fast food');
    expect(businessLabel('place_of_worship/christian'), 'Church');
    expect(businessLabel('place_of_worship/unknown'), 'Place of worship');
    expect(businessLabel('clothes'), 'Clothes shop');
  });
}

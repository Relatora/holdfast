import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/placement/address_finder.dart';
import 'package:holdfast/placement/address_search.dart';
import 'package:holdfast/placement/typed_address.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

import '../routing/pack_builder.dart';

void main() {
  group('taking an address apart', () {
    void reads(String text, {String? number, required String street, String? plain}) {
      final address = TypedAddress(text);
      expect(address.number, number, reason: text);
      expect(address.street, street, reason: text);
      if (plain != null) expect(address.plain, plain, reason: text);
    }

    test('line breaks of every kind are spaces', () {
      for (final gap in ['\n', '\r', '\r\n', '\t', '\u2028', '\u0085', '\u00a0', '  ']) {
        expect(oneLine(' 111 Wellington St${gap}Ottawa '), '111 Wellington St Ottawa');
      }
    });

    test('postcodes and units go, house numbers stay', () {
      reads('111 Wellington St\nOttawa K1A 0A9', number: '111', street: 'Wellington St Ottawa', plain: '111 Wellington St Ottawa');
      reads('221B Baker Street, London NW1 6XE', number: '221b', street: 'Baker Street, London', plain: '221B Baker Street, London');
      reads('1600 Pennsylvania Ave NW, Washington, DC 20500-0003', number: '1600', street: 'Pennsylvania Ave NW, Washington, DC');
      reads('10557 Main Street', number: '10557', street: 'Main Street', plain: '10557 Main Street');
      reads('Unit 5, 12 Main St', number: '12', street: 'Main St');
      reads('12 Main St Apt 4b, Halifax', number: '12', street: 'Main St, Halifax');
      reads('12 Main St #7', number: '12', street: 'Main St');
    });

    test('the number may come after the street', () {
      reads('Platz der Republik 1, 11011 Berlin', number: '1', street: 'Platz der Republik, Berlin');
      reads('Hauptstraße 5a', number: '5a', street: 'Hauptstraße');
    });

    test('a unit in front of the number is set aside', () {
      reads('3-111 Wellington St, Ottawa', number: '111', street: 'Wellington St, Ottawa', plain: '111 Wellington St, Ottawa');
    });

    test('a town stuck to the street by a one-line box comes loose', () {
      expect(oneLine('111 Wellington StOttawa K1A 0A9'), '111 Wellington St Ottawa K1A 0A9');
      expect(oneLine('12 StClair Rd'), '12 StClair Rd'.replaceFirst('StC', 'St C'));
      expect(oneLine('StreetFood'), 'StreetFood', reason: 'a name, not an address');
    });

    test('words a one-line box has run together are also tried apart', () {
      expect(TypedAddress('255 Christina St NSarnia').questions.last, '255 Christina St N Sarnia');
      expect(TypedAddress('12 McDonald St').questions.first, '12 McDonald St');
      expect(TypedAddress('McDonald').questions, ['McDonald']);
    });

    test('names without a house number are left alone', () {
      reads('Main Street', street: 'Main Street');
      reads('2nd Avenue', street: '2nd Avenue');
      reads('pharmacy', street: 'pharmacy');
      expect(TypedAddress('').questions, isEmpty);
    });

    test('a whole address is recognised with its postcode', () {
      expect(AddressFinder.looksLikeAddress('111 Wellington St\nOttawa K1A 0A9'), isTrue);
      expect(AddressFinder.looksLikeAddress('Platz der Republik 1, Berlin'), isTrue);
      expect(AddressFinder.looksLikeAddress('7-Eleven'), isFalse);
      expect(AddressFinder.looksLikeAddress('pharmacy'), isFalse);
    });
  });

  group('streets of the map', () {
    RoutingGraph town() {
      final b = PackBuilder();
      final a = b.vertex(45.42, -75.70), c = b.vertex(45.42, -75.69), d = b.vertex(45.43, -75.69);
      b.edge(a, c, name: 'Wellington Street');
      b.edge(c, d, name: 'Christina Street North');
      b.edge(d, a, name: 'Broadway');
      b.edge(a, d, name: 'Hauptstraße');
      return RoutingGraph.decode(b.build());
    }

    List<String> found(String query) =>
        [for (final hit in StreetIndex(town()).streets(query, near: const LatLng(45.42, -75.70))) hit.title];

    test('a town, a postcode or a unit does not hide the street', () {
      expect(found('111 Wellington St'), ['Wellington Street']);
      expect(found('111 Wellington St\nOttawa K1A 0A9'), ['Wellington Street']);
      expect(found('Unit 3, 111 Wellington St, Ottawa, ON'), ['Wellington Street']);
      expect(found('55 Christina St N Sarnia'), ['Christina Street North']);
      expect(found('Wellington St Ottawa'), ['Wellington Street']);
      expect(found('Hauptstraße 5, 10557 Berlin'), ['Hauptstraße']);
      expect(found('111 Wellington StOttawa K1A 0A9'), ['Wellington Street']);
      expect(found('3-111 Wellington St'), ['Wellington Street']);
    });

    test('one word that is left over has to be the whole name', () {
      expect(found('50 Broadway New York'), ['Broadway']);
      expect(found('50 Broad Lane New York'), isEmpty);
      expect(found('Christina Aguilera'), isEmpty);
    });

    test('the names read from a saved area include those', () {
      final wanted = StreetIndex.asksFor('111 Wellington St\nOttawa K1A 0A9');
      expect(wanted('Wellington Street'), isTrue);
      expect(wanted('Ottawa Street'), isFalse);
      expect(StreetIndex.asksFor('main st & 2nd ave')('2nd Avenue'), isTrue);
    });
  });

  group('the online search', () {
    late List<String> asked;
    setUp(() => asked = []);

    /// Photon, knowing only what [answers] says; its real answers look so.
    Future<List<AddressResult>> search(String query, Map<String, String> answers) => PhotonClient(
      client: MockClient((request) async {
        final q = request.url.queryParameters['q'] ?? 'where am I';
        asked.add(q);
        return http.Response('{"features": [${answers[q] ?? ''}]}', 200, headers: {'content-type': 'application/json; charset=utf-8'});
      }),
    ).search(query, near: const LatLng(45.42, -75.70));

    String house(String number, String street) =>
        '{"geometry": {"coordinates": [-75.7, 45.42]}, "properties": {"type": "house", "housenumber": "$number", "street": "$street", "city": "Ottawa"}}';
    String street(String name, [String postcode = 'K1A 0A3']) =>
        '{"geometry": {"coordinates": [-75.7, 45.42]}, "properties": {"type": "street", "name": "$name", "postcode": "$postcode", "city": "Ottawa"}}';

    test('a house in the town that was typed is asked for once', () async {
      final found = await search('111 Wellington St Ottawa', {'111 Wellington St Ottawa': house('111', 'Wellington Street')});
      expect(found.single.title, '111 Wellington Street');
      expect(asked, hasLength(1));
    });

    test('a postcode that leaves only the street is left out', () async {
      final found = await search('111 Wellington St\nOttawa K1A 0A9', {
        '111 Wellington St Ottawa K1A 0A9': street('Wellington Street'),
        '111 Wellington St Ottawa': house('111', 'Wellington Street'),
      });
      expect(found.single.title, '111 Wellington Street');
      expect(asked, ['111 Wellington St Ottawa K1A 0A9', '111 Wellington St Ottawa']);
    });

    test('a number nobody has mapped leads to its street, once, and to no other house', () async {
      final found = await search('999 Wellington St Ottawa', {
        '999 Wellington St Ottawa': house('111', 'Wellington Street'),
        'Wellington St Ottawa': '${street('Wellington Street')}, ${street('Wellington Street', 'K1A 0A6')}',
      });
      expect(found.single.title, 'Wellington Street');
      expect(found.single.isStreet, isTrue);
    });

    test('without a town, the house near you beats that number far away', () async {
      const faraway =
          '{"geometry": {"coordinates": [-84.4, 34.0]}, "properties": {"type": "house", "housenumber": "111", "street": "Sandy Plains Street", "city": "Marietta"}}';
      final found = await search('111 Wellington St', {
        '111 Wellington St': faraway,
        'where am I': house('1', 'Elgin Street'),
        '111 Wellington St, Ottawa': house('111', 'Wellington Street'),
      });
      expect(found.single.title, '111 Wellington Street');
      asked.clear();
      expect(await search('111 Elm St', {'111 Elm St': faraway}), isEmpty, reason: 'better nothing than the wrong road');
    });

    test('a town that was typed is not swapped for the one you are in', () async {
      const there =
          '{"geometry": {"coordinates": [-79.4, 43.7]}, "properties": {"type": "street", "name": "Main Street", "city": "Toronto"}}';
      final found = await search('999 Main St Toronto', {
        'Main St Toronto': there,
        'where am I': house('1', 'Elgin Street'),
        '999 Main St Toronto, Ottawa': house('999', 'Main Street'),
      });
      expect(found.single.subtitle, 'Toronto');
    });

    test('a place is not held to the street it is on', () async {
      const shop =
          '{"geometry": {"coordinates": [-75.7, 45.4]}, "properties": {"type": "house", "name": "Elm Pharmacy", "housenumber": "5", "street": "Bank Street"}}';
      expect((await search('elm pharmacy', {'elm pharmacy': shop})).single.title, 'Elm Pharmacy');
    });

    test('a number in a name is not a house number that is missing', () async {
      const town = '{"geometry": {"coordinates": [-121.3, 51.6]}, "properties": {"type": "city", "name": "100 Mile House"}}';
      final found = await search('100 Mile House', {'100 Mile House': town});
      expect(found.single.title, '100 Mile House');
      expect(asked, hasLength(1));
    });

    test('short spellings and missing accents still mean the same street', () async {
      for (final (typed, number, name) in [
        ('Hauptstr. 5', '5', 'Hauptstraße'),
        ('Muhlenstrasse 10', '10', 'Mühlenstraße'),
        ('Muehlenstr. 10', '10', 'Mühlenstraße'),
        ('10 Rue Leon Blum', '10', 'Rue Léon Blum'),
        ('12 Elm St', '12A', 'Elm Street'),
        ('12b Elm St', '12', 'Elm Street'),
        ('14 Elm St', '10-14', 'Elm Street'),
        ('3-111 Wellington St', '111', 'Wellington Street'),
        ('1 Tverskaya', '1', 'Тверская улица'),
        ('5 Ermou', '5', 'Ερμού'),
        ('Тверская 1', '1', 'Tverskaya Street'),
      ]) {
        final door = await search(typed, {typed: house(number, name)});
        expect(door.map((r) => r.houseNumber), [number], reason: typed);
      }
    });

    test('the street that was typed comes first', () async {
      final found = await search('255 Christina St N', {
        '255 Christina St N': '${house('255', 'Christina Street South')}, ${house('255', 'Christina Street North')}',
      });
      expect(found.first.title, '255 Christina Street North');
    });

    test('a street with a name in another language is kept in the town that was typed', () async {
      final found = await search('16 Wetstraat Ottawa', {'16 Wetstraat Ottawa': house('16', 'Rue de la Loi')});
      expect(found.single.title, '16 Rue de la Loi');
    });

    String at(double lat, double lon, String properties) =>
        '{"geometry": {"coordinates": [$lon, $lat]}, "properties": {$properties}}';

    test('without a town, the closest three come first, nearest first', () async {
      String door(double lat, String town) =>
          at(lat, -75.70, '"type": "house", "housenumber": "12", "street": "Main Street", "city": "$town"');
      final found = await search('12 Main St', {
        '12 Main St': [door(45.9, 'Farther'), door(45.43, 'Here'), door(45.5, 'Near'), door(45.46, 'Nearer')].join(','),
      });
      expect([for (final r in found) r.town], ['Here', 'Nearer', 'Near', 'Farther']);
      expect(asked, hasLength(1), reason: 'enough, and close by');
    });

    test('one house is followed by the same street in other towns, up to three', () async {
      String road(double lat, String town) => at(lat, -75.70, '"type": "street", "name": "Elm Road", "city": "$town"');
      final found = await search('12 Elm Rd', {
        'where am I': house('1', 'Elgin Street'),
        '12 Elm Rd, Ottawa': house('12', 'Elm Road'),
        'Elm Rd': [road(47, 'C'), road(45.43, 'Ottawa'), road(46, 'A'), road(46.5, 'B')].join(','),
      });
      expect([for (final r in found) '${r.title}, ${r.town}'], ['12 Elm Road, Ottawa', 'Elm Road, A', 'Elm Road, B']);
    });

    test('the town that was typed narrows it to that town', () async {
      String door(double lat, String town) =>
          at(lat, -75.70, '"type": "house", "housenumber": "12", "street": "Main Street", "city": "$town"');
      final found = await search('12 Main St Kingston', {
        '12 Main St Kingston': [door(45.43, 'Ottawa'), door(44.2, 'Kingston')].join(','),
      });
      expect([for (final r in found) r.town], ['Kingston']);
    });

    test('streets by name come closest first too', () async {
      String road(double lat, String town) => at(lat, -75.70, '"type": "street", "name": "Elm Road", "city": "$town"');
      final found = await search('elm rd', {'elm rd': [road(47, 'Far'), road(45.43, 'Near')].join(',')});
      expect([for (final r in found) r.town], ['Near', 'Far']);
    });

    test('the one that is meant is near the top, however far it is', () async {
      String tower(double lat, String town) => at(lat, -75.70, '"name": "Iron Tower", "city": "$town"');
      final found = await search('iron tower', {
        'iron tower': [tower(10, 'Famous'), tower(46, 'B'), tower(48, 'D'), tower(45.5, 'A'), tower(47, 'C')].join(','),
      });
      expect([for (final r in found) r.town], ['A', 'B', 'Famous', 'C', 'D']);
    });

    test('names are asked for in English, houses and other alphabets as they are', () async {
      final sent = <String, String?>{};
      final photon = PhotonClient(
        client: MockClient((request) async {
          final asked = request.url.queryParameters;
          if (asked['q'] case final q?) sent.putIfAbsent(q, () => asked['lang']);
          return http.Response('{"features": []}', 200);
        }),
      );
      for (final q in ['Eiffel Tower', 'Café Zoë', 'スターバックス', '12 rue Principale']) {
        await photon.search(q, near: const LatLng(45.42, -75.70));
      }
      expect(sent['Eiffel Tower'], 'en');
      expect(sent['Café Zoë'], 'en');
      expect(sent.containsKey('スターバックス'), isTrue);
      expect(sent['スターバックス'], isNull);
      expect(sent['12 rue Principale'], isNull);
    });

    test('what was found stays when a later question fails', () async {
      var calls = 0;
      final flaky = PhotonClient(
        client: MockClient((_) async => ++calls == 1 ? http.Response('{"features": [${street('Wellington Street')}]}', 200) : http.Response('', 503)),
      );
      final found = await flaky.search('999 Wellington St K1A 0A9', near: const LatLng(45.42, -75.70));
      expect(found.single.title, 'Wellington Street');
      expect(calls, greaterThan(1));
    });

    test('other numbers of a street in another alphabet are not that house', () async {
      final found = await search('1 Tverskaya', {'1 Tverskaya': '${house('8 к1', 'Тверская улица')}, ${house('1', 'Тверская улица')}'});
      expect([for (final r in found) r.houseNumber], ['1']);
    });

    test('nothing found because a later question failed is a failure', () {
      var calls = 0;
      final flaky = PhotonClient(
        client: MockClient((_) async => ++calls == 1 ? http.Response('{"features": []}', 200) : http.Response('', 503)),
      );
      expect(flaky.search('999 Nowhere St', near: const LatLng(45.42, -75.70)), throwsA(isA<http.ClientException>()));
    });

    test('where you are goes out to about a kilometre, and the town is asked for once', () async {
      final sent = <Uri>[];
      final client = PhotonClient(client: MockClient((request) async {
        sent.add(request.url);
        return http.Response('{"features": [${request.url.path == '/reverse' ? house('1', 'Elgin Street') : ''}]}', 200);
      }));
      for (final query in ['12 Elm Rd', '14 Elm Rd']) {
        await client.search(query, near: const LatLng(45.42153, -75.69722));
      }
      expect({for (final uri in sent) (uri.queryParameters['lat'], uri.queryParameters['lon'])}, {('45.42', '-75.70')});
      expect(sent.where((uri) => uri.path == '/reverse'), hasLength(1));
    });

    test('a service that is busy is not an address that does not exist', () {
      final busy = PhotonClient(client: MockClient((_) async => http.Response('', 503)));
      expect(busy.search('111 Wellington St', near: const LatLng(45.42, -75.70)), throwsA(isA<http.ClientException>()));
    });
  });
}

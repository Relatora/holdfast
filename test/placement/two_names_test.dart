import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/placement/address_search.dart';
import 'package:holdfast/placement/letters.dart';
import 'package:holdfast/pois/poi_index.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:holdfast/routing/trip_streets.dart';
import 'package:latlong2/latlong.dart';

import '../routing/pack_builder.dart';

const _here = LatLng(30.044, 31.236);
const _tahrir = 'شارع التحرير', _nile = 'كورنيش النيل';

/// Two streets that cross, and one that has only one name.
PackBuilder _cairo({bool english = true}) {
  final b = PackBuilder();
  final middle = b.vertex(30.044, 31.236), east = b.vertex(30.044, 31.240), north = b.vertex(30.048, 31.236), west = b.vertex(30.044, 31.230);
  b
    ..edge(middle, east, name: _tahrir)
    ..edge(middle, north, name: _nile)
    ..edge(middle, west, name: 'شارع طلعت حرب');
  if (english) {
    b.english
      ..[_tahrir] = ['Tahrir Street', 'El-Tahrir St.']
      ..[_nile] = ['Nile Corniche'];
  }
  return b;
}

List<String> _streets(RoutingGraph graph, String query) => [
  for (final hit in StreetIndex(graph).search(query, near: _here)) '${hit.title}: ${hit.subtitle}',
];

void main() {
  final graph = RoutingGraph.decode(_cairo().build());

  group('streets', () {
    test('are found by either name, and say both', () {
      for (final query in ['tahrir', 'Tahrir st', 'el tahrir', 'al tahrir', _tahrir, 'التحرير', 'تحرير']) {
        expect(_streets(graph, query).single, startsWith('$_tahrir: Tahrir Street · Street'), reason: query);
      }
      expect(_streets(graph, 'حرب').single, startsWith('شارع طلعت حرب: Street'));
      expect(_streets(graph, 'talaat'), isEmpty);
    });

    test('cross each other in either language', () {
      const both = '$_tahrir & $_nile: Tahrir Street & Nile Corniche · Crossing on your map';
      expect(_streets(graph, 'tahrir & corniche').first, both);
      expect(_streets(graph, 'التحرير & النيل').first, both);
    });

    test('keep both names where squares meet', () {
      final more = _cairo()..english[_tahrir] = ['Tahrir Street', 'Liberation Street'];
      final files = {'9-1-1': _cairo().build(), '9-1-2': more.build(), '9-1-3': _cairo(english: false).build()};
      RoutingGraph named(String query) =>
          streetsNamed([...files.keys], (id) => files[id], StreetIndex.asksFor(query));
      expect(named('liberation').names, [_tahrir]);
      expect(named('tahrir').otherNames, {0: ['Tahrir Street', 'El-Tahrir St.', 'Liberation Street']});
      expect(_streets(named('corniche'), 'corniche').single, startsWith('$_nile: Nile Corniche'));
      // Written there only in Arabic, and found with that.
      expect(named(_tahrir).edgeCount, 3);
    });

    test('of an older map are read as before', () {
      final old = _cairo(english: false).build();
      expect(RoutingGraph.decode(old).otherNames, isEmpty);
      expect(_streets(RoutingGraph.decode(old), 'تحرير').single, startsWith('$_tahrir: Street'));
      expect(PackReader.englishNames(Uint8List(3)), isEmpty);
    });

    test('of a file that is cut short are refused', () {
      final whole = _cairo().build();
      final broken = Uint8List.fromList([...whole.sublist(0, 4), ...whole.sublist(whole.length - 8)]);
      expect(() => PackReader.englishNames(broken), throwsA(isA<RoutingFormatException>()));
    });
  });

  group('places', () {
    final index = PoiIndex.fromPack({
      'pois': [
        {'id': 'n1', 'cat': 'medical', 'name': 'القصر العينى', 'lat': 30.03, 'lon': 31.23, 'tags': {'amenity': 'hospital', 'name:en': 'Kasr Al Ainy'}},
        {'id': 'n2', 'cat': 'medical', 'name': 'مستشفى الجلاء', 'lat': 30.05, 'lon': 31.24, 'tags': {'amenity': 'hospital'}},
        {'id': 'n3', 'cat': 'grocery', 'name': 'Épicerie Zoé', 'lat': 30.05, 'lon': 31.24},
      ],
    });
    List<String> found(String query) => [for (final poi in index.search(query, near: _here)) poi.id];

    test('are found by either name', () {
      for (final query in ['kasr', 'Al Ainy', 'kasr el ainy', 'القصر العينى', 'القصر العيني', 'قصر', 'العيني']) {
        expect(found(query), ['n1'], reason: query);
      }
      expect(found('مستشفي'), ['n2'], reason: 'the other way to write the last letter');
      expect(found('epicerie zoe'), ['n3']);
      expect(found('hospital'), unorderedEquals(['n1', 'n2']));
    });

    test('say the English one in a list of addresses', () {
      expect(placeResults(index.pois, 'ainy', near: _here).single.subtitle, 'Kasr Al Ainy · Hospital');
    });
  });

  test('words are the same however they are taken apart', () {
    for (final (text, words) in [
      ('Main St., 2nd-floor', ['main', 'street', '2nd', 'floor']),
      ('12 El', ['12', 'el']),
      (' شارع  26 يوليو، ', ['شارع', '26', 'يوليو']),
      ('Rue de l’Église', ['rue', 'de', 'l', 'église']),
      ('東京都 新宿区-2', ['東京都', '新宿区', '2']),
      ('El Haram', ['al', 'haram']),
      ('el', ['el']),
      ('!', <String>[]),
    ]) {
      expect(normalizeWords(text), words, reason: text);
    }
  });

  test('"el", typed so far, finds both El Camino and Elm', () {
    final b = PackBuilder();
    final a = b.vertex(30.044, 31.236), c = b.vertex(30.044, 31.240), d = b.vertex(30.048, 31.236);
    b
      ..edge(a, c, name: 'El Camino Real')
      ..edge(a, d, name: 'Elm Street');
    final streets = RoutingGraph.decode(b.build());
    final places = PoiIndex.fromPack({
      'pois': [
        {'id': 'n1', 'cat': 'grocery', 'name': 'El Super', 'lat': 30.03, 'lon': 31.23},
        {'id': 'n2', 'cat': 'grocery', 'name': 'Elm Grocer', 'lat': 30.05, 'lon': 31.24},
        {'id': 'n3', 'cat': 'grocery', 'name': 'Alma', 'lat': 30.05, 'lon': 31.24},
      ],
    });
    for (final query in ['el', 'El ']) {
      expect(StreetIndex(streets).search(query, near: _here).map((hit) => hit.title), containsAll(['El Camino Real', 'Elm Street']), reason: query);
      expect(places.search(query, near: _here).map((poi) => poi.id), unorderedEquals(['n1', 'n2']), reason: query);
      expect(places.filter(query: query).map((poi) => poi.id), unorderedEquals(['n1', 'n2']), reason: query);
    }
    expect(StreetIndex(streets).search('el cam', near: _here).single.title, 'El Camino Real');
  });

  test('Arabic has one spelling for the search', () {
    expect(plainArabic('إِسْكَنْدَرِيَّة'), 'اسكندريه');
    expect(plainArabic('شارع ٢٦ يوليو'), 'شارع 26 يوليو');
    expect(plainArabic('ميدان التحرير والنيل'), 'ميدان تحرير والنيل');
    // A word that only starts like "the", and one too short to lose it.
    for (final word in ['الالفي', 'الف', 'Main Street', 'Café']) {
      expect(plainArabic(word), word);
    }
    for (final word in ['القصر العيني', 'الالفي', 'اللواء']) {
      expect(plainArabic(plainArabic(word)), plainArabic(word), reason: 'twice is the same as once');
    }
  });
}

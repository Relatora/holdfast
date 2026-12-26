import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/borders/border_watch.dart';
import 'package:holdfast/borders/borders.dart';
import 'package:holdfast/placement/address_finder.dart';
import 'package:holdfast/placement/address_search.dart';
import 'package:holdfast/placement/business_book.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/regions/region.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

import '../areas/area_fakes.dart';
import '../borders/border_tiles.dart';

/// Reads on this thread.
class _Finder extends AddressFinder {
  _Finder({required super.regions, super.client, super.borders, super.ownCountryFirst});
  @override
  Future<List<AddressResult>> readDoors(DoorQuestion ask) async => AddressFinder.doorsFor(ask);
  @override
  Future<List<AddressResult>> readBusinesses(DoorQuestion ask) async => AddressFinder.businessesFor(ask);
}

/// Two countries along a river that runs north to south at 82.4175° west: AA is
/// west of it, BB east.
const _river = -82.4175;

/// Borders drawn by hand: from longitude and latitude to longitude and latitude.
class _Lines extends BorderWatch {
  _Lines(this.lines) : super(() async => null);
  final List<double> lines;
  @override
  Future<Borders> around(LatLng at, double reach) async =>
      Borders(lines: Float64List.fromList(lines), disputed: Float64List(0));
}

final _chainAcross = [for (var i = 1; i <= 20; i++) _at('Burger Barn', 43 + i / 100, _river - 0.05)];

typedef _Place = ({String name, double lat, double lon, String? number, String? state});

_Place _at(String name, double lat, double lon, {String? number, String? state}) =>
    (name: name, lat: lat, lon: lon, number: number, state: state);

/// Photon, as far as this needs it: it has [places], and gives the closest
/// fifteen unless it puts [famous] first.
class _Photon {
  _Photon(this.places, {this.famous});
  final List<_Place> places;
  final String? famous;
  final asked = <Uri>[];
  bool knowsCountries = true, answersTwice = true;

  String _country(_Place p) => p.lon < _river ? 'AA' : 'BB';

  late final client = MockClient((request) async {
    asked.add(request.url);
    final q = request.url.queryParameters;
    final near = LatLng(double.parse(q['lat']!), double.parse(q['lon']!));
    final reverse = request.url.path == '/reverse';
    if (reverse && !knowsCountries) return http.Response('', 503);
    if (q.containsKey('countrycode') && !answersTwice) return http.Response('', 503);
    // Around you there are houses.
    final places = reverse ? [_at('Home Street', near.latitude, near.longitude, number: '1')] : this.places;
    double away(_Place p) => const Distance().distance(near, LatLng(p.lat, p.lon)) - (p.name == famous ? 1e9 : 0);
    final found = [
      for (final p in places)
        if (q['countrycode'] == null || q['countrycode'] == _country(p)) p,
    ]..sort((a, b) => away(a).compareTo(away(b)));
    return http.Response(
      jsonEncode({
        'features': [
          for (final p in found.take(15))
            {
              'geometry': {'coordinates': [p.lon, p.lat]},
              'properties': {
                'name': ?(p.number == null ? p.name : null),
                'housenumber': ?p.number,
                'street': ?(p.number == null ? null : p.name),
                'city': 'Town ${p.lat}',
                'state': ?p.state,
                'country': 'Country ${_country(p)}',
                'countrycode': _country(p),
              },
            },
        ],
      }),
      200,
    );
  });
}

void main() {
  // A hundred and fifty metres east of the river.
  const here = LatLng(43, _river + 0.0018);

  RegionStore regions({bool businesses = false}) => RegionStore(
    files: FakeFiles()
      ..addresses.addAll([if (businesses) 'elmford'])
      ..addressesIn = 'test/placement/elmford.addresses.bin'
      ..businesses.addAll([if (businesses) 'elmford'])
      ..businessesIn = 'test/placement/elmford.businesses.bin',
    client: MockClient((_) async => http.Response('', 503)),
  );

  _Finder finder(http.Client client, {bool own = true, double river = _river, bool businesses = false}) => _Finder(
    regions: regions(businesses: businesses),
    client: client,
    borders: BorderWatch(() async => BorderTiles(river)),
    ownCountryFirst: () => own,
  );

  group('online', () {
    final chain = [
      ..._chainAcross,
      _at('Burger Barn', 43.5, _river + 0.2),
      _at('Burger Barn', 43.9, _river + 0.3),
    ];
    List<double> lats(List<AddressResult> found) => [for (final r in found) r.point.latitude];

    test('your own country comes first, even when what is closest is all across the river', () async {
      final photon = _Photon(chain);
      final found = await finder(photon.client).addresses('burger barn', near: here);
      expect(lats(found), [43.5, 43.9, 43.01, 43.02, 43.03, 43.04]);
      expect([for (final r in found) r.isAcross], [false, false, true, true, true, true]);
    });

    test('unless the closest are to come first', () async {
      final photon = _Photon(chain);
      final found = await finder(photon.client, own: false).addresses('burger barn', near: here);
      expect(lats(found).take(3), [43.01, 43.02, 43.03]);
      expect(photon.asked.single.path, '/api/', reason: 'nobody has to be asked where you are');
      expect(photon.asked.single.queryParameters, isNot(contains('countrycode')));
    });

    test('from the other side it is the other way round', () async {
      final photon = _Photon(chain);
      final found = await finder(photon.client).addresses('burger barn', near: const LatLng(43, _river - 0.0025));
      expect(lats(found).take(3), [43.01, 43.02, 43.03]);
      expect(found.take(6).any((r) => r.isAcross), isFalse);
    });

    test('where you are goes out to a kilometre, and on your side of the river', () async {
      final photon = _Photon(chain);
      await finder(photon.client).addresses('burger barn', near: here);
      final reverse = photon.asked.singleWhere((u) => u.path == '/reverse').queryParameters;
      // Rounded the plain way, that is in the river or beyond it.
      expect(double.parse(reverse['lon']!), greaterThan(_river));
      expect(reverse['lon'], hasLength('-82.41'.length));
    });

    test('a country is asked for once, and one that is alone needs no second question', () async {
      final photon = _Photon([_at('Burger Barn', 43.5, _river + 0.2)]);
      final search = finder(photon.client);
      await search.addresses('burger barn', near: here);
      await search.addresses('burger', near: here);
      expect([for (final u in photon.asked) u.path]..sort(), ['/api/', '/api/', '/reverse']);
    });

    test('a list full of your own country still says that there is one across', () async {
      final photon = _Photon([
        for (var i = 1; i <= 9; i++) _at('Burger Barn', 43 + i / 10, _river + 0.2),
        _at('Burger Barn', 43, _river - 0.01),
        _at('Burger Barn', 43.001, _river - 0.01),
        _at('Burger Barn', 43.002, _river - 0.01),
      ]);
      final found = await finder(photon.client).addresses('burger barn', near: here);
      expect([for (final r in found) r.isAcross], [...List.filled(6, false), true, true]);
    });

    test('a place that everybody knows is near the top, however far', () async {
      final photon = _Photon([
        for (var i = 1; i <= 5; i++) _at('Big Tower', 43 + i / 10, _river + 0.2),
        _at('The Big Tower', 48, -120),
      ], famous: 'The Big Tower');
      final found = await finder(photon.client).addresses('big tower', near: here);
      expect(found[2].title, 'The Big Tower');
    });

    test('what is typed goes first: a town, a state, or anything after a comma', () async {
      final photon = _Photon([
        _at('Burger Barn', 43.01, _river - 0.05, state: 'Westland'),
        _at('Burger Barn', 43.5, _river + 0.2, state: 'Eastland'),
      ]);
      for (final typed in ['burger barn town 43.01', 'burger barn westland', 'burger barn, west']) {
        final found = await finder(photon.client).addresses(typed, near: here);
        expect(found.first.point.latitude, 43.01, reason: typed);
      }
    });

    test('a state that is part of the name says nothing', () async {
      final photon = _Photon([
        _at('Westland Street', 43.01, _river - 0.05, state: 'Westland'),
        _at('Westland Street', 43.5, _river + 0.2, state: 'Eastland'),
      ]);
      final found = await finder(photon.client).addresses('westland street', near: here);
      expect(found.first.point.latitude, 43.5);
    });

    test('a house in your country comes before the same one across', () async {
      final photon = _Photon([
        for (var i = 1; i <= 16; i++) _at('Elm Street', 43 + i / 1000, _river - 0.02, number: '12'),
        _at('Elm Street', 43.2, _river + 0.2, number: '12'),
      ]);
      final found = await finder(photon.client).addresses('12 Elm Street', near: here);
      expect(found.first.point.latitude, 43.2);
      expect(found.skip(1).every((r) => r.isAcross), isTrue);
    });

    test('over the bridge it is the other country at once', () async {
      final search = finder(_Photon(chain).client);
      Future<double> first(LatLng near) async => lats(await search.addresses('burger barn', near: near)).first;
      expect(await first(here), 43.5);
      expect(await first(const LatLng(43, _river - 0.0018)), 43.01);
      expect(await first(here), 43.5);
    });

    test('a second question that fails takes nothing away from the first', () async {
      final photon = _Photon([..._chainAcross, _at('Burger Barn', 43.05, _river + 0.01)])..answersTwice = false;
      final found = await finder(photon.client).addresses('burger barn', near: here);
      expect(photon.asked.where((u) => u.queryParameters.containsKey('countrycode')), hasLength(1));
      expect(lats(found).take(3), [43.05, 43.01, 43.02]);
    });

    test('when nobody can say which country this is, the closest come first', () async {
      final photon = _Photon(chain)..knowsCountries = false;
      final found = await finder(photon.client).addresses('burger barn', near: here);
      expect(lats(found).take(3), [43.01, 43.02, 43.03]);
    });
  });

  group('on the map', () {
    const map = Region(
      id: 'elmford', name: 'Elmford', level: RegionLevel.city,
      west: -83, south: 42, east: -81, north: 44, approxBytes: 1000,
    );
    final offline = MockClient((_) async => throw http.ClientException('no signal'));

    test('businesses across a border come last, with no signal at all', () async {
      // Just north of a border that runs east to west.
      const near = LatLng(43.014, -82.001);
      Future<List<String>> found({required bool own}) async => [
        for (final hit in await _Finder(
          regions: regions(businesses: true),
          client: offline,
          borders: _Lines([-170, 43.012, 170, 43.012]),
          ownCountryFirst: () => own,
        ).businesses('coffee', near: near, map: map))
          '${hit.title}${hit.isAcross ? ' (across)' : ''}',
      ];
      expect(await found(own: false), ['スターバックス', 'Bean There', "McDonald's Café"]);
      expect(await found(own: true), ["McDonald's Café", 'スターバックス (across)', 'Bean There (across)']);
    });

    test('across a river bend is still your own country', () async {
      // The border comes from the north, goes round a spit of land, and leaves
      // to the north: the straight line from you to the shop is over it twice.
      final bend = _Lines([-82.05, 44, -82.05, 42.95, -82.05, 42.95, -82.03, 42.95, -82.03, 42.95, -82.03, 44]);
      Poi shop(String name, double lon) => Poi(id: name, name: name, category: PoiCategory.medical, latitude: 43, longitude: lon);
      final beyond = shop('Beyond the bend', -82.01), spit = shop('On the spit', -82.04);
      final across = await _Finder(
        regions: regions(),
        client: offline,
        borders: bend,
        ownCountryFirst: () => true,
      ).placesAcross([beyond, spit], const LatLng(43, -82.07));
      expect(across, {spit});
    });

    test('so do the places people live on, unless the closest are to come first', () async {
      Poi clinic(String name, double lon) =>
          Poi(id: name, category: PoiCategory.medical, name: name, latitude: 43, longitude: lon);
      final close = clinic('Close', _river - 0.003), far = clinic('Far', _river + 0.3);
      final across = await finder(offline).placesAcross([close, far], here);
      expect(across, {close});
      expect([for (final p in withBusinesses('clinic', [close, far], const [], near: here, across: across)) p.poi!.name], [
        'Far', 'Close', //
      ]);
      expect(await finder(offline, own: false).placesAcross([close, far], here), isEmpty);
    });

    test('a map without borders changes nothing', () async {
      final plain = _Finder(regions: regions(businesses: true), client: offline, ownCountryFirst: () => true);
      final found = await plain.businesses('coffee', near: const LatLng(43, -82.001), map: map);
      expect(found.first.title, 'Bean There');
      expect(found.any((hit) => hit.isAcross), isFalse);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/car_places.dart';
import 'package:holdfast/favorites/favorites_store.dart';
import 'package:holdfast/placement/address_finder.dart';
import 'package:holdfast/placement/address_search.dart';
import 'package:holdfast/places/recent_places.dart';
import 'package:holdfast/places/saved_places.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/pois/poi_index.dart';
import 'package:holdfast/regions/region.dart';
import 'package:holdfast/routing/trip_stops.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// An address book with one street and one door in it.
class _Finder implements AddressFinder {
  final online_ = <String>[];
  bool fails = false;

  @override
  Future<List<AddressResult>> streets(String query, {LatLng? near, Region? map}) async => [
    if ('main street'.contains(query.toLowerCase()))
      const AddressResult(
        title: 'Main Street',
        subtitle: 'Street',
        point: LatLng(45.01, -75),
        source: AddressSource.street,
      ),
    if (query == '7 Main Street' || query == '12 Main Street' && doorHere)
      AddressResult(
        title: query,
        subtitle: 'Ottawa',
        point: const LatLng(45.0201, -75),
        source: AddressSource.door,
        houseNumber: query.split(' ').first,
        street: 'Main Street',
        town: 'Ottawa',
      ),
  ];

  @override
  Future<List<AddressResult>> businesses(String query, {LatLng? near, Region? map}) async => [
    if (query == 'coffee' || query == 'main street')
      const AddressResult(
        title: 'Main Street Coffee',
        subtitle: 'Cafe · 3 Main Street, Ottawa',
        point: LatLng(45.001, -75),
        source: AddressSource.business,
        kind: 'cafe',
      ),
  ];

  /// What is over the border.
  Set<String> across = {};

  @override
  Future<Set<Poi>> placesAcross(Iterable<Poi> places, LatLng near) async =>
      {for (final poi in places) if (across.contains(poi.name)) poi};

  /// The map knows number 12 too.
  bool doorHere = false;

  @override
  Future<List<AddressResult>> addresses(String query, {LatLng? near}) async {
    online_.add(query);
    if (fails) throw Exception('no connection');
    return [
      if (query == '12 Main Street')
        const AddressResult(
          title: '12 Main Street',
          subtitle: 'Ottawa',
          point: LatLng(45.02, -75),
          source: AddressSource.online,
          houseNumber: '12',
          street: 'Main Street',
          town: 'Ottawa',
        ),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Poi _poi(String name, PoiCategory category, double lat) =>
    Poi(id: name, name: name, category: category, latitude: lat, longitude: -75);

void main() {
  const near = LatLng(45, -75);
  late SavedPlaces saved;
  late _Finder finder;
  late CarPlaces list;
  late RecentPlaces recent;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    saved = SavedPlaces.from(await SharedPreferences.getInstance());
    recent = RecentPlaces.from(await SharedPreferences.getInstance());
    finder = _Finder();
    final favorites = await FavoritesStore.load();
    final gas = _poi('Main Gas', PoiCategory.fuel, 45.03);
    favorites.toggleStar(gas);
    list = CarPlaces(
      pois: () => PoiIndex([gas, _poi('12 Oaks Market', PoiCategory.grocery, 45.001)]),
      saved: saved,
      recent: recent,
      favorites: favorites,
      finder: finder,
    );
  });

  List<String> titles(List<CarPlace>? places) => [for (final p in places!) p.title];

  test('home and work come first, then names, then stars', () {
    saved
      ..save(const SavedPlace(kind: PlaceKind.other, name: "Sam's house", at: LatLng(45.1, -75)))
      ..save(const SavedPlace(kind: PlaceKind.work, name: 'Work', at: LatLng(45.2, -75), address: '5 King Street'));
    final places = list.shortcuts(near);
    expect(titles(places), ['Work', "Sam's house", 'Main Gas']);
    expect(places.first.detail, startsWith('5 King Street, '));
    expect(places.map((p) => p.icon), ['work', 'other', 'fuel']);
    expect(list.find(places[1].id)!.at, const LatLng(45.1, -75));
  });

  test('the search starts with where you went lately, and leaves room for home', () async {
    saved.save(const SavedPlace(kind: PlaceKind.home, name: 'Home', at: LatLng(45.1, -75)));
    recent.remember([
      const TripStop(LatLng(45.1, -75), 'Home'),
      for (var i = 6; i > 0; i--) TripStop(LatLng(45 + i / 100, -75.1), 'Trip $i'),
    ]);
    final found = (await list.search('', near: near))!;
    expect(titles(found), ['Trip 1', 'Trip 2', 'Trip 3', 'Trip 4', 'Home', 'Main Gas']);
    expect(found.first.icon, 'recent');
    expect(list.find(found.first.id)!.label, 'Trip 1');
    expect(titles(list.shortcuts(near)), ['Home', 'Main Gas'], reason: 'the page of places is as it was');
    expect(list.lately(near), hasLength(6));
  });

  test('where you went lately comes first among what matches, and once', () async {
    recent.remember([
      const TripStop(LatLng(45.0301, -75), 'Main Gas'),
      const TripStop(LatLng(45.0201, -75), '7 Main Street'),
    ]);
    final typed = (await list.search('main', near: near))!;
    expect(titles(typed).take(2), ['7 Main Street', 'Main Gas']);
    expect(titles(typed).where((t) => t == 'Main Gas'), hasLength(1));
    expect(titles(await list.search('7 Main Street', near: near)), ['7 Main Street']);
  });

  test('one is forgotten, or all, and nothing else is', () async {
    recent.remember([const TripStop(LatLng(45.3, -75), 'Museum'), const TripStop(LatLng(45.4, -75), 'Library')]);
    final [library, museum] = list.lately(near);
    list.forget(list.shortcuts(near).single.id);
    list.forget('recent:1,2');
    expect(recent.all, hasLength(2));
    list.forget(library.id);
    expect(titles(list.lately(near)), [museum.title]);
    list.forget(null);
    expect(list.lately(near), isEmpty);
    expect(titles(list.shortcuts(near)), ['Main Gas']);
  });

  test('what is being typed never leaves the phone', () async {
    for (final words in ['m', 'ma', 'mai', '12 Main Street']) {
      await list.search(words, near: near);
    }
    expect(finder.online_, isEmpty);
    await list.search('12 Main Street', near: near, finished: true);
    expect(finder.online_, ['12 Main Street']);
  });

  test('a full address comes before a shop with that number', () async {
    final found = await list.search('12 Main Street', near: near, finished: true);
    expect(titles(found).first, '12 Main Street');
    expect(list.find(found!.first.id)!.at, const LatLng(45.02, -75));
  });

  test('a house on the map is found without a connection', () async {
    finder.fails = true;
    final typing = await list.search('7 Main Street', near: near);
    expect(titles(typing).first, '7 Main Street');
    expect(typing!.first.icon, 'address');
    expect(titles(await list.search('7 Main Street', near: near, finished: true)).first, '7 Main Street');
  });

  test('a house on the map and online is one house', () async {
    finder.doorHere = true;
    final found = await list.search('12 Main Street', near: near, finished: true);
    expect(titles(found).where((t) => t == '12 Main Street'), hasLength(1));
  });

  test('a name finds places and streets', () async {
    expect(titles(await list.search('main', near: near)), ['Main Gas', 'Main Street']);
  });

  test('what is across a border goes last, and says so', () async {
    finder.across = {'Main Gas'};
    final found = await list.search('main', near: near);
    expect(titles(found), ['Main Street', 'Main Gas']);
    expect(found!.last.detail, contains('across the border'));
  });

  test('a business is found by its kind, without a connection', () async {
    finder.fails = true;
    final found = await list.search('coffee', near: near);
    expect(titles(found), ['Main Street Coffee']);
    expect(found!.single.icon, 'business');
    expect(found.single.detail, startsWith('Cafe · 3 Main Street'));
    expect(list.find(found.single.id)!.at, const LatLng(45.001, -75));
  });

  test('a street comes before the shops that are called after it', () async {
    expect(titles(await list.search('main street', near: near)), ['Main Street', 'Main Street Coffee']);
  });

  test('no connection is only said when there is nothing to show', () async {
    finder.fails = true;
    expect(titles(await list.search('main', near: near, finished: true)), ['Main Gas', 'Main Street']);
    expect(await list.search('12 Nowhere Road', near: near, finished: true), isNull);
  });

  test('a place found becomes home', () async {
    final found = await list.search('12 Main Street', near: near, finished: true);
    expect(list.saveAs(PlaceKind.home, found!.first.id), isTrue);
    expect(saved.home!.address, '12 Main Street');
    expect(list.saveAs(PlaceKind.home, 'gone'), isFalse);
  });
}

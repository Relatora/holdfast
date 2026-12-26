import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/places/place_finder.dart';
import 'package:holdfast/places/saved_places.dart';
import 'package:holdfast/placement/address_finder.dart';
import 'package:holdfast/placement/address_search.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/pois/poi_index.dart';
import 'package:holdfast/regions/region.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/routing/trip_stops.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../areas/area_fakes.dart';
import '../photo.dart';

/// Reads at once: a test of the screen can't wait for another thread.
class _Finder extends AddressFinder {
  _Finder({required super.regions, super.network, super.client});

  /// The streets of the map, whatever is asked; null for the real ones.
  static List<AddressResult>? known;

  @override
  Future<List<AddressResult>> streets(String query, {required LatLng near, required Region? map}) async =>
      known ?? await super.streets(query, near: near, map: map);
  /// The places over a border.
  static Set<String> over = {};

  @override
  Future<Set<Poi>> placesAcross(Iterable<Poi> places, LatLng near) async =>
      {for (final poi in places) if (over.contains(poi.name)) poi};
  @override
  Future<List<AddressResult>> readDoors(DoorQuestion ask) async => AddressFinder.doorsFor(ask);
  @override
  Future<List<AddressResult>> readBusinesses(DoorQuestion ask) async => AddressFinder.businessesFor(ask);
}

void main() {
  const near = LatLng(43.65, -79.38);
  late SavedPlaces places;
  late NetworkGate network;
  late List<Uri> asked;
  TripStop? picked;

  /// What the online search answers, and how.
  const elm12 =
      '{"features": [{"geometry": {"coordinates": [-79.35, 43.68]}, '
      '"properties": {"housenumber": "12", "street": "Elm Street", "city": "Toronto"}}]}';
  var answer = elm12;
  var status = 200;
  var from = SearchFrom.you;

  /// A map with house numbers: those of `address_book_test.dart`.
  const elmford = Region(
    id: 'elmford', name: 'Elmford', level: RegionLevel.city,
    west: -83, south: 42, east: -81, north: 44, approxBytes: 1000,
  );
  Region? map;
  LatLng here = near;

  /// The one question it has an answer to; null for all of them.
  String? only;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    places = SavedPlaces.from(await SharedPreferences.getInstance())
      ..save(const SavedPlace(kind: PlaceKind.home, name: 'Home', at: LatLng(43.6, -79.4), address: '1 Oak Ave'))
      ..save(const SavedPlace(kind: PlaceKind.other, name: "Sam's house", at: LatLng(43.7, -79.3)));
    network = NetworkGate(online: true);
    asked = [];
    picked = null;
    answer = elm12;
    status = 200;
    from = SearchFrom.you;
    only = null;
    map = null;
    here = near;
  });

  Future<void> open(WidgetTester tester) async {
    final finder = _Finder(
      regions: RegionStore(
        files: FakeFiles()
          ..addresses.add('elmford')
          ..addressesIn = 'test/placement/elmford.addresses.bin'
          ..businesses.add('elmford')
          ..businessesIn = 'test/placement/elmford.businesses.bin',
        client: MockClient((_) async => http.Response('', 503)),
      ),
      network: network,
      client: MockClient((request) async {
        asked.add(request.url);
        final known = only == null || request.url.queryParameters['q'] == only;
        return http.Response(known ? answer : '{"features": []}', status);
      }),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<SavedPlaces?>.value(
        value: places,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => picked = await PlaceFinderScreen.open(
                context,
                title: 'Add a stop',
                ground: SearchGround(finder: finder, near: here, map: map, from: from),
                index: PoiIndex(const [
                  Poi(id: 'p', category: PoiCategory.medical, name: 'Elm Pharmacy', latitude: 43.651, longitude: -79.38),
                ]),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('saved places are a tap away', (tester) async {
    await open(tester);
    expect(find.text('Work'), findsNothing, reason: 'not set, and this is not the place to set it');
    await tester.tap(find.text("Sam's house"));
    await tester.pumpAndSettle();
    expect(picked, const TripStop(LatLng(43.7, -79.3), "Sam's house"));
  });

  testWidgets('typing finds places on the map, and nothing is sent before it is asked for', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), 'elm');
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Elm Pharmacy'), findsOneWidget);
    expect(asked, isEmpty);
    await tester.tap(find.text('Search online'));
    await tester.pumpAndSettle();
    expect(asked, hasLength(1));
    await tester.tap(find.text('12 Elm Street'));
    await tester.pumpAndSettle();
    expect(picked!.at, const LatLng(43.68, -79.35));
    expect(picked!.label, '12 Elm Street');
  });

  testWidgets('a whole address is looked up by itself, once', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), '12 elm street toronto');
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(asked, hasLength(1));
    expect(find.text('12 Elm Street'), findsOneWidget);
    expect(find.text('4.1 km'), findsOneWidget, reason: 'how far it is from you');
    expect(find.textContaining('distances are from'), findsNothing);
  });

  testWidgets('without a position it says what distances are from', (tester) async {
    from = SearchFrom.home;
    await open(tester);
    await tester.enterText(find.byType(TextField), '12 elm street toronto');
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(find.textContaining('distances are from home'), findsOneWidget);
  });

  testWidgets('an address pasted on two lines is found', (tester) async {
    // The box runs the two lines together, and nobody knows a "StreetToronto".
    only = '12 Elm Street Toronto';
    await open(tester);
    await tester.enterText(find.byType(TextField), '12 Elm Street\nToronto M5H 2N2');
    await tester.pumpAndSettle(const Duration(seconds: 2));
    await tester.tap(find.text('12 Elm Street'));
    await tester.pumpAndSettle();
    expect(picked!.label, '12 Elm Street');
  });

  testWidgets('a number that is not mapped offers the street, and says so', (tester) async {
    answer =
        '{"features": [{"geometry": {"coordinates": [-79.35, 43.68]}, '
        '"properties": {"type": "street", "name": "Elm Street", "city": "Toronto"}}]}';
    await open(tester);
    await tester.enterText(find.byType(TextField), '999 elm street');
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(find.text('Elm Street'), findsOneWidget);
    expect(find.text('Number 999 isn’t on the open map'), findsOneWidget);
    expect(find.text('Nothing found online'), findsNothing);
  });

  testWidgets('a search that is down says so, and can be tried again', (tester) async {
    status = 503;
    await open(tester);
    await tester.enterText(find.byType(TextField), '12 elm street');
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(find.text('Nothing found online'), findsNothing);
    status = 200;
    await tester.tap(find.text('The search online failed'));
    await tester.pumpAndSettle();
    expect(find.text('12 Elm Street'), findsOneWidget);
  });

  Future<void> type(WidgetTester tester, String address) async {
    await tester.enterText(find.byType(TextField), address);
    // It waits for a pause in the typing, but isn't online yet.
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  for (final (name, size, letters) in [
    ('phone', const Size(400, 860), 1.0),
    ('small', const Size(360, 640), 1.3),
    ('wide', const Size(1280, 760), 1.0),
  ]) {
    testWidgets('offline, a house on the map is found by its number ($name)', (tester) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = letters;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await ownLetters(tester);
      network.online = false;
      map = elmford;
      here = const LatLng(43, -82);
      await open(tester);
      await type(tester, '151 Long Road');
      expect(asked, isEmpty);
      expect(find.text('Elmford · about here'), findsOneWidget);
      await photo(tester, 'door-estimate-$name');
      await type(tester, '10 oak st');
      expect(find.textContaining('needs a connection'), findsNothing);
      await photo(tester, 'door-$name');
      await tester.tap(find.text('10 Oak Street'));
      await tester.pumpAndSettle();
      expect(picked!.label, '10 Oak Street');
      expect(picked!.at.latitude, closeTo(43.001, 1e-5));
    });
  }

  for (final (name, size, letters) in [
    ('phone', const Size(400, 860), 1.0),
    ('small', const Size(360, 640), 1.3),
    ('wide', const Size(1280, 760), 1.0),
  ]) {
    testWidgets('offline, a business is found by its name or its kind ($name)', (tester) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = letters;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await ownLetters(tester);
      network.online = false;
      map = elmford;
      here = const LatLng(43, -82);
      await open(tester);
      await photo(tester, 'finder-$name');
      await type(tester, 'coffee');
      expect(find.text('Bean There'), findsOneWidget);
      expect(find.textContaining('Cafe · 10 Oak Street, Elmford'), findsOneWidget);
      await photo(tester, 'business-kind-$name');
      await type(tester, 'elm');
      // The bank, a pharmacy from the places list, the station and the park.
      expect(find.text('Elm Pharmacy'), findsOneWidget);
      expect(find.text('Elm Park'), findsOneWidget);
      await photo(tester, 'business-name-$name');
      await type(tester, 'bean there');
      await tester.tap(find.text('Bean There'));
      await tester.pumpAndSettle();
      expect(picked!.label, 'Bean There');
      expect(picked!.at.latitude, closeTo(43.001, 1e-5));
      expect(asked, isEmpty, reason: 'nothing of it leaves the phone');
    });
  }

  testWidgets('a map from before there were businesses says how to get them', (tester) async {
    map = const Region(
      id: 'older', name: 'Older', level: RegionLevel.city,
      west: -83, south: 42, east: -81, north: 44, approxBytes: 1000,
    );
    here = const LatLng(43, -82);
    only = 'nothing';
    await open(tester);
    await type(tester, 'coffee');
    expect(find.textContaining('Update it under My maps'), findsOneWidget);
    expect(find.text('Search online'), findsOneWidget);
    // Not when something else was meant, and found.
    await type(tester, 'elm');
    expect(find.textContaining('Update it under My maps'), findsNothing);
    // A street with the name of a shopping centre isn't the shopping centre.
    _Finder.known = const [
      AddressResult(title: 'Oak Mall Road', subtitle: 'Street on your map', point: LatLng(43, -82), source: AddressSource.street),
    ];
    addTearDown(() => _Finder.known = null);
    await ownLetters(tester);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.view.devicePixelRatio = 1;
    for (final (name, size, letters) in [
      ('phone', const Size(400, 860), 1.0),
      ('small', const Size(360, 640), 1.3),
      ('wide', const Size(1280, 760), 1.0),
    ]) {
      tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = letters;
      await type(tester, 'oak mall');
      expect(find.text('Oak Mall Road'), findsOneWidget);
      expect(find.textContaining('Update it under My maps'), findsOneWidget);
      await photo(tester, 'no-businesses-$name');
    }
    await type(tester, 'oak mall road');
    expect(find.textContaining('Update it under My maps'), findsNothing);
  });

  for (final (name, size, letters) in [
    ('phone', const Size(400, 860), 1.0),
    ('small', const Size(360, 640), 1.3),
    ('wide', const Size(1280, 760), 1.0),
  ]) {
    testWidgets('one across the border goes under those found online on this side ($name)', (tester) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = letters;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await ownLetters(tester);
      _Finder.over = {'Elm Pharmacy'};
      addTearDown(() => _Finder.over = {});
      answer =
          '{"features": [{"geometry": {"coordinates": [-79.2, 43.9]}, '
          '"properties": {"type": "house", "name": "Elm Pharmacy North", "city": "Farville", "country": "Canada"}}]}';
      await open(tester);
      await type(tester, 'elm pharm');
      expect(asked, isEmpty);
      // The map has one, but not one to go to.
      await tester.pump(const Duration(milliseconds: 400));
      await photo(tester, 'across-asking-$name');
      await tester.pumpAndSettle(const Duration(seconds: 2));
      expect(asked, hasLength(1));
      final here = tester.getTopLeft(find.text('Elm Pharmacy North')).dy, across = tester.getTopLeft(find.text('Elm Pharmacy')).dy;
      expect(here, lessThan(across));
      expect(find.textContaining('across the border'), findsOneWidget);
      await photo(tester, 'across-found-$name');
      status = 503;
      await type(tester, 'elm pharma');
      await tester.pumpAndSettle(const Duration(seconds: 2));
      expect(find.text('The search online failed'), findsOneWidget);
      await photo(tester, 'across-failed-$name');
      status = 200;
      answer = '{"features": []}';
      await type(tester, 'zzzz');
      await tester.pumpAndSettle(const Duration(seconds: 2));
      expect(find.text('Nothing found online'), findsOneWidget);
      await photo(tester, 'across-nothing-$name');
    });
  }

  testWidgets('what the map does not have is looked for online by itself, once', (tester) async {
    answer =
        '{"features": [{"geometry": {"coordinates": [-81.2, 42.9]}, '
        '"properties": {"type": "house", "name": "Burger Barn", "city": "Farville", "country": "Canada"}}]}';
    map = elmford;
    here = const LatLng(43, -82);
    await open(tester);
    for (final typed in ['burg', 'burger', 'burger  barn']) {
      await tester.enterText(find.byType(TextField), typed);
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(asked, isEmpty, reason: 'not at every letter');
    await type(tester, 'burger  barn');
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(asked, hasLength(1));
    expect(asked.single.queryParameters['lang'], 'en');
    expect(find.text('Farville, Canada'), findsOneWidget);
    await tester.tap(find.text('Burger Barn'));
    await tester.pumpAndSettle();
    expect(picked!.at, const LatLng(42.9, -81.2));
  });

  testWidgets('and not without a connection, for two letters, or when it is here', (tester) async {
    map = elmford;
    here = const LatLng(43, -82);
    await open(tester);
    for (final typed in ['bean there', 'zq', "sam's house"]) {
      await type(tester, typed);
      await tester.pump(const Duration(seconds: 2));
    }
    network.online = false;
    await type(tester, 'burger barn');
    await tester.pump(const Duration(seconds: 2));
    expect(asked, isEmpty);
    expect(find.textContaining('needs a connection'), findsOneWidget);
  });

  testWidgets('a business that is on the map and online is there once', (tester) async {
    answer =
        '{"features": [{"geometry": {"coordinates": [-82.001, 43.0011]}, '
        '"properties": {"type": "house", "name": "Bean There", "street": "Oak Street", "city": "Elmford"}}]}';
    map = elmford;
    here = const LatLng(43, -82);
    await open(tester);
    await type(tester, 'bean there');
    await tester.tap(find.text('Search online'));
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(asked, isNotEmpty);
    expect(find.widgetWithText(ListTile, 'Bean There'), findsOneWidget);
    expect(find.text('Nothing found online'), findsNothing);
  });

  testWidgets('a house that is found on the map and online is there once', (tester) async {
    answer =
        '{"features": [{"geometry": {"coordinates": [-82.001, 43.0011]}, '
        '"properties": {"housenumber": "10", "street": "Oak Street", "city": "Elmford"}}]}';
    map = elmford;
    here = const LatLng(43, -82);
    await open(tester);
    await type(tester, '10 Oak Street, Elmford');
    expect(find.text('10 Oak Street'), findsOneWidget, reason: 'before there is an answer');
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(asked, isNotEmpty);
    expect(find.widgetWithText(ListTile, '10 Oak Street'), findsOneWidget);
  });

  testWidgets('without an answer from the internet the house on the map stays', (tester) async {
    status = 503;
    map = elmford;
    here = const LatLng(43, -82);
    await open(tester);
    await type(tester, '10 Oak Street');
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(find.widgetWithText(ListTile, '10 Oak Street'), findsOneWidget);
  });

  testWidgets('offline, saved places still work and nothing is sent', (tester) async {
    network.online = false;
    await open(tester);
    await tester.enterText(find.byType(TextField), '12 elm street');
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(asked, isEmpty);
    expect(find.text('Search online'), findsNothing);
    expect(find.textContaining('needs a connection'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'home');
    await tester.pumpAndSettle(const Duration(seconds: 2));
    await tester.tap(find.widgetWithText(ListTile, 'Home'));
    await tester.pumpAndSettle();
    expect(picked!.label, 'Home');
  });
}

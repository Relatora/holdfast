import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/places/place_finder.dart';
import 'package:holdfast/places/saved_places.dart';
import 'package:holdfast/placement/address_finder.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/pois/poi_index.dart';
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
  });

  Future<void> open(WidgetTester tester) async {
    final finder = AddressFinder(
      regions: RegionStore(files: FakeFiles(), client: MockClient((_) async => http.Response('', 503))),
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
                ground: SearchGround(finder: finder, near: near, map: null, from: from),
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
    await tester.tap(find.text('Search addresses'));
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
    expect(find.text('No address found'), findsNothing);
  });

  testWidgets('a search that is down says so, and can be tried again', (tester) async {
    status = 503;
    await open(tester);
    await tester.enterText(find.byType(TextField), '12 elm street');
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(find.text('No address found'), findsNothing);
    status = 200;
    await tester.tap(find.text('Addresses could not be looked up'));
    await tester.pumpAndSettle();
    expect(find.text('12 Elm Street'), findsOneWidget);
  });

  testWidgets('offline, saved places still work and nothing is sent', (tester) async {
    network.online = false;
    await open(tester);
    await tester.enterText(find.byType(TextField), '12 elm street');
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(asked, isEmpty);
    expect(find.text('Search addresses'), findsNothing);
    expect(find.textContaining('needs a connection'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'home');
    await tester.pumpAndSettle(const Duration(seconds: 2));
    await tester.tap(find.widgetWithText(ListTile, 'Home'));
    await tester.pumpAndSettle();
    expect(picked!.label, 'Home');
  });
}

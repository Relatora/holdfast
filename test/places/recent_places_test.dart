import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/places/place_finder.dart';
import 'package:holdfast/places/recent_list.dart';
import 'package:holdfast/places/recent_places.dart';
import 'package:holdfast/places/saved_places.dart';
import 'package:holdfast/placement/address_finder.dart';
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
  late SharedPreferences prefs;
  late RecentPlaces recent;
  late SavedPlaces saved;
  TripStop place(String name, double lat) => TripStop(LatLng(lat, -75.7), name);
  List<String> names(Iterable<TripStop> places) => [for (final p in places) p.label];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    recent = RecentPlaces.from(prefs);
    saved = SavedPlaces.from(prefs);
  });

  group('the list', () {
    test('has the end of the last trip first, then its stops, and each place once', () {
      recent
        ..remember([place('Library', 45.40)])
        ..remember([place('Fuel', 45.42), place('Museum', 45.43)])
        ..remember([place('The library', 45.4001)]);
      expect(names(recent.all), ['The library', 'Museum', 'Fuel']);
    });

    test('is still there after a restart, without what can not be read', () async {
      recent.remember([place('Müller’s “Bakery”', 45.40)]);
      await prefs.setStringList('recentPlaces', [
        'nonsense',
        '[]',
        '{"name": "Nowhere", "lat": 95, "lon": 0}',
        ...prefs.getStringList('recentPlaces')!,
      ]);
      final again = RecentPlaces.from(prefs);
      expect(again.all, recent.all);
      again.clear();
      expect(RecentPlaces.from(prefs).all, isEmpty);
    });

    test('ends somewhere, and leaves out spots without a name', () {
      for (var i = 0; i < 30; i++) {
        recent.remember([place('Shop $i', 45 + i / 100)]);
      }
      expect(recent.all, hasLength(RecentPlaces.most));
      expect(recent.all.first.label, 'Shop 29');
      recent.clear();
      for (final nothing in Nameless.all) {
        recent.remember([place(nothing, 45.5)]);
      }
      expect(recent.all, isEmpty);
    });

    test('leaves saved places to their own spot, until they are no longer saved', () {
      const sam = SavedPlace(kind: PlaceKind.other, name: 'Sam', at: LatLng(45.40, -75.7));
      saved.save(sam);
      recent.remember([place('12 Elm Street', 45.40), place('Museum', 45.43)]);
      expect(names(recent.besides(saved)), ['Museum']);
      expect(recent.matching('elm', saved: saved), isEmpty);
      saved.remove(sam);
      expect(names(recent.besides(saved)), ['Museum', '12 Elm Street']);
    });

    test('is searched by the start of any word, in any order', () {
      recent.remember([place('Main Library', 45.40), place('Café Zoë, Main Street', 45.43)]);
      expect(names(recent.matching('main')), ['Café Zoë, Main Street', 'Main Library']);
      expect(names(recent.matching('lib MAIN')), ['Main Library']);
      expect(names(recent.matching('café')), ['Café Zoë, Main Street']);
      expect(recent.matching('ibrary'), isEmpty);
      expect(recent.matching('  '), isEmpty);
    });
  });

  group('in a search', () {
    TripStop? picked;
    Future<void> open(WidgetTester tester, {bool online = true}) async {
      picked = null;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<SavedPlaces?>.value(value: saved),
            ChangeNotifierProvider<RecentPlaces?>.value(value: recent),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () async => picked = await PlaceFinderScreen.open(
                  context,
                  title: 'Add a stop',
                  ground: SearchGround(
                    finder: AddressFinder(
                      regions: RegionStore(files: FakeFiles(), client: MockClient((_) async => http.Response('', 503))),
                    ),
                    near: const LatLng(45.41, -75.7),
                    map: null,
                    online: online,
                  ),
                  index: PoiIndex.empty,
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

    testWidgets('they come first, a few of them, and are a tap away', (tester) async {
      recent.remember([for (var i = 1; i <= 5; i++) place('Shop $i', 45.40 + i / 100)]);
      saved.save(const SavedPlace(kind: PlaceKind.home, name: 'Home', at: LatLng(45.2, -75.7)));
      await open(tester);
      expect(find.byIcon(Icons.history_rounded), findsNWidgets(3));
      expect(tester.getTopLeft(find.text('Shop 5')).dy, lessThan(tester.getTopLeft(find.text('Home')).dy));
      expect(find.text('4.4 km'), findsOneWidget);
      await tester.tap(find.text('Show all 5'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.history_rounded), findsNWidgets(5));
      await tester.tap(find.text('Shop 4'));
      await tester.pumpAndSettle();
      expect(picked!.label, 'Shop 4');
    });

    testWidgets('typing keeps those that match, on top', (tester) async {
      recent.remember([place('Library', 45.42), place('Museum', 45.43)]);
      await open(tester);
      await tester.enterText(find.byType(TextField), 'lib');
      await tester.pumpAndSettle();
      expect(find.text('Library'), findsOneWidget);
      expect(find.text('Museum'), findsNothing);
      expect(find.text('No places match in this map'), findsNothing);
      await tester.tap(find.text('Library'));
      await tester.pumpAndSettle();
      expect(picked!.at.latitude, 45.42);
    });

    testWidgets('one goes only after a yes, also while typing', (tester) async {
      recent.remember([place('Library', 45.42), place('Museum', 45.43)]);
      await open(tester);
      await tester.tap(find.byTooltip('Remove Museum'));
      await tester.pumpAndSettle();
      expect(find.text('Remove this recent trip?'), findsOneWidget);
      await tester.tap(find.text('Keep'));
      await tester.pumpAndSettle();
      expect(recent.all, hasLength(2));

      await tester.tap(find.byTooltip('Remove Museum'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5)); // Beside the question.
      await tester.pumpAndSettle();
      expect(recent.all, hasLength(2));

      await tester.tap(find.byTooltip('Remove Museum'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(names(recent.all), ['Library']);
      expect(find.text('Museum'), findsNothing);

      await tester.enterText(find.byType(TextField), 'lib');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Remove Library'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(recent.all, isEmpty);
      expect(find.text('Library'), findsNothing);
      expect(picked, isNull);
    });

    testWidgets('all of them go after a yes, and saved places stay', (tester) async {
      recent.remember([place('Library', 45.42), place('Museum', 45.43)]);
      saved.save(const SavedPlace(kind: PlaceKind.home, name: 'Home', at: LatLng(45.2, -75.7)));
      await open(tester);
      await tester.tap(find.text('Clear all'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Clear all'));
      await tester.pumpAndSettle();
      expect(recent.all, isEmpty);
      expect(find.text('Recent trips'), findsNothing);
      expect(find.text('Home'), findsOneWidget);
    });

    testWidgets('a drill has nothing to do with them', (tester) async {
      recent.remember([place('Library', 45.42)]);
      await open(tester, online: false);
      expect(find.text('Library'), findsNothing);
      await tester.enterText(find.byType(TextField), 'lib');
      await tester.pumpAndSettle();
      expect(find.byType(RecentPlacesList), findsNothing);
    });
  });
}

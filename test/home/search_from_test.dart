import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:holdfast/favorites/favorites_store.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/places/place_finder.dart';
import 'package:holdfast/places/saved_places.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../areas/area_fakes.dart';

/// What the search on the map counts distances from.
void main() {
  const home = LatLng(45.40, -75.70), you = LatLng(52.52, 13.37);

  Future<SearchGround> ground(WidgetTester tester, {required bool located, required bool hasHome}) async {
    SharedPreferences.setMockInitialValues({'onboardingDismissed': true});
    final settings = await AppSettings.load();
    final favorites = await FavoritesStore.load();
    final places = SavedPlaces.from(await SharedPreferences.getInstance());
    if (hasHome) places.save(const SavedPlace(kind: PlaceKind.home, name: 'Home', at: home));
    final hazards = HazardRepository.sandbox(deviceId: 'me');
    final regions = RegionStore(files: FakeFiles(), client: MockClient((_) async => http.Response('', 503)));
    final locator = DeviceLocator(platform: _Device(located ? you : null));
    for (final made in [hazards, regions, locator, places]) {
      addTearDown(made.dispose);
    }
    await tester.runAsync(regions.load);
    await locator.keepFresh();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<FavoritesStore>.value(value: favorites),
          ChangeNotifierProvider<HazardRepository>.value(value: hazards),
          ChangeNotifierProvider<RegionStore>.value(value: regions),
          ChangeNotifierProvider<SavedPlaces?>.value(value: places),
          ChangeNotifierProvider<DeviceLocator?>.value(value: locator),
        ],
        child: MaterialApp(theme: AppTheme.dark(), home: const HomeScreen()),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    await tester.tap(find.byType(SearchBar).first);
    await settle();
    await tester.enterText(find.byType(TextField).last, 'main street');
    await settle();
    final found = tester.widget<AddressMatches>(find.byType(AddressMatches)).ground;
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    return found;
  }

  testWidgets('you, even when the map looks at another country', (tester) async {
    final found = await ground(tester, located: true, hasHome: true);
    expect((found.from, found.near), (SearchFrom.you, you));
  });

  testWidgets('home, when nobody can say where you are', (tester) async {
    final found = await ground(tester, located: false, hasHome: true);
    expect((found.from, found.near), (SearchFrom.home, home));
  });

  testWidgets('the middle of the map, without a home either', (tester) async {
    expect((await ground(tester, located: false, hasHome: false)).from, SearchFrom.map);
  });
}

/// A device that knows where it is, or one with its location off.
class _Device implements LocationPlatform {
  _Device(this.at);
  final LatLng? at;

  @override
  Future<bool> serviceEnabled() async => at != null;
  @override
  Future<LocationPermission> checkPermission() async => LocationPermission.whileInUse;
  @override
  Future<LocationPermission> requestPermission() async => LocationPermission.whileInUse;
  @override
  Future<Position> position({required bool precise, required Duration timeLimit}) async => Position(
    latitude: at!.latitude,
    longitude: at!.longitude,
    timestamp: DateTime.now(),
    accuracy: 8,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );
  @override
  Stream<Position> positions({required Duration interval}) => const Stream.empty();
  @override
  Future<bool> openLocationSettings() async => false;
  @override
  Future<bool> openAppSettings() async => false;
  @override
  FixSource sourceOf(Position position, {required bool precise}) => FixSource.gps;
}

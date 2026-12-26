import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:holdfast/favorites/favorites_store.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/home/home_deck.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/links/world_widget.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/placement/place_deck.dart';
import 'package:holdfast/placement/place_flow.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/regions/region_files.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/theme/holdfast_colors.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../areas/area_fakes.dart';
import '../photo.dart';

/// The app's side of Quick report and Nearest help, the two widgets of
/// buttons on Android's home screen.
void main() {
  const channel = MethodChannel('holdfast/world');
  late List<MethodCall> calls;
  Map<String, String>? button;

  setUp(() {
    calls = [];
    button = null;
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method != 'pressed') return null;
      final was = button;
      button = null;
      return was;
    });
    SharedPreferences.setMockInitialValues({'onboardingDismissed': true});
  });
  tearDown(
    () => TestWidgetsFlutterBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
  );

  List<String> handed(String key) => ((calls.last.arguments as Map)[key] as List).cast<String>();

  test('hands over the buttons in the order the person chose', () async {
    final settings = await AppSettings.load();
    WorldWidget(settings);
    final usual = handed('report');
    expect(usual, hasLength(16));
    expect(handed('nearest').first, 'medical=Medical');
    // What Android's tests draw the widgets with.
    final drawn = jsonDecode(File('android/app/src/test/resources/home/buttons.json').readAsStringSync()) as Map;
    expect(
      drawn,
      {'report': usual, 'nearest': handed('nearest')},
      reason: 'copy the lists of this test into buttons.json when the words or their order change',
    );
    final last = reportKinds(driving: false, order: const []).last.type;
    settings.reportOrder = [last.name];
    expect(handed('report').first, startsWith('${last.name}='));
  });

  test('every button has a word that survives the way there, and a picture', () {
    for (final kind in reportKinds(driving: false, order: const [])) {
      expect(kind.short, isNot(matches('[,=]')), reason: kind.type.name);
      expect(File('android/app/src/main/assets/car/signs/${kind.type.name}.webp').existsSync(), isTrue, reason: kind.type.name);
    }
    for (final kind in helpKinds) {
      expect(kind.shortLabel, isNot(matches('[,=]')), reason: kind.id);
      expect(File('android/app/src/main/res/drawable-nodpi/near_${kind.id}.png').existsSync(), isTrue, reason: kind.id);
    }
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  late HazardRepository hazards;
  late _Device device;

  /// The app on a phone that is at [you], or can't tell. [map]: with an area
  /// around Tokyo saved on it.
  Future<void> home(WidgetTester tester, {LatLng? you, bool map = false}) async {
    tester.view
      ..physicalSize = const Size(384, 832)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await ownLetters(tester);
    SharedPreferences.setMockInitialValues({
      'onboardingDismissed': true,
      if (map) ...{
        'savedAreas':
            '{"areas": [{"id": "area-1", "name": "Tokyo", "lat": 35.68, "lon": 139.69, "km": 50, '
            '"squares": ["9-454-201"], "wanted": false, "bytes": 1010}], '
            '"squares": {"9-454-201": "2026-12-24T00:00:00.000Z"}, "parts": {}, "overview": true}',
        'activeRegion': 'area-1',
      },
    });
    final settings = await AppSettings.load();
    final favorites = await FavoritesStore.load();
    hazards = HazardRepository.sandbox(deviceId: 'me');
    final files = FakeFiles();
    if (map) {
      await files.download(
        regionId: '9-454-201',
        basemap: Uri(),
        pois: Uri(),
        onProgress: (_, _) {},
        cancel: DownloadCancel(),
      );
    }
    final regions = RegionStore(files: files, client: MockClient((_) async => http.Response('', 503)));
    device = _Device(you);
    final locator = DeviceLocator(platform: device);
    for (final made in [hazards, regions, locator]) {
      addTearDown(made.dispose);
    }
    await tester.runAsync(regions.load);
    // The pretend maps have no file to read pictures from.
    final report = FlutterError.onError;
    FlutterError.onError = (e) => e.library == 'image resource service' ? null : report?.call(e);
    addTearDown(() => FlutterError.onError = report);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<FavoritesStore>.value(value: favorites),
          ChangeNotifierProvider<HazardRepository>.value(value: hazards),
          ChangeNotifierProvider<RegionStore>.value(value: regions),
          ChangeNotifierProvider<DeviceLocator?>.value(value: locator),
        ],
        child: MaterialApp(theme: AppTheme.dark(), home: const HomeScreen()),
      ),
    );
    await settle(tester);
  }

  Future<void> press(WidgetTester tester, String what, String kind) async {
    button = {'what': what, 'kind': kind};
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 40));
  }

  PlaceDeck report(WidgetTester tester) => tester.widget<PlaceDeck>(find.byType(PlaceDeck));

  const here = LatLng(35.70, 139.75), farOff = LatLng(52.52, 13.37);

  testWidgets('a report starts where you are, wherever the map was, and waits to be sent', (tester) async {
    button = {'what': 'report', 'kind': 'fire'};
    await home(tester, you: farOff, map: true);
    expect(report(tester).draft.type, HazardType.fire);
    expect(report(tester).step, PlaceStep.pin);
    expect(report(tester).draft.at, farOff);
    // Left alone it goes nowhere: a finger slips on a home screen.
    await tester.pump(const Duration(seconds: 30));
    await settle(tester);
    expect(hazards.hazards, isEmpty);
    expect(find.byType(PlaceDeck), findsOneWidget);
    await close(tester);
  });

  testWidgets('a pin moved by hand stays there when the position comes in', (tester) async {
    await home(tester, map: true);
    device.slow = true;
    device.at = farOff;
    await press(tester, 'report', 'flood');
    expect(find.text('Finding where you are…'), findsOneWidget);
    await tester.dragFrom(const Offset(190, 200), const Offset(60, 40));
    await settle(tester);
    final chosen = report(tester).draft.at;
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expect(report(tester).draft.at, chosen);
    expect(find.text('Finding where you are…'), findsNothing);
    await close(tester);
  });

  testWidgets('a position that comes late moves the pin, on the details too', (tester) async {
    for (final kind in ['flood', 'other']) {
      await home(tester, map: true);
      device
        ..slow = true
        ..at = farOff;
      await press(tester, 'report', kind);
      expect(report(tester).draft.at, isNot(farOff));
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      expect(report(tester).draft.at, farOff, reason: kind);
      expect(report(tester).step, kind == 'other' ? PlaceStep.details : PlaceStep.pin);
      await close(tester);
    }
  });

  testWidgets('a rough position moves the pin, but never makes a report go by itself', (tester) async {
    await home(tester, map: true);
    device
      ..slow = true
      ..accuracy = 500
      ..at = farOff;
    await press(tester, 'report', 'flood');
    await tester.tap(find.text('Change'));
    await settle(tester);
    expect(report(tester).step, PlaceStep.kind);
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expect(report(tester).draft.at, farOff);
    await tester.tap(find.text('Road blocked').last);
    await settle(tester);
    expect(report(tester).step, PlaceStep.pin);
    await close(tester);
  });

  testWidgets('one button right after another: it still says that it is looking', (tester) async {
    await home(tester, map: true);
    device
      ..slow = true
      ..at = farOff;
    await press(tester, 'report', 'flood');
    await tester.pump(const Duration(seconds: 1));
    await press(tester, 'nearest', 'medical');
    expect(find.text('Finding where you are…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    expect(find.text('Finding where you are…'), findsNothing);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('with no position it says that the pin is a guess', (tester) async {
    await home(tester, map: true);
    await press(tester, 'report', 'other');
    await tester.tap(find.text('Not now'));
    await settle(tester);
    expect(find.textContaining('Put the pin in place'), findsOneWidget);
    await close(tester);
  });

  testWidgets('"Other" asks for a word about what', (tester) async {
    button = {'what': 'report', 'kind': 'other'};
    await home(tester, you: here);
    expect(report(tester).step, PlaceStep.details);
    await close(tester);
  });

  testWidgets('a kind this version does not know opens the app and no more', (tester) async {
    button = {'what': 'report', 'kind': 'meteorite'};
    await home(tester, you: here);
    expect(find.byType(PlaceDeck), findsNothing);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('a help button lists the nearest of that kind only, from where you are', (tester) async {
    await home(tester, you: here, map: true);
    // In the way: a screen on top, and a half-made report.
    await tester.tap(find.text('Report').first);
    await settle(tester);
    await press(tester, 'nearest', 'water');
    final deck = tester.widget<NearestDeck>(find.byType(NearestDeck));
    expect(deck.selected, {PoiCategory.water});
    expect(deck.place, here);
    // Plain text on the panel has the panel's ink, not the dark theme's.
    final none = find.text('No places of this kind on your maps near here.');
    final ink = tester.widget<RichText>(find.descendant(of: none, matching: find.byType(RichText))).text.style?.color;
    expect(ink, HoldfastColors.of(tester.element(none)).onField);
    expect(find.byType(PlaceDeck), findsNothing);
    await press(tester, 'nearest', 'medical');
    expect(tester.widget<NearestDeck>(find.byType(NearestDeck)).selected, {PoiCategory.medical});
    await close(tester);
  });

  testWidgets('without a map it says so, and asks for no position', (tester) async {
    await home(tester);
    await press(tester, 'nearest', 'water');
    expect(find.byType(NearestDeck), findsNothing);
    expect(find.text('No map on this device yet'), findsOneWidget);
    expect(find.text('Finding where you are…'), findsNothing);
    await close(tester);
  });
}

/// A device at [at], or one with its location off.
class _Device implements LocationPlatform {
  _Device(this.at);

  LatLng? at;
  bool slow = false;
  double accuracy = 8;

  @override
  Future<bool> serviceEnabled() async => at != null;
  @override
  Future<LocationPermission> checkPermission() async => LocationPermission.whileInUse;
  @override
  Future<LocationPermission> requestPermission() async => LocationPermission.whileInUse;
  @override
  Future<Position> position({required bool precise, required Duration timeLimit}) async {
    if (slow) await Future<void>.delayed(const Duration(seconds: 4));
    return Position(
      latitude: at!.latitude,
      longitude: at!.longitude,
      timestamp: DateTime.now(),
      accuracy: accuracy,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );
  }

  @override
  Stream<Position> positions({required Duration interval}) => const Stream.empty();
  @override
  Future<bool> openLocationSettings() async => false;
  @override
  Future<bool> openAppSettings() async => false;
  @override
  FixSource sourceOf(Position position, {required bool precise}) => FixSource.gps;
}

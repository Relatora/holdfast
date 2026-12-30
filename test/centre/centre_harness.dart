/// The whole command centre on a desktop, for the tests and for the
/// pictures `tool/render_centre_test.dart` draws of it.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:holdfast/centre/command_centre.dart';
import 'package:holdfast/centre/world_feed.dart';
import 'package:holdfast/favorites/favorites_store.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/regions/region_files.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/terrain/height_shelf.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/theme/theme_reveal.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A small world, as the server tells it: a quake that matters and one that
/// doesn't, a flood and a storm.
String smallWorld(DateTime now) {
  String ago(Duration d) => now.subtract(d).toUtc().toIso8601String();
  return '''
{"now":"${now.toUtc().toIso8601String()}","from":"${ago(const Duration(days: 7))}",
"sources":[{"name":"USGS","kinds":["quake"],"ok":"${ago(const Duration(minutes: 1))}"},
{"name":"GDACS","kinds":["flood","storm"],"ok":"${ago(const Duration(minutes: 2))}"}],
"events":[
{"id":"q1","kind":"quake","name":"Honshu, Japan","lat":38,"lon":142,"level":3,"from":"${ago(const Duration(hours: 3))}","at":"${ago(const Duration(hours: 3))}","facts":{"magnitude":7.1,"depth":30}},
{"id":"q2","kind":"quake","name":"Alaska","lat":60,"lon":-150,"level":1,"from":"${ago(const Duration(hours: 5))}","at":"${ago(const Duration(hours: 5))}","facts":{"magnitude":4.6,"depth":10}},
{"id":"f1","kind":"flood","name":"Mozambique","lat":-18,"lon":36,"level":2,"from":"${ago(const Duration(days: 3))}","at":"${ago(const Duration(hours: 1))}"},
{"id":"s1","kind":"storm","name":"Dina","lat":-15,"lon":70,"level":2,"from":"${ago(const Duration(days: 2))}","at":"${ago(const Duration(hours: 2))}"}
]}''';
}

/// Where the person is, when [showCentre] is told `home`.
const homeLat = 45.42, homeLon = -75.69;

class _Bundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(
    utf8.encode(
      '{"regions":[{"id":"ottawa","name":"Ottawa","level":"city","bbox":[-76.4,45.2,-75.3,45.6],"approxBytes":1}]}',
    ),
  );
}

/// One map on the computer, with nothing in it.
class _Files implements RegionFiles {
  @override
  bool get storesOffline => true;
  @override
  Future<bool> isDownloaded(String regionId) async => regionId == 'ottawa';
  @override
  Future<bool> isDamaged(String regionId) async => false;
  @override
  Future<String> basemapSource(String regionId) async => 'no such file';
  @override
  dynamic noSuchMethod(Invocation call) => Future<Null>.value();
}

class _Device implements LocationPlatform {
  @override
  Future<bool> serviceEnabled() async => true;
  @override
  Future<LocationPermission> checkPermission() async => LocationPermission.always;
  @override
  Future<LocationPermission> requestPermission() async => LocationPermission.always;
  @override
  FixSource sourceOf(Position position, {required bool precise}) => FixSource.gps;
  @override
  Stream<Position> positions({required Duration interval}) => const Stream.empty();
  @override
  Future<bool> openLocationSettings() async => true;
  @override
  Future<bool> openAppSettings() async => true;
  @override
  Future<Position> position({required bool precise, required Duration timeLimit}) async => Position(
    latitude: homeLat,
    longitude: homeLon,
    timestamp: DateTime.now(),
    accuracy: 8,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );
}

class MemoryShelf implements HeightShelf {
  final files = <String, Uint8List>{};
  @override
  Future<Uint8List?> read(String name) async => files[name];
  @override
  Future<void> write(String name, Uint8List bytes) async => files[name] = bytes;
  @override
  Future<bool> has(String name) async => files.containsKey(name);
  @override
  Future<void> trim({int limit = 0}) async {}
}

class Centre {
  Centre(this.settings, this.hazards, this.feed, this._asked);
  final List<Uri> _asked;

  /// How often the server was asked for the world.
  int get asked => _asked.length;
  final AppSettings settings;
  final HazardRepository hazards;
  final WorldFeed feed;
}

var _lettered = false;

/// The app's own letters. The stand-ins of a test are far wider, and nothing
/// would fit as it does.
Future<void> loadAppFonts() async {
  if (_lettered) return;
  _lettered = true;
  const files = {
    'Barlow': ['Barlow-Regular', 'Barlow-Medium', 'Barlow-SemiBold', 'Barlow-Bold'],
    'Barlow Condensed': ['BarlowCondensed-Medium', 'BarlowCondensed-SemiBold', 'BarlowCondensed-Bold'],
  };
  for (final MapEntry(key: family, value: names) in files.entries) {
    final font = FontLoader(family);
    for (final name in names) {
      font.addFont(rootBundle.load('assets/fonts/$name.ttf'));
    }
    await font.load();
  }
  final flutter = Platform.environment['FLUTTER_ROOT'] ?? 'C:/src/flutter';
  final icons = File('$flutter/bin/cache/artifacts/material_fonts/materialicons-regular.otf');
  await (FontLoader('MaterialIcons')..addFont(icons.readAsBytes().then(ByteData.sublistView))).load();
}

/// Lets what was started happen, without waiting for things that never end.
Future<void> settle(WidgetTester tester, [int tenths = 14]) async {
  for (var i = 0; i < tenths; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Shows it in a window of [size]. Call [putAway] at the end.
Future<Centre> showCentre(
  WidgetTester tester, {
  Size size = const Size(1440, 900),
  Map<String, Object> prefs = const {'onboardingDismissed': true},
  String? world,

  /// The file of any layer over the globe.
  Uint8List? layer,
  int status = 200,
  ThemeData? theme,
  bool still = false,

  /// With a map of where the person is, and the person in it.
  bool home = false,
  TargetPlatform platform = TargetPlatform.windows,
  double textScale = 1,
}) async {
  await tester.runAsync(loadAppFonts);
  debugDefaultTargetPlatformOverride = platform;
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  if (still) {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
  }
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  SharedPreferences.setMockInitialValues({
    ...prefs,
    if (home) ...{'readyRegions': ['ottawa'], 'activeRegion': 'ottawa'},
  });
  final settings = await AppSettings.load();
  final favorites = await FavoritesStore.load();
  final hazards = HazardRepository.sandbox(deviceId: 'me');
  final regions = RegionStore(
    files: home ? _Files() : null,
    client: MockClient((_) async => http.Response('', 503)),
  );
  // The catalog is read from a file.
  await tester.runAsync(() => regions.load(bundle: _Bundle()));
  final gate = NetworkGate();
  final body = world ?? smallWorld(DateTime.now());
  final asked = <Uri>[];
  final locator = home ? DeviceLocator(platform: _Device()) : null;
  final feed = WorldFeed(
    prefs: await SharedPreferences.getInstance(),
    gate: gate,
    shelf: MemoryShelf(),
    client: MockClient((r) async {
      if (r.url.path.contains('/layers/')) return http.Response.bytes(layer ?? const [], layer == null ? 404 : 200);
      asked.add(r.url);
      return http.Response.bytes(utf8.encode(body), status);
    }),
  );
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearAllTestValues();
    hazards.dispose();
    regions.dispose();
    feed.dispose();
    locator?.dispose();
  });
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppSettings>.value(value: settings),
        ChangeNotifierProvider<FavoritesStore>.value(value: favorites),
        ChangeNotifierProvider<HazardRepository>.value(value: hazards),
        ChangeNotifierProvider<RegionStore>.value(value: regions),
        ChangeNotifierProvider<NetworkGate>.value(value: gate),
        ChangeNotifierProvider<WorldFeed>.value(value: feed),
        ChangeNotifierProvider<DeviceLocator?>.value(value: locator),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme ?? AppTheme.dark(),
        builder: (context, child) => ThemeReveal(child: child!),
        home: const CommandCentre(),
      ),
    ),
  );
  await settle(tester);
  return Centre(settings, hazards, feed, asked);
}

Future<void> putAway(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 30));
  debugDefaultTargetPlatformOverride = null;
}

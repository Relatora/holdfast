import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/deck/answer_deck.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/home/spot_sheet.dart';
import 'package:holdfast/navigation/drive_view.dart';
import 'package:holdfast/navigation/report_cheer.dart';
import 'package:holdfast/navigation/road_sign_view.dart';
import 'package:holdfast/navigation/sound_button.dart';
import 'package:holdfast/regions/region.dart' show formatBytes;
import 'package:holdfast/regions/region_files.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/routing/directions_panel.dart';
import 'package:holdfast/routing/road_signs.dart';
import 'package:holdfast/routing/router.dart' show TravelMode;
import 'package:holdfast/routing/routing_graph.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/voice/cues.dart' show DriveSound;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../areas/area_fakes.dart';
import '../photo.dart';
import '../routing/pack_builder.dart';

/// A device with the map of Egypt, and its streets once those are downloaded.
class _CountryFiles extends FakeFiles {
  _CountryFiles(this.file);
  final String file;
  bool here = false;

  @override
  Future<void> download({
    required String regionId,
    required Uri? basemap,
    Uri? pois,
    Map<SidePack, Uri> packs = const {},
    required void Function(int received, int total) onProgress,
    void Function(int received)? onPacks,
    required DownloadCancel cancel,
    bool restart = false,
  }) async {
    await super.download(
      regionId: regionId,
      basemap: basemap,
      pois: pois,
      packs: packs,
      onProgress: onProgress,
      onPacks: onPacks,
      cancel: cancel,
      restart: restart,
    );
    if (packs.containsKey(SidePack.streets)) here = true;
  }

  @override
  Future<String?> packSource(String regionId, SidePack pack) async => pack == SidePack.streets
      ? here ? file : null
      : await super.packSource(regionId, pack);
}

void main() {
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The map screen on a device that has [files], saved as one area.
  /// [map] answers for the map server.
  Future<RegionStore> home(WidgetTester tester, {required bool saved, FakeFiles? on, MockClient? map, Map<String, Object> also = const {}}) async {
    SharedPreferences.setMockInitialValues({
      'onboardingDismissed': true,
      if (saved) ...{
        'savedAreas':
            '{"areas": [{"id": "area-1", "name": "Tokyo", "lat": 35.68, "lon": 139.69, "km": 50, '
            '"squares": ["9-454-201"], "wanted": false, "bytes": 1010}], '
            '"squares": {"9-454-201": "2026-12-24T00:00:00.000Z"}, "parts": {}, "overview": true}',
        'activeRegion': 'area-1',
      },
      ...also,
    });
    final settings = await AppSettings.load();
    final hazards = HazardRepository.sandbox(deviceId: 'me');
    final files = on ?? FakeFiles();
    if (saved) {
      await files.download(
        regionId: '9-454-201',
        basemap: Uri(),
        pois: Uri(),
        onProgress: (_, _) {},
        cancel: DownloadCancel(),
      );
    }
    final regions = RegionStore(files: files, client: map ?? MockClient((_) async => http.Response('', 503)));
    addTearDown(hazards.dispose);
    addTearDown(regions.dispose);
    await tester.runAsync(regions.load);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(412, 860);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<HazardRepository>.value(value: hazards),
          ChangeNotifierProvider<RegionStore>.value(value: regions),
        ],
        child: MaterialApp(theme: AppTheme.dark(), home: const HomeScreen()),
      ),
    );
    await settle(tester);
    return regions;
  }

  testWidgets('directions in an area from before it had streets: it gets them, then the way', (tester) async {
    final folder = Directory.systemTemp.createTempSync('holdfast');
    addTearDown(() => folder.deleteSync(recursive: true));
    final pack = PackBuilder()..shared = {};
    // One road through the middle of the map, which is where a trip starts
    // when the device doesn't say where it is.
    pack.edge(pack.vertex(35.60, 139.69), pack.vertex(35.76, 139.69), name: 'Long Road');
    final streets = File('${folder.path}/streets')..writeAsBytesSync(pack.build());
    final files = FakeFiles()
      ..streetsIn = streets.path
      ..sizeOf = (id) => id == 'overview' ? 45 : 1000;
    final server = FakeAreaServer()
      ..squares['35.6800'] = ['9-454-201']
      ..state['9-454-201'] = 'ready'
      // The same map that is here: only the streets are new.
      ..builtAt['9-454-201'] = DateTime.utc(2026, 12, 24);
    // The pretend maps have no file to read pictures from.
    final report = FlutterError.onError;
    FlutterError.onError = (e) => e.library == 'image resource service' ? null : report?.call(e);
    var online = false;
    final regions = await home(
      tester,
      saved: true,
      on: files,
      map: MockClient((r) async => online ? await server.handle(r) : http.Response('', 503)),
    );
    // Longer than a real reading takes, and the frames in between.
    Future<void> work() async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.longPressAt(const Offset(206, 300));
    await work();
    await tester.tap(find.text('Directions'));
    await work();
    expect(find.text('Tokyo can have them when you are online.'), findsOneWidget);
    expect(find.text('Get them'), findsNothing, reason: 'there is no connection');

    online = true;
    await tester.runAsync(regions.refreshHosted);
    await work();
    expect(find.descendant(of: find.byType(DeckNote), matching: find.textContaining(formatBytes(5000))), findsOneWidget);
    // The connection goes away just then.
    files.before = (_, _) async => throw http.ClientException('gone');
    await tester.tap(find.text('Get them'));
    await work();
    expect(find.text('They did not come: No connection to the map server.'), findsOneWidget);
    files.before = null;
    await tester.tap(find.text('Try again'));
    await work();
    expect(files.streets, {'9-454-201'});
    expect(find.textContaining('can have them'), findsNothing);
    expect(find.textContaining('min by car'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 40));
    FlutterError.onError = report;
  });

  testWidgets('directions in a country from before it had streets: it gets them, then the way', (tester) async {
    final folder = Directory.systemTemp.createTempSync('holdfast');
    addTearDown(() => folder.deleteSync(recursive: true));
    // One road down the middle of the map, in every square along it.
    final pack = PackBuilder()..shared = {};
    pack.edge(pack.vertex(22.5, 30.8), pack.vertex(31.2, 30.8), name: 'Desert Road');
    final road = pack.build();
    final rows = [for (var y = 205; y < 230; y++) (299, y)];
    final file = BytesBuilder()..add('HFSQ\x01'.codeUnits);
    void number(int v) => file.add([for (var i = 0; i < 4; i++) v >> (8 * i) & 0xff]);
    number(rows.length);
    for (final (i, (x, y)) in rows.indexed) {
      [x, y, 9 + 20 * rows.length + i * road.length, 0, road.length].forEach(number);
    }
    for (final _ in rows) {
      file.add(road);
    }
    final files = _CountryFiles((File('${folder.path}/streets')..writeAsBytesSync(file.takeBytes())).path);
    await files.download(regionId: 'egypt', basemap: Uri(), pois: Uri(), onProgress: (_, _) {}, cancel: DownloadCancel());

    const built = '2026-12-31T00:00:00.000Z';
    final report = FlutterError.onError;
    FlutterError.onError = (e) => e.library == 'image resource service' ? null : report?.call(e);
    final regions = await home(
      tester,
      saved: false,
      on: files,
      also: {
        'readyRegions': ['egypt'],
        'activeRegion': 'egypt',
        'regionBuiltAt': jsonEncode({'egypt': built}),
      },
      map: MockClient(
        (r) async => r.url.path.endsWith('/index.json')
            ? http.Response(
                jsonEncode({
                  'regions': {
                    'egypt': {'pmtilesBytes': 1000, 'poisBytes': 10, 'streetsBytes': 5000, 'builtAt': built, 'mapBuiltAt': built},
                  },
                }),
                200,
              )
            : http.Response('', 503),
      ),
    );
    Future<void> work() async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    expect(regions.streetsHere(regions.byId('egypt')!), isFalse);
    await tester.longPressAt(const Offset(206, 300));
    await work();
    await tester.tap(find.text('Directions'));
    await work();
    expect(find.textContaining('Egypt can have them'), findsOneWidget);
    await tester.tap(find.text('Get them'));
    await work();
    expect(files.here, isTrue);
    expect(files.fetched.last.map, isNull, reason: 'the map itself stays');
    expect(find.textContaining('can have them'), findsNothing);
    expect(find.textContaining('by car'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 40));
    FlutterError.onError = report;
  });

  testWidgets('a drive shows the limit beside your speed, and the signs ahead', (tester) async {
    final folder = Directory.systemTemp.createTempSync('holdfast');
    addTearDown(() => folder.deleteSync(recursive: true));
    final pack = PackBuilder()..shared = {};
    // North from the middle of the map, where a trip starts here.
    final v = [for (final lat in [35.60, 35.6805, 35.683, 35.76]) pack.vertex(lat, 139.69)];
    pack
      ..edge(v[0], v[1], name: 'Long Road', maxSpeed: 60, flags: EdgeFlags.lightAtEnd)
      ..edge(v[1], v[2], name: 'Long Road', maxSpeed: 60, flags: EdgeFlags.stopAtEnd)
      // On a busy computer the drive is past the stop sign by the end.
      ..edge(v[2], v[3], name: 'Long Road', maxSpeed: 60);
    final streets = File('${folder.path}/streets')..writeAsBytesSync(pack.build());
    final files = FakeFiles()..streetsIn = streets.path;
    await files.download(
      regionId: '9-454-201',
      basemap: Uri(),
      pois: Uri(),
      packs: {SidePack.routing: Uri()},
      onProgress: (_, _) {},
      cancel: DownloadCancel(),
    );
    final report = FlutterError.onError;
    FlutterError.onError = (e) => e.library == 'image resource service' ? null : report?.call(e);
    // In its own letters: those of the tests are twice as wide, and the
    // panel would take the room of what this is about.
    await tester.runAsync(() async {
      for (final (family, file) in [('Barlow', 'Barlow-Medium'), ('Barlow Condensed', 'BarlowCondensed-Bold')]) {
        final font = File('assets/fonts/$file.ttf').readAsBytesSync();
        await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(font)))).load();
      }
    });
    await home(tester, saved: true, on: files);
    Future<void> work() async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    // A small phone, with room for the speed that a preview lets you set.
    tester.view.physicalSize = const Size(360, 780);
    await tester.pump();
    await tester.longPressAt(const Offset(180, 200));
    await work();
    await tester.tap(find.text('Directions'));
    await work();
    await tester.tap(find.byIcon(DirectionsPanel.iconFor(TravelMode.car)));
    await work();
    await tester.tap(find.text('Preview'));
    // Onto the road first: the way there has no limit.
    final sign = find.byType(SpeedLimitSign);
    for (var i = 0; i < 20 && sign.evaluate().isEmpty; i++) {
      await work();
    }
    final speed = find.byType(SpeedBubble);
    expect(tester.widget<SpeedLimitSign>(sign).limit, const SpeedLimit(60));
    expect(tester.widget<SpeedLimitSign>(sign).look, LimitLook.ring);
    expect(tester.getRect(sign).bottom, lessThan(tester.getRect(speed).top));
    expect(tester.getRect(speed).overlaps(tester.getRect(find.byType(DrivePuck))), isFalse);
    expect(find.byType(RoadSignMarker), findsWidgets);

    // The one button goes round the three ways of telling directions.
    final settings = Provider.of<AppSettings>(tester.element(speed), listen: false);
    for (final (sound, icon) in const [
      (DriveSound.voice, Icons.volume_up_rounded),
      (DriveSound.tones, Icons.music_note_rounded),
      (DriveSound.off, Icons.volume_off_rounded),
    ]) {
      expect(settings.driveSound, sound);
      expect(find.byIcon(icon), findsOneWidget);
      await tester.tap(find.byType(SoundButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(settings.driveSound, DriveSound.voice);

    // What you report comes up large, and is gone by itself.
    await tester.tap(find.byTooltip('Report a hazard where you are'));
    await work();
    await tester.tap(find.text('Police'));
    await work();
    await tester.tap(find.text('Report it here'));
    final cheer = find.byType(ReportCheer);
    for (var i = 0; i < 20 && cheer.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.widget<ReportCheer>(cheer).type, HazardType.police);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(ReportCheer.time);
    await tester.pump(const Duration(milliseconds: 50));
    expect(cheer, findsNothing);

    // The stop sign down the road: large, and clear of what else there is.
    final warning = find.byType(SignWarning);
    for (var i = 0; i < 800 && warning.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.widget<SignWarning>(warning).ahead.sign, RoadSign.stop);
    void clear() {
      // The edge of its box is only the glow around you.
      expect(tester.getRect(warning).overlaps(tester.getRect(find.byType(DrivePuck)).deflate(12)), isFalse);
      for (final other in [find.byType(SoundButton), find.byType(ManeuverSign), sign, speed]) {
        expect(tester.getRect(warning).overlaps(tester.getRect(other)), isFalse, reason: '$other');
      }
    }

    // With the report still open there is less room.
    expect(tester.widget<SignWarning>(warning).slim, isTrue);
    clear();
    await tester.tap(find.text('Done'));
    await work();
    // Back down: the height of the report's panel is forgotten with it.
    expect(tester.getCenter(find.byType(DrivePuck)).dy, greaterThan(780 * 0.42));
    expect(tester.widget<SignWarning>(warning).slim, isFalse);
    clear();

    // A wide window has the room for them side by side.
    tester.view.physicalSize = const Size(1280, 760);
    await work();
    expect(tester.getRect(sign).right, lessThan(tester.getRect(speed).left));
    expect(tester.takeException(), isNull);
    await photo(tester, 'preview-wide');

    // Faster than the road allows, on purpose, and it says so.
    final faster = find.bySemanticsLabel('Faster');
    for (var i = 0; i < 40 && faster.evaluate().isEmpty; i++) {
      await work(); // What was reported is still being driven past.
    }
    expect(tester.widget<SpeedBubble>(speed).over, isFalse);
    for (var i = 0; i < 10; i++) {
      await tester.tap(faster);
      await tester.pump();
    }
    for (var i = 0; i < 10 && !tester.widget<SpeedBubble>(speed).over; i++) {
      await work();
    }
    expect(tester.widget<SpeedBubble>(speed).over, isTrue);
    for (final (name, size, letters) in const [
      ('phone', Size(400, 860), 1.0),
      ('small', Size(360, 640), 1.3),
      ('low', Size(860, 400), 1.0),
    ]) {
      tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = letters;
      await work();
      expect(tester.takeException(), isNull, reason: name);
      await photo(tester, 'preview-$name');
    }
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 40));
    FlutterError.onError = report;
  });

  testWidgets('a tapped reminder opens the way it counted, by car', (tester) async {
    const channel = MethodChannel('holdfast/links');
    String? link = 'geo:0,0?q=35.70,139.69(Dentist)&mode=d';
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async {
      final taken = link;
      link = null;
      return taken;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    final folder = Directory.systemTemp.createTempSync('holdfast');
    addTearDown(() => folder.deleteSync(recursive: true));
    final pack = PackBuilder()..shared = {};
    pack.edge(pack.vertex(35.60, 139.69), pack.vertex(35.76, 139.69), name: 'Long Road');
    final streets = File('${folder.path}/streets')..writeAsBytesSync(pack.build());
    final files = FakeFiles()..streetsIn = streets.path;
    await files.download(
      regionId: '9-454-201',
      basemap: Uri(),
      pois: Uri(),
      packs: {SidePack.routing: Uri()},
      onProgress: (_, _) {},
      cancel: DownloadCancel(),
    );
    final report = FlutterError.onError;
    FlutterError.onError = (e) => e.library == 'image resource service' ? null : report?.call(e);
    await home(tester, saved: true, on: files);
    final byCar = find.textContaining('min by car');
    for (var i = 0; i < 40 && byCar.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(byCar, findsOneWidget);
    expect(find.textContaining('Dentist'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 40));
    FlutterError.onError = report;
  });

  testWidgets('directions where the map is only half here name that map, and get the rest', (tester) async {
    const built = '2026-12-31T00:00:00.000Z';
    final report = FlutterError.onError;
    FlutterError.onError = (e) => e.library == 'image resource service' ? null : report?.call(e);
    final files = FakeFiles();
    final regions = await home(
      tester,
      saved: false,
      on: files,
      also: {
        'regionsWanted': ['canada'],
        'regionPartBuiltAt': jsonEncode({'canada': built}),
      },
      map: MockClient(
        (r) async => r.url.path.endsWith('/index.json')
            ? http.Response(
                jsonEncode({
                  'regions': {
                    'canada': {'pmtilesBytes': 1000, 'poisBytes': 10, 'builtAt': built},
                  },
                }),
                200,
              )
            : http.Response('', 503),
      ),
    );
    final canada = regions.byId('canada')!;
    expect(regions.isUnfinished(canada), isTrue);
    // With no map yet the screen opens above Canada.
    await tester.longPressAt(const Offset(206, 300));
    await settle(tester);
    await tester.tap(find.text('Directions'));
    await settle(tester);
    expect(find.textContaining('the map of Canada, and that is not all here yet'), findsOneWidget);
    expect(find.text('Save area'), findsNothing);
    await tester.tap(find.text('Get the rest'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await settle(tester);
    expect(regions.isUnfinished(canada), isFalse);
    expect(regions.readyRegions, contains(canada));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 40));
    FlutterError.onError = report;
  });

  testWidgets('a saved area is a map like any other', (tester) async {
    await home(tester, saved: true);
    expect(tester.takeException(), isNull);
    expect(find.text('No map on this device yet'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 40));
  });

  testWidgets('without one it says so', (tester) async {
    await home(tester, saved: false);
    expect(find.text('No map on this device yet'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 40));
  });

  for (final canSave in [true, false]) {
    testWidgets('a held spot ${canSave ? 'offers' : 'does not offer'} to save the area around it', (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(360, 640);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final settings = await AppSettings.load();
      SpotAction? chosen;
      await tester.pumpWidget(
        ChangeNotifierProvider<AppSettings>.value(value: settings, child: MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => chosen = await showSpotSheet(context, const LatLng(35, 139), canSave: canSave),
              child: const Text('hold'),
            ),
          ),
        )),
      );
      await tester.tap(find.text('hold'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Directions'), findsOneWidget);
      if (!canSave) return expect(find.text('Save this area'), findsNothing);
      await tester.tap(find.text('Save this area'));
      await tester.pumpAndSettle();
      expect(chosen, SpotAction.save);
    });
  }
}

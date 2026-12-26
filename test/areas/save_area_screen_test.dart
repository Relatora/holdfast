import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/areas/save_area_screen.dart';
import 'package:holdfast/areas/saved_areas.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/regions/my_maps_sheet.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/regions/regions_screen.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'area_fakes.dart';

/// Set to look at the screens: they land in `build/`.
const _pictures = bool.fromEnvironment('PICTURES');

const _tokyo = LatLng(35, 139);

Future<void> _loadFonts() async {
  for (final family in ['Barlow', 'Barlow Condensed']) {
    final loader = FontLoader(family);
    for (final f in Directory('assets/fonts').listSync(recursive: true).whereType<File>()) {
      if (f.uri.pathSegments.last.startsWith('${family.replaceAll(' ', '')}-')) {
        loader.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
      }
    }
    await loader.load();
  }
  if (_pictures) {
    final icons = File(const String.fromEnvironment('ICONS')).readAsBytesSync();
    await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons)))).load();
  }
}

void main() {
  late FakeAreaServer server;
  late FakeFiles files;
  late NetworkGate gate;
  late RegionStore regions;
  late http.Client client;

  setUpAll(_loadFonts);

  Future<void> show(
    WidgetTester tester,
    Widget Function() screen, {
    Size size = const Size(400, 860),
    double text = 1,
  }) async {
    SharedPreferences.setMockInitialValues({'batterySaver': true});
    SavedAreas.pollInterval = const Duration(seconds: 4);
    final settings = await AppSettings.load();
    gate = NetworkGate();
    files = FakeFiles()..sizeOf = (id) => id == 'overview' ? 45000000 : 1000;
    server = FakeAreaServer()
      ..world = 45000000
      ..squares['35.0000'] = ['9-1-1', '9-1-2'];
    client = MockClient((r) async {
      if (r.url.host == 'photon.komoot.io') {
        return http.Response(
          '{"features": [{"geometry": {"coordinates": [139, 35]}, '
          '"properties": {"name": "Nairobi", "country": "Kenya"}}]}',
          200,
        );
      }
      return server.handle(r);
    });
    regions = RegionStore(files: files, client: client, network: gate);
    addTearDown(regions.dispose);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<RegionStore>.value(value: regions),
          ChangeNotifierProvider<NetworkGate?>.value(value: gate),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: screen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(tester.takeException(), isNull);
  }

  Future<void> picture(WidgetTester tester, String name) async {
    if (!_pictures) return;
    await tester.runAsync(() async {
      final view = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
      final image = await view.toImage(Offset.zero & tester.view.physicalSize);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('build/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  SaveAreaScreen screen() => SaveAreaScreen(at: _tokyo, client: client);

  /// Ends the asking of an area that is still being prepared.
  Future<void> quiet(WidgetTester tester) async {
    gate.online = false;
    await tester.pump(const Duration(seconds: 5));
  }

  testWidgets('the size shows before anything is downloaded', (tester) async {
    await show(tester, screen);
    expect(find.text('Checking the size…'), findsOneWidget);
    server.state.addAll({'9-1-1': 'ready', '9-1-2': 'ready'});
    await settle(tester);
    expect(find.text('45 MB to download'), findsOneWidget);
    expect(find.textContaining('whole world from afar'), findsOneWidget);
    // Asked, but only looked: nothing was prepared for somebody who is
    // still choosing.
    expect(server.asked, isNotEmpty);
    expect(server.asked.every((a) => a == 'GET 35.0000 50'), isTrue, reason: '${server.asked}');
    expect(files.fetched, isEmpty);
    await picture(tester, 'save-area');
  });

  testWidgets('another size is another question', (tester) async {
    await show(tester, screen);
    await settle(tester);
    await tester.tap(find.text('100\u00a0km'));
    await settle(tester);
    expect(server.asked.last, 'GET 35.0000 100');
  });

  testWidgets('one that has to be prepared says so, and is then on its way', (tester) async {
    await show(tester, () => RegionsScreen(near: _tokyo));
    await settle(tester);
    await tester.tap(find.text('Save any place on Earth'));
    await settle(tester);
    // The one it opens has its own client; there is no network in a test.
    expect(find.text('Save this area'), findsOneWidget);
    Navigator.of(tester.element(find.text('Save this area'))).pop();
    await settle(tester);

    await show(tester, screen);
    await settle(tester);
    expect(find.text('The server has to prepare it first'), findsOneWidget);
    await picture(tester, 'save-area-prepare');
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Grandma');
    await tester.tap(find.text('Prepare and save'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(regions.areas.list.single.name, 'Grandma');
    expect(server.asked.last, 'POST 35.0000 50');
    await quiet(tester);
  });

  testWidgets('without the server it says what is wrong and asks again', (tester) async {
    await show(tester, screen);
    server.instead = (_) => throw http.ClientException('no route');
    await settle(tester);
    expect(find.text("Can't reach the map server."), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byWidgetPredicate((w) => w is FilledButton)).onPressed, isNull);
    server.instead = null;
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(find.text('Prepare and save'), findsOneWidget);
  });

  testWidgets('in offline mode nothing is asked', (tester) async {
    await show(tester, screen);
    gate.online = false;
    server.asked.clear();
    await settle(tester);
    expect(find.textContaining('Offline mode is on'), findsOneWidget);
    expect(server.asked, isEmpty);
  });

  testWidgets('a town is found by name, and gives the area its name', (tester) async {
    await show(tester, () => SaveAreaScreen(client: client, search: 'nairobi'));
    await settle(tester);
    await tester.tap(find.text('Nairobi'));
    await settle(tester);
    expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Name')).controller!.text, 'Nairobi');
    expect(server.asked.last, 'GET 35.0000 50');
  });

  testWidgets('it fits a small phone with large letters, and a wide window', (tester) async {
    await show(tester, screen, size: const Size(360, 640), text: 1.3);
    await settle(tester);
    await picture(tester, 'save-area-small');
    // The longer answer made the panel taller. That is the same question
    // still, not a new one, or it would never stop asking.
    expect(find.text('Prepare and save'), findsOneWidget);
    expect(server.asked, hasLength(1));
    await show(tester, screen, size: const Size(1280, 760));
    await settle(tester);
    await picture(tester, 'save-area-wide');
  });

  testWidgets('Maps and My maps show how far it is', (tester) async {
    await show(tester, () => RegionsScreen(near: _tokyo));
    server.looks = 1000;
    regions.areas.save(_tokyo, 50, 'Tokyo');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final tab = find.textContaining('On this device');
    await tester.tap(tab);
    await settle(tester);
    expect(find.textContaining('The server is preparing it: 0 of 2 parts'), findsOneWidget);
    await picture(tester, 'maps-with-area');
    showMyMaps(tester.element(tab));
    await settle(tester);
    expect(find.textContaining('The server is preparing it: 0 of 2 parts'), findsNWidgets(2));
    await quiet(tester);
  });
}

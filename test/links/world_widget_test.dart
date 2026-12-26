import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/world_event_sheet.dart';
import 'package:holdfast/centre/world_feed.dart';
import 'package:holdfast/credits/ripe_credit.dart';
import 'package:holdfast/favorites/favorites_store.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/links/world_widget.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/placement/place_deck.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/settings/settings_screen.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/theme/app_theme_mode.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../areas/area_fakes.dart';
import '../photo.dart';

/// The app's side of World watch, the widget on Android's home screen.
void main() {
  const channel = MethodChannel('holdfast/world');
  final body = jsonDecode(File('android/app/src/test/resources/world/picture.json').readAsStringSync()) as Map;
  late List<MethodCall> calls;
  Object? tapped;
  late bool canAdd;

  setUp(() {
    calls = [];
    tapped = null;
    canAdd = true;
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'take':
          final event = tapped;
          tapped = null;
          return event;
        case 'canAdd' || 'add':
          return canAdd;
      }
      return null;
    });
    SharedPreferences.setMockInitialValues({'onboardingDismissed': true});
  });
  tearDown(
    () => TestWidgetsFlutterBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
  );

  testWidgets('hears of the settings that count for it, and of no others', (tester) async {
    final settings = await AppSettings.load();
    WorldWidget(settings);
    // Besides the buttons of the others: test/links/home_widgets_test.dart.
    Map<Object?, Object?> told() => {...calls.last.arguments as Map}..remove('report')..remove('nearest');
    expect(calls, hasLength(1));
    expect(told(), {
      'online': true, 'calm': false, 'look': 'system', 'without': <String>[], 'order': <String>[],
    });
    settings
      ..zoomButtons = !settings.zoomButtons
      ..themeMode = AppThemeMode.nightVision
      ..offlineMode = true
      ..batterySaver = true
      ..watchHidden = {'quake'};
    expect(calls, hasLength(5));
    expect(told(), {
      'online': false, 'calm': true, 'look': 'nightVision', 'without': ['quake'], 'order': <String>[],
    });
  });

  /// The same week, as if it were now: the app goes by the real clock.
  String picture() {
    final now = DateTime.now().toUtc(), late = now.difference(DateTime.parse(body['now'] as String));
    String moved(Object? at) => DateTime.parse(at! as String).add(late).toIso8601String();
    return jsonEncode({
      ...body,
      'now': moved(body['now']),
      'from': moved(body['from']),
      'events': [
        for (final e in (body['events'] as List).cast<Map<String, Object?>>())
          {...e, 'from': moved(e['from']), if (e['till'] != null) 'till': moved(e['till'])},
      ],
    });
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> home(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(384, 832)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await ownLetters(tester);
    final settings = await AppSettings.load();
    final favorites = await FavoritesStore.load();
    final prefs = await SharedPreferences.getInstance();
    final hazards = HazardRepository.sandbox(deviceId: 'me');
    final regions = RegionStore(files: FakeFiles(), client: MockClient((_) async => http.Response('', 503)));
    final feed = WorldFeed(
      prefs: prefs,
      gate: NetworkGate(),
      client: MockClient((_) async => http.Response('', 503)),
    );
    addTearDown(hazards.dispose);
    addTearDown(regions.dispose);
    addTearDown(feed.dispose);
    await tester.runAsync(regions.load);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<FavoritesStore>.value(value: favorites),
          ChangeNotifierProvider<HazardRepository>.value(value: hazards),
          ChangeNotifierProvider<RegionStore>.value(value: regions),
          ChangeNotifierProvider<WorldFeed>.value(value: feed),
        ],
        child: MaterialApp(theme: AppTheme.dark(), home: const HomeScreen()),
      ),
    );
    await settle(tester);
  }

  testWidgets('a tap on an event opens it, with no network at all', (tester) async {
    tapped = {'id': 's:1', 'kind': 'storm', 'picture': picture()};
    await home(tester);
    expect(find.text('Cyclone Odette'), findsOneWidget);
    expect(find.textContaining('near Philippines'), findsOneWidget);
    await photo(tester, 'world-storm');
    await tester.tap(find.text('Show on the map'));
    await settle(tester);
    expect(find.byType(WorldEventSheet), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('looking at an event puts a half-made report away, rather than take its pin along', (tester) async {
    await home(tester);
    await tester.tap(find.text('Report').first);
    await settle(tester);
    expect(find.byType(PlaceDeck), findsOneWidget);
    tapped = {'id': 's:1', 'kind': 'storm', 'picture': picture()};
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(find.byType(PlaceDeck), findsOneWidget, reason: 'only looking at the event costs nothing');
    await tester.tap(find.text('Show on the map'));
    await settle(tester);
    await settle(tester);
    expect(find.byType(PlaceDeck), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a group of fires is found again, and an outage names RIPE', (tester) async {
    final fires = jsonDecode(File('android/app/src/test/resources/world/expected.json').readAsStringSync()) as List;
    final group = fires.cast<Map>().firstWhere((e) => '${e['id']}'.startsWith('fires:') && '${e['title']}'.contains('large'));
    tapped = {'id': group['id'], 'kind': 'fire', 'picture': picture()};
    await home(tester);
    expect(find.text(group['title'] as String), findsOneWidget);
    await photo(tester, 'world-fires');
    await tester.pumpWidget(const SizedBox());

    tapped = {'id': 'o:9', 'kind': 'outage', 'picture': picture()};
    await home(tester);
    expect(find.byType(RipeCredit), findsOneWidget);
    await photo(tester, 'world-outage');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one that is over leads to all of its kind; a solar storm is on no map', (tester) async {
    tapped = {'id': 'long gone', 'kind': 'storm', 'picture': picture()};
    await home(tester);
    expect(find.text('Storms'), findsOneWidget);
    expect(find.text('Cyclone Odette'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    tapped = {'id': 'g:4', 'kind': 'solar', 'picture': picture()};
    await home(tester);
    expect(find.text('Severe solar storm (G4)'), findsOneWidget);
    expect(find.text('Show on the map'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an older picture never takes the place of a newer one', (tester) async {
    final feed = WorldFeed(prefs: await SharedPreferences.getInstance(), gate: NetworkGate());
    addTearDown(feed.dispose);
    feed.offer(picture());
    final now = feed.picture!.now;
    feed
      ..offer(jsonEncode(body))
      ..offer('{}');
    expect(feed.picture!.now, now);
  });

  testWidgets('Settings adds it, or says how', (tester) async {
    tester.view
      ..physicalSize = const Size(360, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await ownLetters(tester);
    final settings = await AppSettings.load();
    final hazards = HazardRepository.sandbox(deviceId: 'me');
    addTearDown(hazards.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<HazardRepository>.value(value: hazards),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery.withClampedTextScaling(minScaleFactor: 1.3, child: child!),
          home: SettingsScreen(mapCenter: () => const LatLng(0, 0), onShowWelcome: () {}, openMap: () async => null),
        ),
      ),
    );
    await tester.pump();
    await photo(tester, 'world-settings');
    await tester.tap(find.text('World watch'));
    await tester.pump();
    expect(calls.map((c) => c.method), containsAll(['canAdd', 'add']));
    expect(find.byType(SnackBar), findsNothing);
    canAdd = false;
    await tester.tap(find.text('World watch'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('choose Widgets'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

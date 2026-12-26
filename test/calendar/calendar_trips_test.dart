import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/calendar/calendar_trips.dart';
import 'package:holdfast/calendar/calendar_view.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/notify/notifications.dart';
import 'package:holdfast/places/saved_places.dart';
import 'package:holdfast/regions/region_files.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/routing/router.dart' show TravelMode;
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/trip/app_trip.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../areas/area_fakes.dart';
import '../photo.dart';
import '../routing/pack_builder.dart';

/// The app's side of "Tell me when to leave", with an Android and a calendar
/// that are made up here, and one road that runs north through Tokyo.
void main() {
  const channel = MethodChannel('holdfast/calendar');
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late List<Map<String, Object>> events;
  late bool allowed, on, exact;
  late List<MethodCall> calls;
  late CalendarTrips calendar;
  late AppTrip trip;

  Map<String, Object> event(String title, String place, Duration ahead) => {
    'key': '$title:$place',
    'title': title,
    'place': place,
    'begin': DateTime.now().add(ahead).millisecondsSinceEpoch,
  };

  Future<void> start(WidgetTester tester, {bool home = true}) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'turnOn') on = allowed;
      if (call.method == 'turnOff') on = false;
      return switch (call.method) {
        'state' || 'turnOn' || 'turnOff' => {'on': on, 'exact': exact},
        'appointments' => events,
        _ => null,
      };
    });
    final folder = Directory.systemTemp.createTempSync('holdfast');
    addTearDown(() => folder.deleteSync(recursive: true));
    final pack = PackBuilder()..shared = {};
    pack.edge(pack.vertex(35.60, 139.69), pack.vertex(35.76, 139.69), name: 'Long Road');
    final streets = File('${folder.path}/streets')..writeAsBytesSync(pack.build());
    String place(String kind, String name, double lat) => jsonEncode({'kind': kind, 'name': name, 'lat': lat, 'lon': 139.69});
    SharedPreferences.setMockInitialValues({
      'savedPlaces': [if (home) place('home', 'Home', 35.62), place('work', 'Office', 35.70), place('other', 'Café', 35.625)],
      'savedAreas':
          '{"areas": [{"id": "area-1", "name": "Tokyo", "lat": 35.68, "lon": 139.69, "km": 50, '
          '"squares": ["9-454-201"], "wanted": false, "bytes": 1010}], '
          '"squares": {"9-454-201": "2026-12-24T00:00:00.000Z"}, "parts": {}, "overview": true}',
      'activeRegion': 'area-1',
    });
    final files = FakeFiles()..streetsIn = streets.path;
    await files.download(
      regionId: '9-454-201',
      basemap: Uri(),
      pois: Uri(),
      packs: {SidePack.routing: Uri()},
      onProgress: (_, _) {},
      cancel: DownloadCancel(),
    );
    final regions = RegionStore(files: files, client: MockClient((_) async => http.Response('', 503)));
    await tester.runAsync(regions.load);
    final prefs = await SharedPreferences.getInstance(), hazards = HazardRepository.sandbox(deviceId: 'me');
    final locator = DeviceLocator();
    trip = AppTrip(regions: regions, hazardRepo: hazards, settings: await AppSettings.load(), locator: locator);
    calendar = CalendarTrips(prefs: prefs, trip: trip, saved: SavedPlaces.from(prefs), locator: locator);
    addTearDown(() {
      calendar.dispose();
      trip.dispose();
      hazards.dispose();
      regions.dispose();
    });
    await tester.pump();
  }

  setUp(() {
    events = [];
    allowed = exact = true;
    on = false;
  });

  Map<Object?, Object?> plannedFor(String title) => (calls.lastWhere((c) => c.method == 'planned').arguments as List)
      .cast<Map<Object?, Object?>>()
      .singleWhere((way) => '${way['key']}'.startsWith(title));

  AppointmentTrip? opened;
  Future<void> show(WidgetTester tester, {double letters = 1, Size size = const Size(400, 860), ThemeData? theme}) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = letters;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      Provider<Notifications>.value(
        value: const NoNotifications(),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme ?? AppTheme.light(),
          home: Scaffold(
            body: ListView(
              children: [
                CalendarSettings(calendar: calendar),
                const Divider(),
                NextAppointments(calendar: calendar, onOpen: (trip) => opened = trip),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the way to each is worked out from home, and Android told', (tester) async {
    events = [
      event('Meeting', 'Office', const Duration(hours: 3)),
      event('Coffee', 'Café', const Duration(hours: 5)),
      event('Party', 'Nowhere Hall', const Duration(hours: 6)),
    ];
    on = true;
    await start(tester);
    await tester.runAsync(calendar.look);
    final [meeting, coffee, party] = calendar.trips;
    expect(meeting.by, TravelMode.car);
    expect(meeting.travel!.inMinutes, inInclusiveRange(5, 30), reason: 'nine kilometres');
    expect(coffee.by, TravelMode.walk);
    expect(party.to, isNull);
    expect(plannedFor('Meeting'), containsPair('from', 'home'));
    expect(plannedFor('Meeting'), containsPair('minutes', (meeting.travel!.inSeconds / 60).ceil()));
    expect(plannedFor('Coffee')['by'], 'walk');
    expect(plannedFor('Party').keys, ['key', 'begin'], reason: 'known to be unknown');
    expect(trip.directions.isOpen, isFalse, reason: 'nobody asked to go anywhere');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('nobody is told to leave for where they are', (tester) async {
    events = [event('Dinner', 'Home', const Duration(hours: 3))];
    on = true;
    await start(tester);
    await tester.runAsync(calendar.look);
    expect(calendar.trips.single.isThere, isTrue);
    expect(plannedFor('Dinner').containsKey('minutes'), isFalse);
    await show(tester);
    expect(find.textContaining('Right by home'), findsWidgets);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a trip that is open stays as it is', (tester) async {
    events = [event('Meeting', 'Office', const Duration(hours: 3))];
    on = true;
    await start(tester);
    await tester.runAsync(() => trip.openDirections(calendar.saved.others.single.at, 'Café', viewCenter: calendar.saved.home!.at));
    final plan = trip.directions.plan;
    expect(plan, isNotNull);
    await tester.runAsync(calendar.look);
    expect(calendar.trips.single.travel, isNotNull);
    expect(trip.directions.plan, same(plan));
    expect(trip.directions.destinationLabel, 'Café');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('with no idea where you leave from there is no reminder, but the place', (tester) async {
    events = [event('Meeting', 'Office', const Duration(hours: 3))];
    on = true;
    await start(tester, home: false);
    await tester.runAsync(calendar.look);
    expect(calendar.trips.single.to!.label, 'Office');
    expect(plannedFor('Meeting').containsKey('minutes'), isFalse);
    await show(tester);
    expect(find.textContaining('Set Home in the search'), findsWidgets);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('is off at first, asks, and forgets when it is switched off', (tester) async {
    await start(tester);
    await tester.pump(const Duration(seconds: 7));
    expect(calls.map((c) => c.method), everyElement('state'), reason: 'the calendar is nobody’s business until then');
    await show(tester);
    allowed = false;
    await tester.tap(find.text('Tell me when to leave'));
    await tester.pumpAndSettle();
    expect(find.textContaining('may not read your calendar'), findsOneWidget);
    expect(calendar.on, isFalse);

    allowed = true;
    events = [event('Meeting', 'Office', const Duration(hours: 3))];
    await tester.tap(find.text('Tell me when to leave'));
    // Files are read for real, and what waits for them goes on here.
    for (var i = 0; i < 20 && calendar.trips.isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    expect(find.text('Meeting'), findsNWidgets(2));
    // There are none in tests. It lies over the list until it goes.
    expect(find.textContaining('Notifications are off'), findsOneWidget);
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Meeting').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Meeting').last);
    expect((opened!.to!.label, opened!.by), ('Office', TravelMode.car), reason: 'the way that was counted');
    await tester.ensureVisible(find.text('Tell me when to leave'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tell me when to leave'));
    await tester.pumpAndSettle();
    expect(find.text('Meeting'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final (look, size, letters, theme) in [
    ('small', const Size(360, 640), 1.3, AppTheme.light()),
    ('phone', const Size(400, 860), 1.0, AppTheme.dark()),
  ]) {
    testWidgets('says what it knows and what it doesn’t ($look)', (tester) async {
      events = [
        event('Meeting about the new building', 'Office', const Duration(hours: 3)),
        event('Party', 'Nowhere Hall', const Duration(hours: 6)),
      ];
      on = true;
      exact = false;
      await start(tester);
      await tester.runAsync(calendar.look);
      await ownLetters(tester);
      await show(tester, size: size, letters: letters, theme: theme);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('min by car, leave by'), findsWidgets);
      if (look == 'phone') expect(find.textContaining('“Nowhere Hall”'), findsOneWidget);
      expect(find.text('Allow exact reminders'), findsOneWidget);
      await photo(tester, 'calendar-$look');
      debugDefaultTargetPlatformOverride = null;
    });
  }
}

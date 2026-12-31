import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/globe/globe_look.dart';
import 'package:holdfast/centre/globe/globe_marks.dart';
import 'package:holdfast/centre/world_event.dart';
import 'package:holdfast/centre/world_feed.dart';
import 'package:holdfast/centre/world_lines.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/weather/alert_ready.dart';
import 'package:holdfast/weather/weather_service.dart';
import 'package:holdfast/weather/weather_view.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo.dart';

final _now = DateTime.utc(2026, 12, 31, 14);
const _ottawa = LatLng(45.42, -75.7), _sarnia = LatLng(42.97, -82.4);
const _ohio = LatLng(41.5, -83.2), _london = LatLng(51.5, -0.1), _edmonton = LatLng(53.55, -113.49);

/// What the server says, [checked] minutes ago.
WorldPicture _picture(int warnings, {int? checked = 1}) => WorldPicture.fromJson(_answer(warnings, _now, checked));

Map<String, Object?> _answer(int warnings, DateTime now, int? checked) => {
  'now': now.toIso8601String(),
  'from': now.subtract(const Duration(days: 7)).toIso8601String(),
  'sources': [
    {
      'name': 'U.S. National Weather Service, for the authorities around each plant',
      'kinds': ['nuclear'],
      if (checked != null) 'ok': now.subtract(Duration(minutes: checked)).toIso8601String(),
    },
  ],
  'events': [
    for (var i = 0; i < warnings; i++)
      {
        'id': 'nuclear:$i', 'kind': 'nuclear', 'name': 'Ohio', 'lat': 41.5, 'lon': -83.2, 'level': 3, //
        'from': now.subtract(const Duration(minutes: 40)).toIso8601String(),
        'at': now.toIso8601String(),
        'facts': {
          'what': 'Nuclear power plant warning',
          'area': 'Ottawa, OH',
          'until': now.add(const Duration(hours: 6)).toIso8601String(),
        },
      },
  ],
};

Map<String, Object?> _alert(String event) => {
  'geometry': null,
  'properties': {
    'event': event,
    'status': 'Actual',
    'messageType': 'Alert',
    'onset': DateTime.now().toUtc().subtract(const Duration(hours: 1)).toIso8601String(),
    'ends': DateTime.now().toUtc().add(const Duration(hours: 6)).toIso8601String(),
    'severity': 'Severe',
    'urgency': 'Expected',
    'response': 'Shelter',
    'areaDesc': 'Ottawa, OH',
    'instruction': 'Go inside and close all doors and windows.',
    'description': 'Local officials ask everybody within ten miles to stay inside.',
  },
};

void main() {
  test('what it says, and that a mark is no spot on a street map', () {
    final event = eventsOf(_picture(1), WorldKind.nuclear).single;
    expect(event.title, 'Nuclear power plant warning, Ohio');
    expect(event.detail, 'For Ottawa, OH, until 31 Dec 20:00 UTC, or longer');
    expect(event.when(_now), 'Began 40 minutes ago');
    expect(event.isUrgent(_now), isTrue);
    expect(event.isPlace, isFalse, reason: 'the middle of a county is not the plant');
    expect(MarkScene.of(event), MarkScene.nuclear);
  });

  test('none is only ever none in the United States', () {
    expect(stationsStatus(_picture(0), _now), 'No warnings out in the United States. Checked 1 minute ago');
    expect(
      stationsStatus(_picture(0, checked: 90), _now),
      startsWith('There were no warnings out in the United States'),
    );
    expect(stationsStatus(_picture(0, checked: null), _now), contains('Not known yet'));
    expect(stationsStatus(null, _now), contains('Only for the United States so far'));
    expect(stationsStatus(_picture(2), _now), startsWith('Nuclear power plant warning, Ohio, and 1 more'));
  });

  group('where you are', () {
    late AppSettings settings;
    late WeatherAlerts weather;
    late List<Map<String, Object?>> alerts;
    late List<Uri> asked;

    Future<void> start(WidgetTester tester, {LatLng at = _ohio, bool canada = false}) async {
      asked = [];
      final gate = NetworkGate();
      weather = WeatherAlerts(
        prefs: await SharedPreferences.getInstance(),
        settings: settings,
        gate: gate,
        alertReady: canada
            ? AlertReady(
                prefs: await SharedPreferences.getInstance(),
                settings: settings,
                gate: gate,
                service: AlertReadyService(client: MockClient((_) async => http.Response('', 503))),
              )
            : null,
        service: WeatherService(
          client: MockClient((r) async {
            asked.add(r.url);
            return http.Response(jsonEncode({'features': alerts}), 200);
          }),
        ),
      );
      addTearDown(weather.dispose);
      weather.want(at);
      await tester.pump(const Duration(seconds: 2));
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = await AppSettings.load();
      alerts = [_alert('Winter Storm Warning'), _alert('Nuclear Power Plant Warning')];
    });

    testWidgets('it is no weather, and comes first of all', (tester) async {
      await start(tester);
      expect(weather.weatherAt(_ohio).map((a) => a.name), ['Winter storm warning']);
      expect(weather.nuclearAt(_ohio).map((a) => a.name), ['Nuclear power plant warning']);
      expect(weather.at(_ohio).map((a) => a.name), ['Nuclear power plant warning', 'Winter storm warning']);
      expect(weather.takeNews(_ohio)?.name, 'Nuclear power plant warning');
      final now = DateTime.now();
      expect(nuclearStatus(weather, _ohio, now), startsWith('Nuclear power plant warning. Checked'));
      expect(weatherStatus(weather, _ohio, now), startsWith('Winter storm warning. Checked'));
      expect(nuclearStatus(weather, _london, now), 'Only for Canada and the United States so far.');
    });

    testWidgets('each has a switch, and the new one follows the old until it is chosen', (tester) async {
      settings.weatherAlerts = false;
      expect(settings.nuclearAlerts, isFalse, reason: 'who asked for no questions gets none');
      await start(tester);
      expect(asked, isEmpty);
      settings.nuclearAlerts = true;
      weather.want(_ohio);
      await tester.pump(const Duration(seconds: 2));
      expect(asked, hasLength(1));
      expect(weather.at(_ohio).map((a) => a.name), ['Nuclear power plant warning']);
      settings
        ..weatherAlerts = true
        ..nuclearAlerts = false;
      expect(weather.at(_ohio).map((a) => a.name), ['Winter storm warning']);
      expect(nuclearStatus(weather, _ohio, DateTime.now()), 'Off in Settings.');
    });

    testWidgets('by the border the American "none" is not one for Canada', (tester) async {
      alerts = [];
      for (final place in [_sarnia, _ottawa, _edmonton]) {
        // Canada's list hasn't answered (see alert_ready_test.dart for when it does).
        await start(tester, at: place, canada: true);
        expect(nuclearStatus(weather, place, DateTime.now()), 'Not checked yet.');
      }
      await start(tester);
      expect(nuclearStatus(weather, _ohio, DateTime.now()), 'None here. Checked just now.');
    });

    testWidgets('with the weather off only the American service is asked, and its answer is enough', (tester) async {
      settings
        ..weatherAlerts = false
        ..nuclearAlerts = true;
      await start(tester, at: _ottawa);
      expect(asked.map((u) => u.host), ['api.weather.gov']);
      expect(nuclearStatus(weather, _ottawa, DateTime.now()), startsWith('Nuclear power plant warning. Checked'));
      expect(weather.weatherAt(_ottawa), isEmpty);
    });

    for (final (name, size, letters, look) in [
      ('phone', const Size(400, 860), 1.0, AppTheme.light()),
      ('small', const Size(360, 640), 1.3, AppTheme.dark()),
    ]) {
      void hold(WidgetTester tester) {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = letters;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }

      testWidgets('the alerts are in parts, the plant before the snow ($name)', (tester) async {
        hold(tester);
        await ownLetters(tester);
        await start(tester);
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: look,
            home: Scaffold(
              body: SafeArea(
                child: WeatherSheet(weather: weather, place: _ohio, now: DateTime.now()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final plant = tester.getTopLeft(find.text('Nuclear power stations')).dy;
        expect(tester.getTopLeft(find.text('Weather alerts', skipOffstage: false)).dy, greaterThan(plant));
        expect(find.text('Go inside and close all doors and windows.'), findsOneWidget, reason: 'it is open');
        expect(tester.takeException(), isNull);
        await photo(tester, 'stations-alerts-$name');
      });

      testWidgets('the page of them says what it doesn’t know ($name)', (tester) async {
        hold(tester);
        await ownLetters(tester);
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: look,
            home: Scaffold(
              body: SafeArea(
                child: WorldSheet(kind: WorldKind.nuclear, picture: _picture(name == 'phone' ? 1 : 0), now: _now),
              ),
            ),
          ),
        );
        expect(find.textContaining('Holdfast knows nothing', skipOffstage: false), findsOneWidget);
        expect(tester.takeException(), isNull);
        await photo(tester, 'stations-world-$name');
      });
    }

    testWidgets('the line in the list opens the warning for here, or else the page of the world', (tester) async {
      final now = DateTime.now();
      final feed = WorldFeed(
        prefs: await SharedPreferences.getInstance(),
        gate: NetworkGate(),
        client: MockClient((_) async => http.Response(jsonEncode(_answer(0, now, 1)), 200)),
      );
      addTearDown(feed.dispose);
      await tester.runAsync(feed.refresh);
      await start(tester);
      Future<void> tile(LatLng place, {bool elsewhere = true}) async {
        await tester.pumpWidget(
          ChangeNotifierProvider<WorldFeed?>.value(
            value: feed,
            child: MaterialApp(
              home: Scaffold(
                body: StationsTile(key: ValueKey(place), weather: weather, place: place, elsewhere: elsewhere),
              ),
            ),
          ),
        );
        await tester.pump();
      }

      await tile(_ohio);
      expect(find.text('Nuclear power plant warning for this place'), findsOneWidget);
      await tester.tap(find.text('Nuclear power stations'));
      await tester.pumpAndSettle();
      expect(find.byType(WeatherSheet), findsOneWidget);
      Navigator.pop(tester.element(find.byType(WeatherSheet)));
      await tester.pumpAndSettle();

      await tile(_london);
      expect(find.textContaining('No warnings out in the United States'), findsOneWidget);
      await tester.tap(find.text('Nuclear power stations'));
      await tester.pumpAndSettle();
      expect(find.byType(WorldSheet), findsOneWidget);
      Navigator.pop(tester.element(find.byType(WorldSheet)));
      await tester.pumpAndSettle();

      // A drill is only about its own map.
      await tile(_london, elsewhere: false);
      expect(find.text('None here'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });
  });

  testWidgets('its mark on the globe', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: CustomPaint(painter: _Marks(), size: const Size(800, 600)),
      ),
    );
    await photo(tester, 'stations-mark');
  });
}

class _Marks extends CustomPainter {
  @override
  void paint(ui.Canvas canvas, Size size) {
    for (final (row, (look, sea)) in const [
      (GlobeLook.dusk, Color(0xFF0B2B38)),
      (GlobeLook.day, Color(0xFFBFE3EC)),
      (GlobeLook.night, Color(0xFF100404)),
    ].indexed) {
      canvas.drawRect(Rect.fromLTWH(0, row * 200, 800, 200), Paint()..color = sea);
      for (var i = 0; i < 4; i++) {
        paintMark(canvas, MarkScene.nuclear, Offset(110 + i * 170, row * 200 + 150), 60, i / 8, look);
      }
      paintMark(canvas, MarkScene.nuclear, Offset(760, row * 200 + 120), 16, 0.14, look);
    }
  }

  @override
  bool shouldRepaint(_Marks old) => false;
}

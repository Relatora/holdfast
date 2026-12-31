import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/car_text.dart';
import 'package:holdfast/deck/time_dial.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/home/home_deck.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/outlook/outlook_text.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/weather/weather_alert.dart';
import 'package:holdfast/weather/weather_service.dart';
import 'package:holdfast/weather/weather_view.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo.dart';

final _samples = jsonDecode(File('test/weather/samples.json').readAsStringSync()) as Map<String, dynamic>;
const _here = LatLng(30.62, -85.66);
final _now = DateTime(2026, 12, 23, 9);
String _clock(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';

WeatherAlert _alert(String name, {AlertLevel level = AlertLevel.note, int from = -1, int until = 30}) => WeatherAlert(
  key: name,
  source: AlertSource.nws,
  name: name,
  level: level,
  from: _now.add(Duration(hours: from)),
  until: _now.add(Duration(hours: until)),
  advice: 'Stay indoors.',
  text: 'It will blow.',
  area: 'Washington, Bay, Holmes, Jackson, Leon',
);

void main() {
  Future<void> deck(
    WidgetTester tester,
    List<WeatherAlert> alerts, {
    List<Hazard> hazards = const [],
    Duration? age,
    VoidCallback? onWeather,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: settings,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: HomeDeck(
                outlook: outlookFor(_here, hazards, now: _now),
                place: _here,
                here: true,
                dial: 0,
                onDial: (_) {},
                hasMap: true,
                hasPlaces: true,
                onWayOut: () {},
                onNearest: () {},
                onReport: () {},
                onHazards: () {},
                onGetMap: () {},
                weather: alerts,
                weatherAge: age,
                onWeather: onWeather,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets('a mild alert is a line, and the panel stays clear', (tester) async {
    var opened = 0;
    await deck(tester, [_alert('Wind advisory')], onWeather: () => opened++);
    expect(find.text('All clear around you'), findsOneWidget);
    await tester.tap(find.textContaining('Wind advisory until 3:00'));
    expect(opened, 1);
  });

  testWidgets('a grave one is the headline, and offers no way out', (tester) async {
    var opened = 0;
    await deck(tester, [
      _alert('Tornado warning', level: AlertLevel.act),
      _alert('Flood watch'),
    ], onWeather: () => opened++);
    expect(find.text('Tornado warning where you are'), findsOneWidget);
    expect(find.textContaining('Stay indoors.'), findsOneWidget);
    expect(find.textContaining('Tornado warning until'), findsNothing, reason: 'not said twice');
    expect(find.textContaining('Flood watch until'), findsOneWidget);
    expect(find.text('Way out'), findsNothing);
    await tester.tap(find.text('Tornado warning where you are'));
    expect(opened, 1);
  });

  testWidgets('a nuclear plant warning leads, over a storm of the same colour', (tester) async {
    await ownLetters(tester);
    await deck(tester, [
      _alert('Severe thunderstorm warning', level: AlertLevel.act),
      _alert('Nuclear power plant warning', level: AlertLevel.act, from: 0),
      _alert('Wind advisory'),
    ]);
    expect(find.text('Nuclear power plant warning where you are'), findsOneWidget);
    expect(find.textContaining('Severe thunderstorm warning until'), findsOneWidget, reason: 'the storm is still said');
    await photo(tester, 'grave-alert');
  });

  testWidgets('a hazard here keeps the headline, its way out and the weather line', (tester) async {
    final fire = Hazard(
      id: 'f',
      type: HazardType.roadBlocked,
      severity: HazardSeverity.high,
      latitude: _here.latitude,
      longitude: _here.longitude,
      reportedAt: _now,
      reportedBy: 'x',
      description: '',
    );
    await deck(tester, [_alert('High wind warning', level: AlertLevel.serious)], hazards: [fire]);
    expect(find.text('Way out'), findsOneWidget);
    expect(find.textContaining('High wind warning until'), findsOneWidget);
  });

  testWidgets('many are counted, and old ones say so', (tester) async {
    await deck(tester, [
      for (final n in ['Wind advisory', 'Flood watch', 'Surf advisory', 'Fog advisory']) _alert(n),
    ], age: const Duration(hours: 3));
    expect(find.textContaining('Wind advisory'), findsOneWidget);
    expect(find.text('3 more weather alerts'), findsOneWidget);
    expect(find.text('Weather alerts last checked 3 h ago'), findsOneWidget);
  });

  test('the dial\'s rim shows when it is on', () {
    final rim = skyRim(null, _now, alerts: [_alert('Tornado warning', level: AlertLevel.act, from: 2, until: 3)]);
    expect(rim.map((s) => s.tone), [DialTone.clear, DialTone.now, DialTone.clear]);
    expect(skyRim(null, _now, alerts: [_alert('Wind advisory')]).single.tone, DialTone.clear);
  });

  group('the list and the sheet', () {
    late WeatherAlerts weather;
    late NetworkGate gate;
    late AppSettings settings;
    late DateTime now;
    var features = <Object?>[];

    Future<void> set(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      settings = await AppSettings.load();
      gate = NetworkGate();
      now = DateTime.now();
      weather = WeatherAlerts(
        prefs: await SharedPreferences.getInstance(),
        settings: settings,
        gate: gate,
        clock: () => now,
        service: WeatherService(
          client: MockClient((_) async => http.Response(jsonEncode({'features': features}), 200)),
        ),
      );
      addTearDown(weather.dispose);
    }

    testWidgets('tells "none" from "nobody has looked"', (tester) async {
      features = [];
      await set(tester);
      expect(weatherStatus(weather, _here, now), 'Not checked yet.');
      expect(weatherStatus(weather, const LatLng(37, -3.8), now), 'Only for Canada and the United States so far.');
      weather.want(_here);
      await tester.pump(const Duration(seconds: 2));
      expect(weatherStatus(weather, _here, now), 'None here. Checked just now.');
      gate.online = false;
      now = now.add(const Duration(hours: 3));
      expect(weatherStatus(weather, _here, now), 'Last checked 3 h ago. That needs a connection.');
      settings.weatherAlerts = false;
      expect(weatherStatus(weather, _here, now), 'Off in Settings.');
    });

    for (final (name, theme) in [('dusk', AppTheme.dark()), ('night vision', AppTheme.nightVision())]) {
      testWidgets('the sheet has the alert in full, at large text too ($name)', (tester) async {
        final soon = DateTime.now().toUtc();
        features = [
          for (final f in _samples['nws']['features'] as List)
            {
              ...f as Map<String, dynamic>,
              'geometry': null,
              'properties': {
                ...f['properties'] as Map<String, dynamic>,
                'onset': soon.toIso8601String(),
                'ends': soon.add(const Duration(hours: 9)).toIso8601String(),
              },
            },
        ];
        await set(tester);
        weather.want(_here);
        await tester.pump(const Duration(seconds: 2));
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.8;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: WeatherSheet(weather: weather, place: _here, now: now),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('What to do'), findsOneWidget);
        expect(find.text('Open weather.gov'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.textContaining('Data source: the US National Weather Service.'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        expect(tester.takeException(), isNull);
      });
    }
  });

  test('every kind of alert fits the car\'s card', () {
    final names = {
      for (final n in _samples['names']['nws'] as List) n as String,
      for (final n in _samples['names']['canada'] as List) n as String,
      'Tornado Warning',
      'Tornado Emergency',
      'Extreme Wind Warning',
      'Snow Squall Warning',
      'Storm Surge Warning',
      'Hurricane Force Wind Warning',
      'Tropical Storm Warning',
      'Evacuation - Immediate',
      'Civil Danger Warning',
      'Nuclear Power Plant Warning',
      'Hazardous Materials Warning',
      'Radiological Hazard Warning',
      'Tsunami Warning',
      'severe thunderstorm warning',
      'Extreme Heat Warning',
      'Hydrologic Outlook',
      // Canada's own, from Alert Ready.
      'Nuclear power station alert',
      'Radiological hazard',
      'Hazardous materials',
      'Landline phone service disrupted in the county',
    };
    const clear = Statement('All clear around you', '', OutlookState.clear);
    for (final name in names) {
      final plain = '${name[0].toUpperCase()}${name.substring(1).toLowerCase()}';
      for (final (from, until) in [(-1, 5), (2, 40)]) {
        final alert = _alert(plain, level: AlertLevel.act, from: from, until: until);
        final says = withWeatherForCar(clear, alert, now: _now, clock: (t) => '12:${_clock(t).split(':').last} PM');
        expect(says.headline.length, lessThanOrEqualTo(carLineLength), reason: says.headline);
        expect(carLines(says.detail), lessThanOrEqualTo(carDetailLines), reason: says.detail);
        expect(says.detail, isNotEmpty);
      }
    }
    final says = withWeatherForCar(
      clear,
      _alert('Severe thunderstorm warning', level: AlertLevel.act, until: 2),
      now: _now,
      clock: _clock,
    );
    expect(says.headline, 'Severe thunderstorm');
    expect(says.detail, 'Warning until 11:00. Get into a solid building.');
    String advice(String name) => withWeatherForCar(
      clear,
      _alert(name, level: AlertLevel.act),
      now: _now,
      clock: _clock,
    ).detail;
    expect(advice('Chemical hazard'), contains('Windows up, fan off.'));
    expect(advice('911 service'), contains('Take care on the road.'), reason: 'no ice in it');
    expect(alertIcon(_alert('911 service')), Icons.campaign_rounded);
    expect(alertIcon(_alert('Ice storm warning')), Icons.ac_unit_rounded);
  });

  testWidgets('an emergency that is not the weather leads the panel, and is not called the weather', (tester) async {
    await ownLetters(tester);
    WeatherAlert canadian(String name, AlertLevel level) => WeatherAlert(
      key: name,
      source: AlertSource.alertReady,
      name: name,
      level: level,
      from: _now.subtract(const Duration(hours: 1)),
      until: _now.add(const Duration(hours: 5)),
      advice: 'Get inside. Shut the windows and turn off the air conditioning.',
    );
    await deck(tester, [
      canadian('Chemical hazard', AlertLevel.act),
      canadian('Silver alert', AlertLevel.note),
      canadian('AMBER alert', AlertLevel.note),
      canadian('Missing person', AlertLevel.note),
    ]);
    expect(find.textContaining('Chemical hazard'), findsWidgets);
    expect(find.text('2 more alerts'), findsOneWidget);
    await photo(tester, 'ready-panel');
  });

  test('on the road only "take shelter" is said', () {
    expect(shelterNow([_alert('Blizzard warning', level: AlertLevel.serious)], _now), isNull);
    expect(shelterNow([_alert('Tornado warning', level: AlertLevel.act, from: 1)], _now), isNull);
    expect(shelterNow([_alert('Tornado warning', level: AlertLevel.act)], _now), isNotNull);
  });
}

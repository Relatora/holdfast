import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/weather/weather_alert.dart';
import 'package:holdfast/weather/weather_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _florida = LatLng(30.62255, -85.66123);
const _ottawa = LatLng(45.42153, -75.69719); // near enough the US to ask both
const _edmonton = LatLng(53.5461, -113.4937);

Map<String, Object?> _tornado({String response = 'Shelter', String code = 'NEW'}) => {
  'geometry': null,
  'properties': {
    'event': 'Tornado Warning',
    'onset': '2026-12-23T14:00:00Z',
    'ends': '2026-12-23T20:00:00Z',
    'severity': 'Extreme',
    'urgency': 'Immediate',
    'response': response,
    'messageType': 'Alert',
    'areaDesc': 'Washington, FL',
    'instruction': 'Take cover now.',
    'parameters': {
      'VTEC': ['/O.$code.KTAE.TO.W.0062.261223T1416Z-261223T1715Z/'],
    },
  },
};

http.Response _answer(List<Object?> features) => http.Response(jsonEncode({'features': features}), 200);

void main() {
  late SharedPreferences prefs;
  late AppSettings settings;
  late NetworkGate gate;
  late DateTime now;
  late List<Uri> asked;
  late http.Response Function(Uri) answers;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    settings = await AppSettings.load();
    gate = NetworkGate();
    now = DateTime.utc(2026, 12, 23, 15);
    asked = [];
    answers = (_) => _answer([_tornado()]);
  });

  WeatherAlerts weather() => WeatherAlerts(
    prefs: prefs,
    settings: settings,
    gate: gate,
    clock: () => now,
    service: WeatherService(
      client: MockClient((r) async {
        asked.add(r.url);
        return answers(r.url);
      }),
    ),
  );

  /// Looks at [place] long enough for an answer.
  Future<void> look(WidgetTester tester, WeatherAlerts w, LatLng place) async {
    w.want(place);
    await tester.pump(const Duration(seconds: 2));
  }

  test('each service hears only from places it covers', () {
    Set<AlertSource> at(double lat, double lon) => WeatherService.sourcesFor(LatLng(lat, lon));
    expect(at(30.6, -85.7), {AlertSource.nws});
    expect(at(53.5, -113.5), {AlertSource.canada});
    expect(at(45.4, -75.7), {AlertSource.nws, AlertSource.canada});
    expect(at(61.2, -149.9), {AlertSource.nws}, reason: 'Anchorage');
    expect(at(21.3, -157.9), {AlertSource.nws}, reason: 'Honolulu');
    expect(at(37.0, -3.8), isEmpty, reason: 'Spain');
  });

  testWidgets('asks about a rounded place, once', (tester) async {
    final w = weather();
    addTearDown(w.dispose);
    await look(tester, w, _florida);
    expect(asked.single.host, 'api.weather.gov');
    expect(asked.single.queryParameters['point'], '30.62,-85.66', reason: 'never the exact place');
    expect(w.at(_florida).single.name, 'Tornado warning');
    expect(w.checkedAt(_florida).check, AlertCheck.known);
    await look(tester, w, _florida);
    expect(asked, hasLength(1));
    now = now.add(const Duration(minutes: 6));
    await look(tester, w, _florida);
    expect(asked, hasLength(2), reason: 'five minutes later it is time again');
  });

  testWidgets('asks nothing offline or switched off, and keeps what it knew', (tester) async {
    final first = weather();
    await look(tester, first, _florida);
    first.dispose();

    gate.online = false;
    final w = weather();
    addTearDown(w.dispose);
    now = now.add(const Duration(hours: 1));
    await look(tester, w, _florida);
    expect(asked, hasLength(1));
    expect(w.at(_florida).single.name, 'Tornado warning', reason: 'it runs until eight');
    expect(w.checkedAt(_florida).check, AlertCheck.unknown, reason: 'an hour old says nothing about now');
    now = now.add(const Duration(hours: 5));
    expect(w.at(_florida), isEmpty, reason: 'it is over');

    gate.online = true;
    settings.weatherAlerts = false;
    await look(tester, w, _florida);
    expect(asked, hasLength(1));
  });

  testWidgets('a service that fails is not "no alerts"', (tester) async {
    answers = (url) => url.host == 'api.weather.gov' ? _answer([]) : http.Response('down', 503);
    final w = weather();
    addTearDown(w.dispose);
    await look(tester, w, _ottawa);
    expect(asked, hasLength(2));
    expect(w.checkedAt(_ottawa).check, AlertCheck.unknown);
    // It is asked again in a minute; the one that answered is left alone.
    now = now.add(const Duration(seconds: 70));
    answers = (_) => _answer([]);
    await look(tester, w, _ottawa);
    expect(asked.last.host, 'api.weather.gc.ca');
    expect(asked, hasLength(3));
    expect(w.checkedAt(_ottawa).check, AlertCheck.known);
  });

  testWidgets('"out of bounds" is an answer: not in the US', (tester) async {
    answers = (url) => url.host == 'api.weather.gov'
        ? http.Response(jsonEncode({'status': 400, 'detail': 'Parameter "point" is invalid: out of bounds'}), 400)
        : _answer([]);
    final w = weather();
    addTearDown(w.dispose);
    await look(tester, w, _ottawa);
    expect(w.checkedAt(_ottawa).check, AlertCheck.known);
    expect(asked.firstWhere((u) => u.host == 'api.weather.gc.ca').queryParameters['bbox'], '-75.72,45.40,-75.68,45.44');
  });

  testWidgets('keeps up on the road', (tester) async {
    final w = weather();
    addTearDown(w.dispose);
    // A new position every second, at 30 m a second.
    for (var s = 0; s < 240; s++) {
      w.want(LatLng(_edmonton.latitude + s * 0.00027, _edmonton.longitude));
      now = now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }
    expect(asked.length, inInclusiveRange(3, 4), reason: 'about once a minute over 7 km');
  });

  testWidgets('tells of an alert once, whatever its updates', (tester) async {
    final w = weather();
    await look(tester, w, _florida);
    expect(w.takeNews(_florida)?.name, 'Tornado warning');
    expect(w.takeNews(_florida), isNull);
    answers = (_) => _answer([_tornado(code: 'CON')]);
    now = now.add(const Duration(minutes: 6));
    await look(tester, w, _florida);
    expect(w.takeNews(_florida), isNull);
    w.dispose();
    final again = weather();
    addTearDown(again.dispose);
    expect(again.at(_florida), isNotEmpty);
    expect(again.takeNews(_florida), isNull, reason: 'not even after a restart');
  });
}

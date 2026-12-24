import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/car_text.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/outlook/outlook_text.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/warning/warning.dart';
import 'package:holdfast/weather/solar_service.dart';
import 'package:holdfast/weather/solar_storm.dart';
import 'package:holdfast/weather/weather_alert.dart';
import 'package:holdfast/weather/weather_service.dart';
import 'package:holdfast/weather/weather_view.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What NOAA answered on 24 December 2026, in a weak storm.
final _real = jsonDecode(File('test/weather/solar_samples.json').readAsStringSync()) as Map<String, dynamic>;
final _then = DateTime.utc(2026, 12, 24, 2, 30);

const _sarnia = LatLng(42.97, -82.40), _yellowknife = LatLng(62.45, -114.37), _miami = LatLng(25.8, -80.2);

/// The same answer with other levels in it.
Map<String, Object?> _scales({int now = 0, List<int> days = const [0, 0, 0]}) => {
  for (final (i, g) in [now, ...days].indexed)
    '$i': {
      'DateStamp': '2026-12-${24 + (i == 0 ? 0 : i - 1)}',
      'TimeStamp': i == 0 ? '02:23:00' : '00:00:00',
      'G': {'Scale': '$g', 'Text': 'x'},
    },
};

SolarForecast _forecast({int now = 0, List<int> days = const [0, 0, 0]}) =>
    SolarForecast.parse(_scales(now: now, days: days))!;

String _clock(DateTime t) => '${t.toUtc().hour}:00';

void main() {
  test('magnetic latitude: America is nearer the pole than its maps say', () {
    expect(geomagneticLatitude(_sarnia), closeTo(52, 1));
    expect(geomagneticLatitude(const LatLng(51.5, -0.1)), closeTo(53, 1));
    expect(geomagneticLatitude(_miami), closeTo(35, 1));
    expect(geomagneticLatitude(const LatLng(-42.9, 147.3)), closeTo(50, 1), reason: 'the south has a pole too');
  });

  group('the real answer', () {
    final forecast = SolarForecast.parse(_real['scales'])!.withMessages(_real['alerts']);

    test('is read: a lull in a day with a weak storm, and why', () {
      expect(forecast.now, isNull);
      expect(forecast.at, DateTime.utc(2026, 12, 24, 2, 23));
      expect(forecast.days.map((d) => d.level), [StormLevel.g1, null, null]);
      expect(forecast.until, DateTime.utc(2026, 12, 24, 3));
      expect(forecast.cause, 'Anticipated arrival of a positive polarity coronal hole high speed stream');
    });

    test('is a line in the far north, and nothing in Sarnia', () {
      expect(solarAlerts(forecast, _sarnia, _then), isEmpty);
      final north = solarAlerts(forecast, _yellowknife, _then).single;
      expect(north.name, 'Minor solar storm (G1) expected');
      expect(north.level, AlertLevel.note);
      expect(north.until, DateTime.utc(2026, 12, 25), reason: 'forecasts are for a day');
      expect(solarStatus(forecast, const []), 'Minor storm (G1), too weak to matter here.');
    });

    test('with the storm on, it lasts as long as the day has one, or the warning says', () {
      DateTime until(List<int> days) => solarAlerts(
        SolarForecast.parse(_scales(now: 1, days: days))!.withMessages(_real['alerts']),
        _yellowknife,
        _then,
      ).single.until;
      expect(until([1, 0, 0]), DateTime.utc(2026, 12, 25), reason: 'one storm and not two');
      expect(until([0, 0, 0]), DateTime.utc(2026, 12, 24, 3));
    });

    test('survives being saved', () {
      final again = SolarForecast.fromJson(jsonDecode(jsonEncode(forecast.toJson())) as Map<String, dynamic>);
      expect(jsonEncode(again.toJson()), jsonEncode(forecast.toJson()));
    });
  });

  test('nonsense is no answer, not a quiet sun', () {
    for (final body in [
      null,
      'x',
      <String, Object?>{},
      {'0': 3},
      {
        '0': {
          'G': {'Scale': null},
        },
      },
    ]) {
      expect(SolarForecast.parse(body), isNull, reason: '$body');
    }
    expect(_forecast().withMessages('x').stormy, isFalse);
    expect(
      _forecast().withMessages([
        3,
        {'message': 'WARNING: Geomagnetic Valid To: soon UTC'},
      ]).until,
      isNull,
    );
  });

  test('each level reaches as far from the pole as NOAA says', () {
    List<String> whoSees(int g) => [
      for (final (name, at) in [('Yellowknife', _yellowknife), ('Sarnia', _sarnia), ('Miami', _miami)])
        if (solarAlerts(_forecast(now: g), at, _then).any((a) => !a.advice.startsWith('GPS'))) name,
    ];
    expect(whoSees(1), ['Yellowknife']);
    expect(whoSees(2), ['Yellowknife']);
    expect(whoSees(3), ['Yellowknife', 'Sarnia']);
    expect(whoSees(5), ['Yellowknife', 'Sarnia']);
    final far = solarAlerts(_forecast(now: 5), _miami, _then).single;
    expect(far.level, AlertLevel.note);
    expect(far.advice, contains('GPS'), reason: 'the satellites are over Miami as well');
  });

  test('a grave storm on its way: one alert for days on end, and time to get ready', () {
    final alerts = solarAlerts(_forecast(days: [0, 4, 4]), _sarnia, _then);
    final storm = alerts.single;
    expect(storm.name, 'Severe solar storm (G4) expected');
    expect(storm.level, AlertLevel.serious);
    expect((storm.from, storm.until), (DateTime.utc(2026, 12, 25), DateTime.utc(2026, 12, 27)));
    expect(firstSentences(storm.advice), startsWith('Get ready for a power cut.'));
    expect(storm.text, contains('Quebec'));
    // Once here it is still the same storm, so it isn't told of as another.
    expect(solarAlerts(_forecast(now: 4, days: [4, 0, 0]), _sarnia, _then).single.key, storm.key);
  });

  test('a weaker day inside a stronger storm adds nothing', () {
    expect(solarAlerts(_forecast(now: 5, days: [3, 0, 0]), _sarnia, _then).map((a) => a.name), [
      'Extreme solar storm (G5)',
    ]);
    expect(solarAlerts(_forecast(now: 3, days: [5, 0, 0]), _sarnia, _then).map((a) => a.name), [
      'Extreme solar storm (G5) expected',
      'Strong solar storm (G3)',
    ]);
  });

  test('the panel turns amber for it and never red; the big warning is for grave ones only', () {
    const clear = Statement('All clear around you', '', OutlookState.clear);
    WeatherAlert? lead(int g) => leadingAlert(solarAlerts(_forecast(now: g, days: [g, 0, 0]), _sarnia, _then), _then);
    expect(lead(3), isNull);
    final storm = lead(5);
    expect(shelterNow([storm!], _then), isNull);
    final says = withWeather(clear, storm, _then, now: _then, here: true, clock: _clock);
    expect(says.headline, 'Extreme solar storm (G5) where you are');
    expect(says.state, OutlookState.soon);

    List<Warning> warnings(int g) => warningsFor(
      Outlook(now: _then, threats: []),
      solarAlerts(_forecast(now: g), _sarnia, _then),
      isMine: (_) => false,
      direction: (_) => 'N',
      clock: _clock,
    );
    expect(warnings(3), isEmpty);
    expect(warnings(4).single.level, WarningLevel.soon);
  });

  test('fits the car', () {
    for (final forecast in [
      _forecast(now: 5),
      _forecast(days: [5, 0, 0]),
      _forecast(now: 4, days: [4, 4, 4]),
    ]) {
      final says = withWeatherForCar(
        const Statement('All clear around you', '', OutlookState.clear),
        solarAlerts(forecast, _sarnia, _then).first,
        now: _then,
        clock: (_) => '10:00 PM',
      );
      expect(says.headline.toLowerCase(), contains('solar storm'));
      expect(says.headline.length, lessThanOrEqualTo(carLineLength));
      expect(says.detail, contains('GPS may be off'));
      expect(carLines(says.detail), lessThanOrEqualTo(carDetailLines), reason: says.detail);
    }
  });

  group('asking', () {
    late AppSettings settings;
    late SharedPreferences prefs;
    late NetworkGate gate;
    late DateTime now;
    late List<String> asked;
    var answers = <String, Object?>{};

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = await AppSettings.load();
      prefs = await SharedPreferences.getInstance();
      gate = NetworkGate();
      now = _then;
      asked = [];
      answers = {
        'noaa-scales.json': _scales(now: 4, days: [4, 0, 0]),
        'alerts.json': _real['alerts'],
      };
    });

    SolarStorms storms() => SolarStorms(
      prefs: prefs,
      settings: settings,
      gate: gate,
      clock: () => now,
      service: SolarService(
        client: MockClient((request) async {
          asked.add(request.url.toString());
          final body = answers[request.url.pathSegments.last];
          return http.Response(jsonEncode(body), body == null ? 500 : 200);
        }),
      ),
    );

    test('says nothing of where you are, and asks every ten minutes', () async {
      final sun = storms();
      await sun.want();
      expect(asked, [
        'https://services.swpc.noaa.gov/products/noaa-scales.json',
        'https://services.swpc.noaa.gov/products/alerts.json',
      ]);
      await sun.want();
      expect(asked, hasLength(2));
      now = now.add(const Duration(minutes: 11));
      await sun.want();
      expect(asked, hasLength(4));
    });

    test('a quiet sun is one small question', () async {
      answers['noaa-scales.json'] = _scales();
      final sun = storms();
      await sun.want();
      expect(asked, hasLength(1));
      expect(sunStatus(sun, _sarnia, now), startsWith('The sun is quiet for the next three days. Checked'));
    });

    test('is still known after a restart with no network, until the forecast runs out', () async {
      await storms().want();
      answers.clear();
      now = now.add(const Duration(hours: 5));
      final sun = storms();
      expect(sun.at(_sarnia).single.name, 'Severe solar storm (G4)');
      await sun.want();
      expect(sun.at(_sarnia), hasLength(1), reason: 'no answer is no all-clear');
      now = _then.add(const Duration(days: 4));
      expect(sun.forecast, isNull);
      expect(sunStatus(sun, _sarnia, now), 'Not checked yet.');
    });

    test('not in offline mode, nor when it is switched off', () async {
      gate.online = false;
      await storms().want();
      gate.online = true;
      settings.solarAlerts = false;
      final sun = storms();
      await sun.want();
      expect(asked, isEmpty);
      expect(sunStatus(sun, _sarnia, now), 'Off in Settings.');
    });

    test('comes with the weather alerts, also where there are none of those', () async {
      final sun = storms();
      await sun.want();
      final weather = WeatherAlerts(
        prefs: prefs,
        settings: settings,
        gate: gate,
        solar: sun,
        clock: () => now,
        service: WeatherService(client: MockClient((_) async => http.Response('', 500))),
      );
      const london = LatLng(51.5, -0.1);
      expect(weather.at(london).single.solar, isTrue);
      expect(weather.weatherAt(london), isEmpty);
      settings.weatherAlerts = false;
      expect(weather.at(london), hasLength(1), reason: 'each has its own switch');
      expect(weather.takeNews(london)?.key, 'swpc:G4');
      expect(weather.takeNews(london), isNull);
    });
  });
}

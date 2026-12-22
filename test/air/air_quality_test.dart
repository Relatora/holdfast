import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/air/air_quality.dart';
import 'package:holdfast/air/air_service.dart';
import 'package:holdfast/air/air_view.dart';
import 'package:holdfast/deck/time_dial.dart';
import 'package:holdfast/home/home_deck.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/outlook/outlook_text.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _here = LatLng(52.5234, 13.4114);
final _now = DateTime.utc(2026, 12, 22, 13, 20);
final _hour = DateTime.utc(2026, 12, 22, 13);

/// What Open-Meteo answers, with an hour it left empty.
String _answer(List<int?> indexes) => jsonEncode({
  'hourly': {
    'time': [for (var i = 0; i < indexes.length; i++) _hour.millisecondsSinceEpoch ~/ 1000 + i * 3600],
    'us_aqi': indexes,
    'pm2_5': [for (final i in indexes) i == null ? null : i / 2],
  },
});

AirForecast _forecast(List<int> indexes) => AirForecast(
  place: AirService.rounded(_here),
  fetchedAt: _now,
  hours: [
    for (final (i, v) in indexes.indexed)
      AirHour(
        at: _hour.add(Duration(hours: i)),
        index: v,
      ),
  ],
);

void main() {
  test('the bands of the index', () {
    expect(AirLevel.of(0), AirLevel.good);
    expect(AirLevel.of(50), AirLevel.good);
    expect(AirLevel.of(51), AirLevel.moderate);
    expect(AirLevel.of(150), AirLevel.sensitive);
    expect(AirLevel.of(151), AirLevel.unhealthy);
    expect(AirLevel.of(900), AirLevel.hazardous);
  });

  group('the service', () {
    test('asks with a rounded place and no key, and skips empty hours', () async {
      Uri? asked;
      final service = AirService(
        client: MockClient((request) async {
          asked = request.url;
          return http.Response(_answer([81, null, 87]), 200);
        }),
      );
      final found = (await service.fetch(_here))!;
      expect(asked!.host, 'air-quality-api.open-meteo.com');
      expect(asked!.queryParameters['latitude'], '52.5', reason: 'never the exact place');
      expect(asked!.queryParameters['longitude'], '13.4');
      expect(asked!.queryParameters.keys, isNot(contains('apikey')));
      expect(found.hours.map((h) => h.index), [81, 87]);
      expect(found.hours.first.amounts[Pollutant.pm25], 40.5);
      expect(found.at(_now)!.index, 81);
      expect(found.at(_now.add(const Duration(hours: 1))), isNull, reason: 'an unknown hour is not guessed');
    });

    test('an error or nonsense is no answer, not a wrong one', () async {
      for (final body in [http.Response('no', 500), http.Response('<html>', 200), http.Response('{}', 200)]) {
        expect(await AirService(client: MockClient((_) async => body)).fetch(_here), isNull);
      }
    });
  });

  test('a forecast survives being saved', () {
    final before = AirForecast(
      place: _here,
      fetchedAt: _now,
      hours: [
        AirHour(at: _hour, index: 42, amounts: const {Pollutant.ozone: 61.5}),
      ],
    );
    final after = AirForecast.fromJson(jsonDecode(jsonEncode(before.toJson())))!;
    expect(after.at(_now)!.index, 42);
    expect(after.at(_now)!.amounts, {Pollutant.ozone: 61.5});
    expect(after.covers(const LatLng(52.6, 13.5)), isTrue);
    expect(after.covers(const LatLng(48.1, 11.6)), isFalse);
    expect(AirForecast.fromJson({'lat': 'x'}), isNull);
  });

  group('when it asks', () {
    late AppSettings settings;
    late SharedPreferences prefs;
    late int asked;
    late DateTime now;

    AirQuality make({bool online = true, List<int?>? answer = const [81, 83]}) => AirQuality(
      prefs: prefs,
      settings: settings,
      gate: NetworkGate(online: online),
      clock: () => now,
      service: AirService(
        client: MockClient((_) async {
          asked++;
          return answer == null ? http.Response('', 500) : http.Response(_answer(answer), 200);
        }),
      ),
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = await AppSettings.load();
      prefs = await SharedPreferences.getInstance();
      asked = 0;
      now = _now;
    });

    testWidgets('once for a place, after the map comes to rest, and kept for next time', (tester) async {
      final air = make();
      for (var i = 0; i < 5; i++) {
        air.want(_here);
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(asked, 0, reason: 'the map is still moving');
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(asked, 1);
      expect(air.forecastFor(_here)!.at(now)!.index, 81);
      air.want(_here);
      await tester.pump(const Duration(seconds: 2));
      expect(asked, 1);
      air.dispose();

      final later = make(online: false);
      expect(later.forecastFor(_here)?.at(now)?.index, 81, reason: 'still there with the network gone');
      now = now.add(const Duration(hours: 5));
      expect(later.forecastFor(_here), isNull, reason: 'but never past the end of what was forecast');
      later.dispose();
    });

    testWidgets('never in offline mode, or switched off', (tester) async {
      final offline = make(online: false)..want(_here);
      settings.fetchAir = false;
      final off = make()..want(_here);
      await tester.pump(const Duration(seconds: 3));
      expect(asked, 0);
      offline.dispose();
      off.dispose();
    });

    testWidgets('does not keep hammering a service that is down', (tester) async {
      final air = make(answer: null);
      for (var i = 0; i < 4; i++) {
        air.want(_here);
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();
      }
      expect(asked, 1);
      air.dispose();
    });
  });

  group('what the panel makes of it', () {
    const clear = Statement('All clear around you', 'No hazards.', OutlookState.clear);
    const dust = Statement('Lead dust reaches you in 22 min', 'Leave.', OutlookState.soon);

    test('air that harms everybody is never "all clear"', () {
      expect(withAir(clear, _forecast([140]).at(_now), here: true), same(clear));
      final bad = withAir(clear, _forecast([180]).at(_now), here: true);
      expect(bad.headline, 'The air is unhealthy around you');
      expect(bad.state, OutlookState.soon);
      expect(withAir(clear, _forecast([320]).at(_now), here: false).state, OutlookState.now);
    });

    test('a hazard on its way still comes first', () {
      expect(withAir(dust, _forecast([320]).at(_now), here: true), same(dust));
    });

    test('the rim shows the bad hours', () {
      final rim = airRim(_forecast([40, 40, 180, 180, 180, 180, 180]), _now);
      expect(rim.first.tone, DialTone.clear);
      expect(rim.last.tone, DialTone.soon);
      expect(rim.last.to, 1);
      expect(airRim(_forecast(List.filled(7, 40)), _now), hasLength(1));
    });
  });

  testWidgets('the sheet: the hour, what is in the air, and where it comes from', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day, now.hour);
    final forecast = AirForecast(
      place: _here,
      fetchedAt: now,
      hours: [
        for (var i = 0; i < 25; i++)
          AirHour(
            at: start.add(Duration(hours: i)),
            index: 80 + i * 5,
            amounts: const {Pollutant.pm25: 53.7},
          ),
      ],
    );
    for (final theme in [AppTheme.dark(), AppTheme.nightVision()]) {
      for (final scale in [1.0, 2.0]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: AirSheet(key: UniqueKey(), forecast: forecast, at: now),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Air quality now'), findsOneWidget);
        expect(find.text('80'), findsOneWidget);
        expect(find.text('Moderate'), findsOneWidget);
        expect(find.text('54 µg/m³'), findsOneWidget);
        expect(find.textContaining('Open-Meteo.com'), findsOneWidget);
      }
    }
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: AirSheet(forecast: forecast, at: now),
        ),
      ),
    );
    await tester.tap(find.bySemanticsLabel(RegExp(', 180, unhealthy')));
    await tester.pump();
    expect(find.text('180'), findsOneWidget);
    expect(find.text('Unhealthy'), findsOneWidget);
  });
}

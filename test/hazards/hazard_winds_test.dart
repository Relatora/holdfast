import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/effects/danger_zone.dart';
import 'package:holdfast/hazards/effects/spread.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/hazards/hazard_winds.dart';
import 'package:holdfast/hazards/wind_service.dart';
import 'package:holdfast/home/home_deck.dart';
import 'package:holdfast/map/effects/effects_layer.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/outlook/outlook_text.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/routing/directions.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Noon on the day the test pretends it is.
final _now = DateTime.utc(2026, 12, 25, 12);

/// A day of hourly wind from this hour on, as Open-Meteo gives it: south-
/// west at first, turning to a northerly in the evening.
String _answer({int hours = 24}) => jsonEncode({
  'hourly': {
    'time': [
      for (var i = 0; i < hours; i++) _now.add(Duration(hours: i)).toIso8601String().substring(0, 16),
    ],
    'wind_speed_10m': [for (var i = 0; i < hours; i++) 20.0],
    'wind_direction_10m': [for (var i = 0; i < hours; i++) i < 6 ? 225.0 : 0.0],
  },
});

Hazard _fire(String id, double latitude, double longitude, {bool official = true, Wind? wind, DateTime? startsAt}) =>
    Hazard(
      id: id,
      type: HazardType.fire,
      severity: HazardSeverity.high,
      latitude: latitude,
      longitude: longitude,
      reportedBy: official ? 'fire-feed' : 'somebody',
      reportedAt: _now.subtract(const Duration(hours: 2)),
      official: official,
      details: {
        if (wind != null) 'wind': wind.toJson(),
        if (startsAt != null) 'startsAt': startsAt.toUtc().toIso8601String(),
      },
    );

void main() {
  late AppSettings settings;
  late List<Uri> asked;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await AppSettings.load();
    asked = [];
  });

  /// A store whose lookups answer with [_answer], recording what was asked.
  Future<HazardWinds> store({
    String? body,
    bool online = true,
    int hours = 24,
    DateTime Function()? clock,
  }) async => HazardWinds(
    prefs: await SharedPreferences.getInstance(),
    settings: settings,
    gate: NetworkGate(online: online),
    clock: clock ?? () => _now,
    service: WindService(
      client: MockClient((request) async {
        asked.add(request.url);
        return http.Response(body ?? _answer(hours: hours), 200);
      }),
    ),
  );

  /// Lets the two-second settle and the lookup itself run.
  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(seconds: 3));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  }

  testWidgets('an official fire with no wind gets the wind of its place', (tester) async {
    final winds = await store();
    final fire = _fire('f1', 42.98, -82.40);
    expect(fire.wind, isNull, reason: 'the fire service sends none');
    expect(winds.forHazard(fire), isNull, reason: 'nothing fetched yet');

    winds.want([fire]);
    await settle(tester);

    final wind = winds.forHazard(fire);
    expect(wind, isNotNull);
    expect(wind!.speedKmh, 20);
    expect(wind.fromDegrees, 225, reason: 'the hour we are in, not the evening');
    expect(wind.source, WindSource.estimate, reason: 'nobody reported it');

    // Only the place, rounded to a tenth of a degree, ever leaves the device.
    expect(asked, hasLength(1));
    expect(asked.single.host, 'api.open-meteo.com');
    expect(asked.single.queryParameters['latitude'], '43.0');
    expect(asked.single.queryParameters['longitude'], '-82.4');
    winds.dispose();
  });

  testWidgets('with that wind the fire has a cloud, a time and something moving', (tester) async {
    final winds = await store();
    final fire = _fire('f1', 42.98, -82.40);
    winds.want([fire]);
    await settle(tester);

    final drifting = fire.copyWith(details: {...fire.details, 'wind': winds.forHazard(fire)!.toJson()});
    expect(spreadPlumes(drifting), hasLength(3), reason: 'the cloud, hour by hour');
    expect(hasEffects(drifting), isTrue, reason: 'smoke moving across it');
    expect(driftUnknown(drifting), isFalse, reason: 'no longer "no telling"');
    // South-west wind: the smoke goes north-east of the fire.
    final reached = LatLng(fire.latitude + 0.05, fire.longitude + 0.07);
    expect(arrivalAt(drifting, reached), isNotNull);
    winds.dispose();
  });

  testWidgets('the repository hands the map hazards that drift', (tester) async {
    final repo = HazardRepository(deviceId: 'me');
    await repo.load();
    final winds = await store();
    repo.localWind = winds.forHazard;
    winds.addListener(repo.windsChanged);
    repo.receive([HazardEvent.report('e1', _fire('f1', 42.98, -82.40))]);

    expect(repo.hazards.single.wind, isNull);
    winds.want(repo.hazards);
    await settle(tester);
    expect(repo.hazards.single.wind?.fromDegrees, 225, reason: 'the map sees it');

    // The report itself is untouched: nothing goes back to the map server.
    final stored = (await SharedPreferences.getInstance()).getString('hazardLog') ?? '';
    expect(stored, contains('f1'), reason: 'the report itself was saved');
    expect(stored, isNot(contains('"wind"')));
    repo.dispose();
    winds.dispose();
  });

  testWidgets('a wind the reporter gave is never overwritten', (tester) async {
    final winds = await store();
    const theirs = Wind(fromDegrees: 90, speedKmh: 8);
    final fire = _fire('f1', 42.98, -82.40, official: false, wind: theirs);
    winds.want([fire]);
    await settle(tester);
    expect(asked, isEmpty, reason: 'nothing to look up');
    expect(winds.forHazard(fire), isNull);
    winds.dispose();
  });

  testWidgets('a forecast wind on a report is brought up to date, and keeps its weight', (tester) async {
    final winds = await store();
    const old = Wind(fromDegrees: 90, speedKmh: 8, source: WindSource.forecast);
    final fire = _fire('f1', 42.98, -82.40, official: false, wind: old);
    winds.want([fire]);
    await settle(tester);
    expect(winds.forHazard(fire)?.fromDegrees, 225, reason: 'the wind of an hour ago is not the wind now');
    expect(winds.forHazard(fire)?.source, WindSource.forecast);
    winds.dispose();
  });

  testWidgets('a fire being held, or half contained, is left alone', (tester) async {
    final winds = await store();
    Hazard burning(Map<String, Object?> facts) => _fire('f1', 42.98, -82.40).copyWith(details: {'fire': facts});
    winds.want([
      burning({'name': 'A', 'hectares': 370, 'contained': 85}),
      burning({'name': 'B', 'hectares': 370, 'held': true}),
    ]);
    await settle(tester);
    expect(asked, isEmpty);
    expect(needsLiveWind(burning({'name': 'C', 'hectares': 370, 'contained': 20})), isTrue);
    winds.dispose();
  });

  testWidgets('a fire season of them settles instead of asking forever', (tester) async {
    var now = _now;
    final winds = await store(clock: () => now);
    final fires = [for (var i = 0; i < 40; i++) _fire('f$i', 40 + i * 0.5, -100)];
    for (var round = 0; round < 30; round++) {
      winds.want(fires);
      await settle(tester);
    }
    expect(asked, hasLength(24), reason: 'as many as are kept, and no more to be thrown away');
    for (var round = 0; round < 5; round++) {
      now = now.add(const Duration(minutes: 5));
      winds.want(fires);
      await settle(tester);
    }
    expect(asked, hasLength(24));
    winds.dispose();
  });

  testWidgets('the ones near where you look come first, and very far ones not at all', (tester) async {
    final winds = await store();
    winds.lookNear(const LatLng(42.9, -82.4));
    winds.want([_fire('far', 55.0, -115.0), _fire('farther', 44.9, -82.4), _fire('near', 43.0, -82.4)]);
    await settle(tester);
    expect([for (final u in asked) u.queryParameters['latitude']], ['43.0', '44.9']);
    winds.dispose();
  });

  testWidgets('the hour moves on by itself, with no signal and nothing new', (tester) async {
    var now = _now;
    final repo = HazardRepository(deviceId: 'me', clock: () => now);
    await repo.load();
    final winds = await store(clock: () => now);
    repo.localWind = winds.forHazard;
    winds.addListener(repo.windsChanged);
    repo.receive([HazardEvent.report('e1', _fire('f1', 42.98, -82.40))]);
    winds.want(repo.hazards);
    await settle(tester);
    expect(repo.hazards.single.wind?.fromDegrees, 225);

    now = _now.add(const Duration(hours: 8));
    await tester.pump(const Duration(minutes: 21));
    expect(repo.hazards.single.wind?.fromDegrees, 0, reason: 'the evening northerly');
    repo.dispose();
    winds.dispose();
  });

  testWidgets('turning the setting off takes the estimated cloud away', (tester) async {
    final winds = await store();
    final fire = _fire('f1', 42.98, -82.40);
    winds.want([fire]);
    await settle(tester);
    var told = 0;
    winds.addListener(() => told++);
    settings.fetchWind = false;
    expect(winds.forHazard(fire), isNull);
    expect(told, 1);
    winds.dispose();
  });

  testWidgets('an estimate warns, but hides no hospital and calls no trip too late', (tester) async {
    final winds = await store();
    final bare = _fire('f1', 42.98, -82.40);
    winds.want([bare]);
    await settle(tester);
    final fire = bare.copyWith(details: {'wind': winds.forHazard(bare)!.toJson()});
    // A clinic well downwind, inside the cloud.
    final downwind = const Distance().offset(const LatLng(42.98, -82.40), 12000, 45);
    final clinic = Poi(
      id: 'c',
      category: PoiCategory.medical,
      name: 'Clinic',
      latitude: downwind.latitude,
      longitude: downwind.longitude,
    );
    expect(arrivalAt(fire, downwind), isNotNull, reason: 'it warns');
    expect(reachableFirst([(poi: clinic, meters: 12000.0)], [fire], now: _now).single.arrives, isNull);
    expect(wayOutFrom(const LatLng(42.98, -82.40), [clinic], [fire], now: _now), clinic);
    // The same with a wind somebody at the scene gave decides for itself.
    final seen = bare.copyWith(details: {'wind': const Wind(fromDegrees: 225, speedKmh: 20).toJson()});
    expect(reachableFirst([(poi: clinic, meters: 12000.0)], [seen], now: _now), isEmpty);
    // In words, an estimate is never stated as fact.
    final me = const Distance().offset(const LatLng(42.98, -82.40), 12000, 45);
    String headline(Hazard h) =>
        describe(outlookFor(me, [h], now: _now), _now, here: true, clock: (t) => '${t.hour}:00').headline;
    expect(headline(fire), 'Smoke is likely reaching you');
    expect(headline(seen), 'You are in the smoke');
    // It moves no route and turns no driver round; the fire itself does.
    expect(avoidAreas([fire]).map((a) => a.core), [true]);
    expect(avoidAreas([seen]).any((a) => !a.core), isTrue);
    expect(dangerZoneMeters(fire.withoutEstimates), dangerZoneMeters(fire));
    winds.dispose();
  });

  testWidgets('a hazard still to come gets the wind forecast for when it starts', (tester) async {
    final winds = await store();
    final later = _now.add(const Duration(hours: 10));
    final leak = Hazard(
      id: 'l1',
      type: HazardType.gasLeak,
      severity: HazardSeverity.high,
      latitude: 42.98,
      longitude: -82.40,
      reportedBy: 'somebody',
      reportedAt: _now,
      details: {'startsAt': later.toIso8601String()},
    );
    winds.want([leak]);
    await settle(tester);
    expect(winds.forHazard(leak)?.fromDegrees, 0, reason: 'the evening northerly, not this hour');
    winds.dispose();
  });

  testWidgets('volcanic ash and quakes are left alone', (tester) async {
    final winds = await store();
    for (final type in [HazardType.volcanicEruption, HazardType.volcanicAsh, HazardType.leadDust, HazardType.earthquake]) {
      expect(wantsLiveWind(type), isFalse, reason: type.name);
    }
    winds.want([
      Hazard(
        id: 'v1',
        type: HazardType.volcanicEruption,
        severity: HazardSeverity.extreme,
        latitude: 42.98,
        longitude: -82.40,
        reportedBy: 'eruption-feed',
        reportedAt: _now,
        official: true,
      ),
    ]);
    await settle(tester);
    expect(asked, isEmpty, reason: 'ash rides the wind kilometres up');
    winds.dispose();
  });

  testWidgets('offline, with the setting off, or after a failure, it asks nothing', (tester) async {
    final offline = await store(online: false);
    offline.want([_fire('f1', 42.98, -82.40)]);
    await settle(tester);
    expect(asked, isEmpty);
    offline.dispose();

    settings.fetchWind = false;
    final off = await store();
    off.want([_fire('f1', 42.98, -82.40)]);
    await settle(tester);
    expect(asked, isEmpty);
    off.dispose();
    settings.fetchWind = true;

    final broken = await store(body: '{"oops":1}');
    final fire = _fire('f1', 42.98, -82.40);
    broken.want([fire]);
    await settle(tester);
    expect(asked, hasLength(1));
    expect(broken.forHazard(fire), isNull, reason: 'no wind rather than a wrong one');
    // And it waits before trying that place again.
    broken.want([fire]);
    await settle(tester);
    expect(asked, hasLength(1));
    broken.dispose();
  });

  testWidgets('what was fetched is still there with no signal at all', (tester) async {
    final online = await store();
    final fire = _fire('f1', 42.98, -82.40);
    online.want([fire]);
    await settle(tester);
    expect(asked, hasLength(1));
    online.dispose();

    // A new launch, hours later, with nothing to ask.
    final later = _now.add(const Duration(hours: 8));
    final gone = HazardWinds(
      prefs: await SharedPreferences.getInstance(),
      settings: settings,
      gate: NetworkGate(online: false),
      clock: () => later,
      service: WindService(client: MockClient((_) async => throw http.ClientException('offline'))),
    );
    expect(gone.forHazard(fire)?.fromDegrees, 0, reason: 'the hour we are now in, from what was kept');
    gone.dispose();
  });

  testWidgets('one lookup serves every fire in the same place, biggest cluster first', (tester) async {
    final winds = await store();
    winds.want([
      _fire('a', 42.98, -82.40),
      _fire('b', 42.99, -82.41),
      _fire('c', 43.02, -82.38),
      _fire('far', 48.40, -89.25),
    ]);
    await settle(tester);
    expect(asked, hasLength(2), reason: 'one for the cluster, one for the far fire');
    expect(asked.first.queryParameters['latitude'], '43.0');
    winds.dispose();
  });

  testWidgets('it stops once the hours it fetched have run out', (tester) async {
    var now = _now;
    final winds = await store(hours: 6, clock: () => now);
    final fire = _fire('f1', 42.98, -82.40);
    winds.want([fire]);
    await settle(tester);
    expect(winds.forHazard(fire), isNotNull);

    now = _now.add(const Duration(days: 2));
    expect(winds.forHazard(fire), isNull, reason: 'two-day-old wind says nothing about today');
    winds.want([fire]);
    await settle(tester);
    expect(asked, hasLength(2), reason: 'it goes and gets today instead');
    winds.dispose();
  });
}

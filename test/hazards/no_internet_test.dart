import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/car_text.dart';
import 'package:holdfast/hazards/effects/danger_zone.dart';
import 'package:holdfast/hazards/effects/zones.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_engine.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/hazards/hazard_sheets.dart';
import 'package:holdfast/home/map_overlays.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/outlook/outlook_text.dart';
import 'package:holdfast/placement/place_flow.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/sync/sync_client.dart';
import 'package:holdfast/warning/warning.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _here = LatLng(-1.29, 36.82);

/// A map server that can be out of reach, and what it was sent.
class _Server {
  bool reachable = false, forgetsToAnswer = false;
  final got = <Map<String, Object?>>[];

  late final client = SyncClient(
    'http://server',
    client: MockClient((request) async {
      if (!reachable) throw http.ClientException('no route');
      if (request.method == 'POST') {
        for (final e in ((jsonDecode(request.body) as Map)['events'] as List).cast<Map<String, Object?>>()) {
          // As the real one does: the first copy of an event stays.
          if (!got.any((old) => old['id'] == e['id'])) got.add(e);
        }
        if (forgetsToAnswer) throw http.ClientException('connection lost');
        return http.Response('{}', 200);
      }
      return http.Response(jsonEncode({'events': got, 'cursor': got.length}), 200);
    }),
  );
}

void main() {
  final start = DateTime.utc(2026, 12, 24, 10, 5);
  late DateTime clock;
  late _Server server;
  late HazardRepository repo;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    clock = start;
    server = _Server();
    repo = HazardRepository(deviceId: 'me', sync: server.client, clock: () => clock);
  });

  Future<Hazard> report([HazardType type = HazardType.noInternet]) async {
    final made = await repo.report(
      type: type,
      severity: HazardSeverity.moderate,
      latitude: _here.latitude,
      longitude: _here.longitude,
    );
    await pumpEventQueue();
    return made;
  }

  test('a report waits for a connection, and then says how long it did', () async {
    final made = await report();
    expect(repo.syncStatus, SyncStatus.offline);
    expect(repo.waiting, 1);
    expect(repo.byId(made.id)!.backAt, isNull);

    clock = start.add(const Duration(hours: 3, minutes: 35));
    server.reachable = true;
    await repo.syncNow();
    expect(repo.waiting, 0);
    final sent = server.got.single['payload']! as Map<String, Object?>;
    expect((sent['details']! as Map)['backAt'], '2026-12-24T13:40:00.000Z');
    // The one who made it reads the same as everybody else.
    expect(repo.byId(made.id)!.backAt, DateTime.utc(2026, 12, 24, 13, 40));
    expect(repo.byId(made.id)!.reportedAt, start);

    await repo.syncNow();
    expect(server.got, hasLength(1), reason: 'and it goes once');
  });

  test('one that went straight out has nothing to say about it, nor has another kind', () async {
    server.reachable = true;
    expect(repo.byId((await report()).id)!.backAt, isNull);
    server.reachable = false;
    final flood = await report(HazardType.flood);
    clock = start.add(const Duration(hours: 2));
    server.reachable = true;
    await repo.syncNow();
    expect(server.got, hasLength(2));
    expect(repo.byId(flood.id)!.details, isNot(contains(Hazard.backAtKey)));
  });

  for (final (words, wait) in [
    ('longer than it would stay', const Duration(hours: 13)),
    ('for days', const Duration(days: 3)),
    ('for months', const Duration(days: 70)),
  ]) {
    test('one that waited $words, and through a restart, still arrives and can be seen', () async {
      final made = await report();
      clock = start.add(wait ~/ 2);
      repo.receive([]); // saved again on the way
      await report(HazardType.flood);

      clock = start.add(wait);
      final again = HazardRepository(deviceId: 'me', sync: server.client, clock: () => clock);
      server.reachable = true;
      await again.load();
      await pumpEventQueue();
      await again.syncNow();
      final sent = [for (final e in server.got) HazardEvent.tryFromJson(e)!];
      expect(sent.map((e) => e.hazardId), contains(made.id));

      final other = HazardRepository(deviceId: 'other', clock: () => clock);
      other.receive(sent);
      final seen = other.byId(made.id)!;
      expect(other.assess(seen).status, HazardStatus.unverified);
      expect(seen.kindLabel, 'Internet was out');
      expect(seen.reportedAt, start);
      clock = clock.add(const Duration(hours: 13));
      expect(other.assess(seen).status, HazardStatus.expired);
    });
  }

  test('when the answer got lost, what the server has is what counts', () async {
    final made = await report();
    clock = start.add(const Duration(hours: 1));
    server
      ..reachable = true
      ..forgetsToAnswer = true;
    await repo.syncNow();
    expect(repo.waiting, 1);
    clock = start.add(const Duration(hours: 5));
    server.forgetsToAnswer = false;
    await repo.syncNow();
    expect(repo.waiting, 0);
    expect(repo.byId(made.id)!.backAt, start.add(const Duration(hours: 1)));
  });

  testWidgets('its page says when, in the time of whoever reads it', (tester) async {
    late Hazard hazard;
    final settings = await AppSettings.load();
    await tester.runAsync(() async => hazard = await report());
    Future<void> open(DateTime back) async {
      final shown = HazardRepository.sandbox(deviceId: 'other', clock: () => back);
      shown.receive([
        HazardEvent.report('e', hazard).withDetails({Hazard.backAtKey: back.toIso8601String()}),
      ]);
      await tester.pumpWidget(
        MultiProvider(
          key: UniqueKey(),
          providers: [
            ChangeNotifierProvider<HazardRepository>.value(value: shown),
            ChangeNotifierProvider<AppSettings>.value(value: settings),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) =>
                  TextButton(onPressed: () => showHazardDetailsSheet(context, hazard.id), child: const Text('open')),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Internet was out'), findsOneWidget);
    }

    String clockOf(DateTime at) =>
        '${'${at.toLocal().hour}'.padLeft(2, '0')}:${'${at.toLocal().minute}'.padLeft(2, '0')}';
    // Half an hour is the same day in every time zone but at midnight.
    final soon = start.add(const Duration(minutes: 30));
    await open(soon);
    expect(find.text('Offline from ${clockOf(start)} to ${clockOf(soon)}'), findsOneWidget);
    await open(start.add(const Duration(days: 3)));
    expect(find.textContaining(RegExp(r'^Offline from \w{3} .*\d\d:\d\d to \w{3} .*\d\d:\d\d$')), findsOneWidget);
  });

  test('it hides no danger, on foot or on the road', () async {
    final offline = repo.byId((await report()).id)!;
    final fire = Hazard(
      id: 'fire',
      type: HazardType.structuralCollapse,
      severity: HazardSeverity.high,
      latitude: _here.latitude + 0.03,
      longitude: _here.longitude,
      reportedBy: 'x',
      reportedAt: start,
    );
    final outlook = outlookFor(_here, [offline, fire], now: clock, confirmed: (_) => true);
    expect(outlook.nearest!.hazard.id, 'fire');
    final alone = outlookFor(_here, [offline], now: clock, confirmed: (_) => true);
    expect(describe(alone, clock, here: true, clock: (_) => '').headline, 'All clear around you');
  });

  test('what waits is told in the menu', () {
    String says(SyncStatus status, int waiting) => syncStatus(status, const ColorScheme.dark(), waiting: waiting).$2;
    expect(says(SyncStatus.offline, 1), 'No connection: 1 report waits on this device, and will go out by itself');
    expect(says(SyncStatus.offline, 3), 'No connection: 3 reports wait on this device, and will go out by themselves');
    expect(says(SyncStatus.paused, 2), 'Offline mode: 2 reports wait on this device');
    expect(says(SyncStatus.synced, 0), 'Reports synced');
  });

  test('it never warns, closes a road or colours the panel, at any distance', () async {
    final hazard = repo.byId((await report()).id)!;
    expect(avoidRadiusMeters(hazard.type), 0);
    expect(dangerZoneMeters(hazard), 0);
    expect(zoneRings(hazard), isEmpty);
    for (final meters in [0.0, 40.0, 500.0, 5000.0]) {
      final outlook = outlookFor(
        const Distance().offset(_here, meters, 90),
        [hazard],
        now: clock,
        confirmed: (_) => true,
      );
      for (final hours in [0, 1, 6]) {
        expect(outlook.stateAt(clock.add(Duration(hours: hours))), OutlookState.clear, reason: '$meters m, $hours h');
      }
      expect(
        warningsFor(outlook, const [], isMine: (_) => false, direction: (_) => 'north', clock: (_) => ''),
        isEmpty,
      );
    }
    expect(carAdviceFor(HazardType.noInternet), isNotEmpty);
  });

  test('it is first of the others, and goes without a pin', () {
    expect(otherKinds.first.type, HazardType.noInternet);
    expect(needsPin(HazardType.noInternet), isFalse);
    expect(HazardType.noInternet.spreadsWithWind, isFalse);
  });
}

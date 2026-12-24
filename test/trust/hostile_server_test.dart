import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_engine.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/sync/sync_client.dart';
import 'package:holdfast/trust/identity.dart';
import 'package:holdfast/trust/trust.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'trust_harness.dart';

typedef Json = Map<String, Object?>;

/// A map server that somebody has broken into: it keeps what it is sent, and
/// hands on whatever [tamper] makes of it.
class _Server {
  final log = <Json>[];
  List<Json> Function(List<Json> log) tamper = (log) => log;

  late final client = MockClient((request) async {
    if (request.method == 'POST') {
      for (final e in ((jsonDecode(request.body) as Json)['events']! as List).cast<Json>()) {
        if (!log.any((old) => old['id'] == e['id'])) log.add(e);
      }
      return http.Response('{}', 200);
    }
    return http.Response(
      jsonEncode({'events': tamper(log), 'cursor': 0}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  });
}

const ann = 'acct:ann', bob = 'acct:bob', cat = 'acct:cat';

void main() {
  late TestSignIn service;
  late _Server server;
  late DateTime now;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    service = await TestSignIn.open();
    server = _Server();
    now = DateTime.utc(2026, 12, 24, 12);
  });

  HazardRepository phone([Identity? identity]) {
    final repo = HazardRepository(
      deviceId: 'viewer',
      identity: identity,
      trust: Trust(enrolment: [service.key]),
      sync: SyncClient('http://map', client: server.client),
      clock: () => now,
    );
    addTearDown(repo.dispose);
    return repo;
  }

  Future<Hazard> flood(HazardRepository on) async {
    final hazard = await on.report(
      type: HazardType.flood,
      severity: HazardSeverity.high,
      latitude: 14.6,
      longitude: -90.5,
    );
    await pumpEventQueue();
    return hazard;
  }

  Future<HazardRepository> viewer() async {
    final repo = phone();
    await repo.syncNow();
    expect(repo.syncStatus, SyncStatus.synced);
    return repo;
  }

  test('an honest server: signed, passed on, and confirmed by others', () async {
    final hazard = await flood(phone(await service.signIn(ann, phone: 1)));
    expect(hazard.id, startsWith('$ann:'));
    expect(server.log.first['payload'], containsPair('type', 'pass'));

    for (final (account, number) in const [(bob, 2), (cat, 3)]) {
      final other = phone(await service.signIn(account, phone: number));
      await other.syncNow();
      await other.vote(hazard.id, VoteKind.confirm, distanceMeters: 100);
      await pumpEventQueue();
    }
    final seen = await viewer();
    expect(seen.assess(seen.byId(hazard.id)!).status, HazardStatus.verified);
  });

  test('a second phone is not a second witness', () async {
    final first = phone(await service.signIn(ann, phone: 1));
    final hazard = await flood(first);
    final tablet = phone(await service.signIn(ann, phone: 2));
    await tablet.syncNow();
    expect(tablet.isMine(tablet.byId(hazard.id)!), isTrue);
    await tablet.vote(hazard.id, VoteKind.confirm, distanceMeters: 100);
    await pumpEventQueue();

    final seen = await viewer();
    final assessment = seen.assess(seen.byId(hazard.id)!);
    expect(assessment.status, HazardStatus.unverified);
    expect(assessment.witnesses, 0);

    // It can take the report back, as the first one could.
    now = now.add(const Duration(minutes: 1));
    await tablet.takeBack(hazard.id);
    await pumpEventQueue();
    final after = await viewer();
    expect(after.assess(after.byId(hazard.id)!).status.isActive, isFalse);
  });

  test('what it changes is not shown', () async {
    final hazard = await flood(phone(await service.signIn(ann, phone: 1)));
    server.tamper = (log) => [
      for (final e in log)
        if (e['signed'] case final String signed) {...e, 'signed': signed.replaceAll('flood', 'nuclearDetonation')} else e,
    ];
    expect((await viewer()).byId(hazard.id), isNull);
  });

  test('what it makes up in an account\'s name is not shown', () async {
    final hazard = await flood(phone(await service.signIn(ann, phone: 1)));
    final report = server.log.last;
    server.tamper = (log) => [
      // Without the signature, and with that of something else.
      {...report, 'id': 'x'}..removeWhere((key, _) => const {'signed', 'sig', 'key'}.contains(key)),
      {...report, 'signed': jsonEncode({...jsonDecode(report['signed']! as String) as Json, 'id': 'y'})},
      // Two witnesses who never said a thing.
      for (final who in const [bob, cat])
        {
          'id': 'vote-$who',
          'kind': 'vote',
          'hazardId': hazard.id,
          'deviceId': who,
          'at': '2026-12-24T12:00:00Z',
          'payload': {'deviceId': who, 'kind': 'confirm', 'at': '2026-12-24T12:00:00Z', 'distanceMeters': 10},
        },
    ];
    final seen = await viewer();
    expect(seen.hazards, isEmpty);

    // Beside the real report, the made-up witnesses count for nothing either.
    final made = server.tamper;
    server.tamper = (log) => [...log, ...made(log)];
    final both = await viewer();
    expect(both.assess(both.byId(hazard.id)!).witnesses, 0);
  });

  test('a sign-in service of its own is not believed', () async {
    final fake = await TestSignIn.open(91);
    await flood(phone(await fake.signIn(ann, phone: 1)));
    expect(server.log, isNotEmpty);
    expect((await viewer()).hazards, isEmpty);
  });

  test('junk does not keep the rest from arriving', () async {
    final hazard = await flood(phone(await service.signIn(ann, phone: 1)));
    server.tamper = (log) => [
      {'kind': 'report'},
      {
        'id': 'junk',
        'kind': 'report',
        'hazardId': 'junk',
        'deviceId': 'x',
        'at': '2026-12-24T12:00:00Z',
        'payload': {'type': 'flood', 'severity': 'high', 'lat': 'north'},
      },
      ...log,
    ];
    expect((await viewer()).hazards.map((h) => h.id), [hazard.id]);
  });

  test('a phone with no account goes on as before', () async {
    final hazard = await flood(phone());
    expect(server.log.single, isNot(contains('signed')));
    expect((await viewer()).byId(hazard.id), isNotNull);
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/routing/road_signs.dart';
import 'package:holdfast/sync/sync_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _at = LatLng(35.68, 139.76);

/// A map server, which may be from before there were signs.
class _Server {
  bool old = false;
  final got = <Map<String, Object?>>[];

  SyncClient get client => SyncClient(
    'http://server',
    client: MockClient((request) async {
      if (request.method == 'POST') {
        final events = ((jsonDecode(request.body) as Map)['events'] as List).cast<Map<String, Object?>>();
        // One that it doesn't know, and it refuses them all.
        if (old && events.any((e) => e['kind'] == 'sign')) return http.Response('unknown kind', 400);
        for (final e in events) {
          if (!got.any((known) => known['id'] == e['id'])) got.add(e);
        }
        return http.Response('{}', 200);
      }
      final since = int.parse(request.url.queryParameters['since']!);
      final kinds = request.url.queryParameters['kinds']!.split(',');
      return http.Response(
        jsonEncode({
          'events': [for (final e in got.skip(since)) if (kinds.contains(e['kind'])) e],
          'cursor': got.length,
        }),
        200,
      );
    }),
  );
}

void main() {
  late _Server server;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    server = _Server();
  });
  HazardRepository phone(String name) => HazardRepository(deviceId: name, sync: server.client);

  test('a sign reaches others once a second person has added it', () async {
    final ann = phone('ann'), bob = phone('bob'), cleo = phone('cleo');
    await ann.addSign(RoadSign.light, _at);
    await pumpEventQueue();
    await cleo.syncNow();
    expect(ann.signs, hasLength(1));
    expect(cleo.signs, isEmpty);

    await bob.addSign(RoadSign.light, const Distance().offset(_at, 20, 90));
    await pumpEventQueue();
    await cleo.syncNow();
    expect(cleo.signs.single.people, 2);

    await cleo.voteSign(cleo.signs.single.id, there: false);
    expect(cleo.signs, isEmpty, reason: 'they saw that it isn\'t there');
    expect(ann.signs, hasLength(1));
  });

  test('blocking somebody takes their word away', () async {
    final ann = phone('ann'), bob = phone('bob'), cleo = phone('cleo');
    await ann.addSign(RoadSign.light, _at);
    await bob.addSign(RoadSign.light, _at);
    await pumpEventQueue();
    await cleo.syncNow();
    expect(cleo.signs, hasLength(1));
    await cleo.block('bob', about: 'Bob');
    expect(cleo.signs, isEmpty);
  });

  test('a server from before signs still gets the reports, and the sign when it is new', () async {
    server.old = true;
    final ann = phone('ann');
    await ann.addSign(RoadSign.light, _at);
    await ann.report(type: HazardType.crash, severity: HazardSeverity.moderate, latitude: 35.6, longitude: 139.7);
    await pumpEventQueue();
    await ann.syncNow();
    expect(ann.syncStatus, SyncStatus.synced);
    expect(server.got.map((e) => e['kind']), ['report']);
    expect(ann.waiting, 1);
    server.old = false;
    await ann.syncNow();
    expect(server.got.map((e) => e['kind']), ['report', 'sign']);
    expect(ann.waiting, 0);
  });

  test('signs outlive the app, and stay the same list until they change', () async {
    final ann = phone('ann');
    await ann.addSign(RoadSign.stop, _at, way: 90);
    await pumpEventQueue();
    final before = ann.signs;
    await ann.syncNow();
    expect(identical(ann.signs, before), isTrue);

    final again = phone('ann');
    await again.load();
    addTearDown(again.dispose);
    await pumpEventQueue();
    expect(again.signs.single.way, 90);
  });

  test('an app that has just learned of signs asks for those from before', () async {
    final ann = phone('ann'), bob = phone('bob');
    await ann.addSign(RoadSign.light, _at);
    await bob.addSign(RoadSign.light, _at);
    await pumpEventQueue();
    // What the version before this one left behind: it had read to the end.
    SharedPreferences.setMockInitialValues({'hazardCursor': 2, 'hazardLog': '[]'});
    final cleo = phone('cleo');
    await cleo.load();
    addTearDown(cleo.dispose);
    await pumpEventQueue();
    expect(cleo.signs, hasLength(1));
  });
}

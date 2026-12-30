import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/world_event.dart';
import 'package:holdfast/centre/world_feed.dart';
import 'package:holdfast/centre/world_model.dart';
import 'package:holdfast/centre/world_on_map.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:shared_preferences/shared_preferences.dart';

final _now = DateTime.utc(2026, 12, 24, 12);

WorldEvent _event(
  WorldKind kind, {
  String id = 'x',
  String name = '',
  double lat = 0,
  double lon = 0,
  int level = 1,
  Duration since = const Duration(hours: 3),
  Duration? over,
  Map<String, Object?> facts = const {},
}) => WorldEvent(
  id: id,
  kind: kind,
  name: name,
  lat: lat,
  lon: lon,
  level: level,
  from: _now.subtract(since),
  at: _now.subtract(since),
  till: over == null ? null : _now.subtract(over),
  facts: facts,
);

void main() {
  test('each kind says what is known about it', () {
    final quake = _event(
      WorldKind.quake,
      name: '12 km S of Davao, Philippines',
      facts: {'magnitude': 6.04, 'depthKm': 33.4},
    );
    expect(quake.title, 'Magnitude 6.0');
    expect(quake.detail, '12 km S of Davao, Philippines, 33 km deep');
    expect(quake.when(_now), '3 hours ago');

    final ash = _event(WorldKind.eruption, name: 'Sangay', facts: {'ashTopM': 7010, 'ashMoves': 'WNW'});
    expect((ash.title, ash.detail), ('Sangay', 'Ash up to 7.0 km, drifting north-west'));
    expect(ash.when(_now), 'Since 24 Dec');

    final storm = _event(WorldKind.storm, name: 'Zita', facts: {'windKmh': 157.4, 'near': 'Tonga'});
    expect((storm.title, storm.detail), ('Cyclone Zita', 'Winds up to 157 km/h, near Tonga'));

    expect(_event(WorldKind.flood, name: 'Italy').title, 'Flood in Italy');
    expect(_event(WorldKind.flood, name: 'Kenya, Somalia').title, 'Flood in Kenya and Somalia');
    final dry = _event(WorldKind.drought, name: 'Peru, Chile, Bolivia, Brazil', facts: {'areaKm2': 1234567});
    expect(dry.title, 'Drought across 4 countries');
    expect(dry.detail, '1,234,567 km² affected, including Peru, Chile, Bolivia');
    expect(_event(WorldKind.fire, name: 'Chad', facts: {'hectares': 5400}).detail, '5,400 hectares burnt');
  });

  test('an iceberg says how large it is and when it was seen, and has no street to open', () {
    final berg = _event(
      WorldKind.iceberg,
      name: 'D15A',
      level: 2,
      since: const Duration(days: 5),
      facts: {'longKm': 93.5, 'wideKm': 40.7, 'areaKm2': 3037},
    );
    expect((berg.title, berg.detail), ('Iceberg D15A', '94 by 41 km, 3,037 km² of ice'));
    expect(berg.when(_now), 'Last seen 19 Dec');
    expect(berg.isPlace, isFalse);
  });

  test('a volcano that has gone on for years is told apart from news', () {
    WorldEvent old(int year) => _event(
      WorldKind.eruption,
      name: 'Erebus',
      since: const Duration(days: 39),
      facts: {'sinceYear': year},
    );
    expect(old(1972).detail, 'Erupting on and off since 1972');
    expect(old(1270).detail, 'Erupting on and off for centuries');
    expect(old(1972).when(_now), 'Last confirmed 15 Nov');
    expect(old(1972).isPlace, isTrue);
  });

  test('what is always there does not push out what is new', () {
    final berg = _event(WorldKind.iceberg, level: 2);
    final old = _event(WorldKind.eruption, facts: {'sinceYear': 1972});
    expect(_event(WorldKind.eruption).rank(_now), greaterThan(old.rank(_now)));
    for (final kind in WorldKind.values) {
      if (kind == WorldKind.iceberg || kind == WorldKind.quake) continue;
      expect(_event(kind).rank(_now), greaterThan(berg.rank(_now)), reason: kind.name);
    }
  });

  test('looking around on the map, a volcano that has gone on for years counts only next to it', () async {
    SharedPreferences.setMockInitialValues({});
    Future<double?> near(Map<String, Object?> facts, double degrees) async {
      final feed = WorldFeed(prefs: await SharedPreferences.getInstance(), gate: NetworkGate(), client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'now': _now.toIso8601String(),
            'from': _now.subtract(const Duration(days: 7)).toIso8601String(),
            'sources': <Object>[],
            'events': [
              {
                'id': 'v', 'kind': 'eruption', 'name': 'Sangay', 'lat': 0, 'lon': 0, 'level': 1, //
                'from': _now.toIso8601String(), 'at': _now.toIso8601String(), 'facts': facts,
              },
            ],
          }),
          200,
        ),
      ));
      final reports = HazardRepository.sandbox(deviceId: 'me');
      await feed.refresh();
      final model = WorldModel(feed: feed, reports: reports, settings: await AppSettings.load(), clock: () => _now);
      final found = eventNear(model, const [], LatLng(degrees, 0));
      model.dispose();
      feed.dispose();
      reports.dispose();
      return found?.meters;
    }

    expect(await near(const {}, 1), closeTo(111195, 1));
    expect(await near({'sinceYear': 1934}, 1), isNull);
    expect(await near({'sinceYear': 1934}, 0.2), closeTo(22239, 1));
  });

  test('nothing known is still a sentence', () {
    for (final kind in WorldKind.values) {
      final event = _event(kind, name: kind == WorldKind.people ? 'Flood' : '');
      expect(event.title, isNotEmpty);
      expect(event.title, isNot(contains('null')));
      if (kind != WorldKind.quake) expect(event.detail, isNotEmpty);
    }
  });

  test('an event is there from when it began until it was over', () {
    final fire = _event(WorldKind.fire, since: const Duration(days: 3), over: const Duration(days: 1));
    expect(fire.showsAt(_now.subtract(const Duration(days: 4))), isFalse);
    expect(fire.showsAt(_now.subtract(const Duration(days: 2))), isTrue);
    expect(fire.showsAt(_now), isFalse);
  });

  test('a great earthquake comes before yesterday’s small one, and before any fire', () {
    final great = _event(WorldKind.quake, facts: {'magnitude': 7.4}, level: 3);
    final small = _event(WorldKind.quake, facts: {'magnitude': 4.8}, since: const Duration(days: 1));
    expect(great.rank(_now), greaterThan(small.rank(_now)));
    expect(great.rank(_now), greaterThan(_event(WorldKind.fire, level: 3).rank(_now)));
  });

  group('fires', () {
    WorldEvent fire(String id, double lat, double lon, {String name = 'Chad', Duration? over}) => _event(
      WorldKind.fire,
      id: id,
      name: name,
      lat: lat,
      lon: lon,
      since: const Duration(days: 2),
      over: over,
      facts: {'hectares': 1000},
    );

    test('near each other are one mark, with their number and where', () {
      final groups = FireGroup.of([
        fire('a', 10, 20),
        fire('b', 11, 21),
        fire('c', 12, 22, name: 'Sudan'),
        fire('far', -30, 140, name: 'Australia'),
      ]);
      expect(groups, hasLength(2));
      final many = groups.first.at(_now)!;
      expect((many.title, many.detail), ('3 large fires', 'Chad, Sudan, 3,000 hectares burnt'));
      expect((many.lat, many.lon), (11, 21));
      expect(groups.last.at(_now)!.title, 'Large fire in Australia');
    });

    test('are counted as they were at the time', () {
      final group = FireGroup.of([
        fire('a', 10, 20),
        fire('b', 11, 21, over: const Duration(days: 1)),
      ]).single;
      expect(group.at(_now.subtract(const Duration(hours: 40)))!.title, '2 large fires');
      expect(group.at(_now)!.title, 'Large fire in Chad');
      expect(group.at(_now.subtract(const Duration(days: 5))), isNull);
    });

    test('on both sides of the date line belong together', () {
      final group = FireGroup.of([fire('a', 60, 179), fire('b', 60, -179)]).single;
      expect(group.at(_now)!.lon.abs(), closeTo(180, 1e-6));
    });

    test('an agency reported are not there a second time from the satellite', () {
      final reported = WorldEvent.ofHazard(
        Hazard(
          id: 'nifc:1',
          type: HazardType.fire,
          severity: HazardSeverity.high,
          latitude: 40,
          longitude: -120,
          reportedBy: 'official',
          reportedAt: _now.subtract(const Duration(days: 1)),
          official: true,
        ),
        confirmed: true,
      );
      expect(reported.kind, WorldKind.fire);
      final group = FireGroup.of([fire('gdacs', 40.1, -120.1, name: 'United States')], agencies: [reported]).single;
      expect(group.fires.single.id, 'nifc:1');
    });
  });

  test('a person’s report says whether others saw it', () {
    Hazard report(String said) => Hazard(
      id: 'r',
      type: HazardType.flood,
      severity: HazardSeverity.moderate,
      latitude: 1,
      longitude: 2,
      reportedBy: 'someone',
      reportedAt: _now,
      description: said,
    );
    expect(WorldEvent.ofHazard(report(''), confirmed: false).detail, 'Reported by one person');
    expect(WorldEvent.ofHazard(report(''), confirmed: true).detail, 'Confirmed by people nearby');
    final said = WorldEvent.ofHazard(report('Bridge is out'), confirmed: true);
    expect((said.kind, said.detail, said.official), (WorldKind.people, 'Bridge is out', false));
  });

  group('the feed', () {
    final answer = {
      'now': '2026-12-24T12:00:00Z',
      'from': '2026-12-17T12:00:00Z',
      'sources': [
        {'id': 'usgs', 'name': 'USGS', 'kinds': ['quake'], 'ok': '2026-12-24T11:59:00Z'},
        {'id': 'x', 'name': 'Later', 'kinds': ['meteor', 'flood'], 'ok': '2026-12-24T08:00:00Z'},
      ],
      'events': [
        {
          'id': 'q1', 'kind': 'quake', 'name': 'Chile', 'lat': -30.1, 'lon': -71, 'level': 2, //
          'from': '2026-12-24T10:00:00Z', 'at': '2026-12-24T10:00:00Z', 'facts': {'magnitude': 6.2},
        },
        {
          'id': 'f1', 'kind': 'flood', 'name': 'Italy', 'lat': 45, 'lon': 9, 'level': 1, //
          'from': '2026-12-22T10:00:00Z', 'at': '2026-12-23T10:00:00Z',
        },
        {'id': 'm1', 'kind': 'meteor', 'name': '', 'lat': 0, 'lon': 0, 'level': 1, 'from': '', 'at': ''},
        {'id': 'broken'},
      ],
    };

    late SharedPreferences prefs;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    test('reads what it knows and leaves out what it does not', () {
      final picture = WorldPicture.fromJson(answer);
      expect(picture.events.map((e) => e.id), ['q1', 'f1']);
      expect(picture.events.first.source, 'USGS');
      expect(picture.events.last.facts, isEmpty);
      expect(picture.sources.map((s) => s.isLate(_now)), [false, true]);
      expect(() => WorldPicture.fromJson({'now': 'x'}), throwsFormatException);
    });

    test('keeps the last picture for when there is no network', () async {
      final feed = WorldFeed(
        prefs: prefs,
        gate: NetworkGate(),
        client: MockClient((_) async => http.Response(jsonEncode(answer), 200)),
      );
      expect(feed.picture, isNull);
      await feed.refresh();
      expect(feed.picture!.events, hasLength(2));
      feed.dispose();

      final later = WorldFeed(
        prefs: prefs,
        gate: NetworkGate(),
        client: MockClient((_) async => http.Response('', 503)),
      );
      expect(later.picture!.events, hasLength(2));
      await later.refresh();
      expect((later.failed, later.picture!.events.length), (true, 2));
      later.dispose();
    });

    test('asks for nothing in offline mode', () async {
      var asked = 0;
      final feed = WorldFeed(
        prefs: prefs,
        gate: NetworkGate()..online = false,
        client: MockClient((_) async {
          asked++;
          return http.Response('', 200);
        }),
      );
      await feed.refresh();
      expect(asked, 0);
      feed.dispose();
    });
  });
}

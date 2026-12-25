import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/effects/danger_zone.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/hazards/hazard_engine.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/hazards/hazard_filter.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/hazards/reputation.dart';
import 'package:holdfast/hazards/same_event.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/routing/directions.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:holdfast/warning/warning.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../routing/pack_builder.dart';

final _t0 = DateTime.utc(2026, 12, 25, 12);
DateTime _at(num minutes) => _t0.add(Duration(seconds: (minutes * 60).round()));

/// Lisbon: any place will do, and it isn't where the app is tried out.
const _here = LatLng(38.7223, -9.1393);
LatLng _east(double meters) => meters == 0 ? _here : const Distance().offset(_here, meters.abs(), meters < 0 ? 270 : 90);

Hazard _report(
  String id,
  String by, {
  HazardType type = HazardType.crash,
  double east = 0,
  num minute = 0,
  LatLng? at,
  bool official = false,
  HazardSeverity severity = HazardSeverity.moderate,
  Map<String, Object?> details = const {reporterDistanceKey: 100.0},
}) => Hazard(
  id: id,
  type: type,
  severity: severity,
  latitude: (at ?? _east(east)).latitude,
  longitude: (at ?? _east(east)).longitude,
  reportedBy: by,
  reportedAt: _at(minute),
  official: official,
  details: details,
);

HazardEvent _says(Hazard h) => HazardEvent.report('event-${h.id}', h);
var _votes = 0;
HazardEvent _vote(String on, String by, VoteKind kind, num minute) => HazardEvent.vote(
  'vote-${_votes++}',
  on,
  HazardVote(deviceId: by, kind: kind, at: _at(minute), distanceMeters: 100),
);

JoinedReports _join(Iterable<HazardEvent> log) => joinReports(foldHazardEvents(log));

/// Who is with whom, in a form that can be compared.
String _shape(JoinedReports joined) => ([
  for (final e in joined.events.values)
    '${e.id}:${(e.reports.map((r) => r.id).toList()..sort()).join('+')}'
        ':${(e.votes.map((v) => '${v.deviceId}${v.kind.name}${v.at}').toList()..sort()).join(',')}',
]..sort()).join('\n');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('one event', () {
    test('three drivers who report one crash have confirmed it', () {
      final joined = _join([
        _says(_report('a', 'ann')),
        _says(_report('b', 'ben', east: 180, minute: 4)),
        _says(_report('c', 'cat', east: -250, minute: 9)),
      ]);
      final crash = joined.events.values.single;
      expect(crash.id, 'a');
      expect([crash.latitude, crash.longitude], [_here.latitude, _here.longitude]);
      expect(joined.eventOf, {'a': 'a', 'b': 'a', 'c': 'a'});
      final assessed = assessHazard(crash, _at(10));
      expect((assessed.status, assessed.witnesses), (HazardStatus.verified, 2));
      expect(assessed.expiresAt, _at(9).add(HazardType.crash.lifetime), reason: 'the last one saw it too');
    });

    test('one person who reports it three times has not', () {
      final crash = _join([
        for (final (i, id) in ['a', 'b', 'c'].indexed) _says(_report(id, 'ann', minute: i * 40)),
      ]).events.values.single;
      final assessed = assessHazard(crash, _at(81));
      expect((assessed.status, assessed.witnesses), (HazardStatus.unverified, 0));
      expect(assessed.expiresAt, _at(80).add(HazardType.crash.lifetime), reason: 'but it is still there');
    });

    test('how near depends on what it is', () {
      int marks(HazardType type, double apart) => _join([
        _says(_report('a', 'ann', type: type)),
        _says(_report('b', 'ben', type: type, east: apart, minute: 1)),
      ]).events.length;
      expect([marks(HazardType.crash, 350), marks(HazardType.crash, 600)], [1, 2]);
      expect([marks(HazardType.police, 350), marks(HazardType.police, 600)], [1, 2]);
      expect([marks(HazardType.flood, 1800), marks(HazardType.flood, 2500)], [1, 2]);
      expect([marks(HazardType.fire, 1800), marks(HazardType.fire, 2500)], [1, 2]);
      expect(marks(HazardType.other, 0), 2, reason: 'nobody knows what they are');
    });

    test('two kinds are two things', () {
      expect(_join([_says(_report('a', 'ann')), _says(_report('b', 'ben', type: HazardType.police))]).events, hasLength(2));
    });

    test('a row of floods does not join up into one along the river', () {
      final joined = _join([
        for (var i = 0; i < 4; i++) _says(_report('f$i', 'p$i', type: HazardType.flood, east: i * 1500.0, minute: i)),
      ]);
      expect(joined.eventOf, {'f0': 'f0', 'f1': 'f0', 'f2': 'f2', 'f3': 'f2'});
    });

    test('across the date line it is as near as anywhere', () {
      final joined = _join([
        _says(_report('a', 'ann', type: HazardType.flood, at: const LatLng(-16.8, 179.999))),
        _says(_report('b', 'ben', type: HazardType.flood, at: const LatLng(-16.8, -179.999), minute: 1)),
      ]);
      expect(joined.events, hasLength(1));
    });

    test('the worse of two opinions stands, and what only one of them knew', () {
      final fire = _join([
        _says(_report('a', 'ann', type: HazardType.fire)),
        _says(
          _report(
            'b',
            'ben',
            type: HazardType.fire,
            minute: 1,
            severity: HazardSeverity.extreme,
            details: hazardDetails(wind: const Wind(fromDegrees: 270, speedKmh: 20)),
          ),
        ),
      ]).events.values.single;
      expect(fire.severity, HazardSeverity.extreme);
      expect(fire.wind?.speedKmh, 20);
      expect(reporterDistance(fire), 100, reason: 'that is about the first reporter');
    });
  });

  group('the two sides of a divided road', () {
    int marks(int? a, int? b) => _join([
      _says(_report('a', 'ann', details: {roadDirectionKey: ?a})),
      _says(_report('b', 'ben', east: 30, minute: 1, details: {roadDirectionKey: ?b})),
    ]).events.length;

    test('stay apart, and nothing else does', () {
      expect(marks(90, 270), 2);
      expect(marks(10, 190), 2);
      expect(marks(350, 20), 1, reason: 'a bend');
      expect(marks(90, null), 1, reason: 'not knowing is no reason');
      expect(marks(null, null), 1);
    });
  });

  group('time', () {
    test('after one was cleared away, the next is a new one, and shows', () {
      final joined = _join([
        _says(_report('a', 'ann')),
        _vote('a', 'x', VoteKind.clear, 10),
        _vote('a', 'y', VoteKind.clear, 11),
        _says(_report('b', 'ben', minute: 40)),
      ]);
      expect(joined.events, hasLength(2));
      expect(assessHazard(joined.events['a']!, _at(41)).status, HazardStatus.cleared);
      expect(assessHazard(joined.events['b']!, _at(41)).status, HazardStatus.unverified);
    });

    test('and after one has expired', () {
      expect(_join([_says(_report('a', 'ann')), _says(_report('b', 'ben', minute: 121))]).events, hasLength(2));
      expect(_join([_says(_report('a', 'ann')), _says(_report('b', 'ben', minute: 119))]).events, hasLength(1));
    });

    test('an hour after an earthquake it is another', () {
      Iterable<HazardEvent> felt(num minute) => [
        _says(_report('a', 'ann', type: HazardType.earthquake)),
        _says(_report('b', 'ben', type: HazardType.earthquake, east: 40000, minute: minute)),
      ];
      expect(_join(felt(3)).events, hasLength(1));
      expect(_join(felt(60)).events, hasLength(2));
    });

    test('nothing splits or joins because time goes by', () {
      // joinReports is not told the time, so this is about what goes in.
      final log = [_says(_report('a', 'ann')), _says(_report('b', 'ben', minute: 5))];
      expect(_shape(_join(log)), _shape(_join([...log])));
    });
  });

  group('left alone', () {
    test('official, planned and demo reports', () {
      final planned = {'startsAt': _at(60).toIso8601String()};
      expect(
        _join([
          _says(_report('a', 'feed', type: HazardType.flood, official: true)),
          _says(_report('b', 'ben', type: HazardType.flood, minute: 1)),
          _says(_report('c', '${Hazard.demoReporter}1', type: HazardType.flood, minute: 2)),
          _says(_report('d', 'dan', type: HazardType.flood, minute: 3, details: planned)),
        ]).events,
        hasLength(4),
      );
    });

    test('"it was out" and "it is out"', () {
      expect(
        _join([
          _says(
            _report('a', 'ann', type: HazardType.noInternet, details: {Hazard.backAtKey: _at(30).toIso8601String()}),
          ),
          _says(_report('b', 'ben', type: HazardType.noInternet, minute: 40)),
        ]).events,
        hasLength(2),
      );
    });
  });

  group('taking it back', () {
    final log = [_says(_report('a', 'ann')), _says(_report('b', 'ben', minute: 2)), _says(_report('c', 'cat', minute: 3))];

    test('the first reporter: the others keep it on the map', () {
      final joined = _join([...log, _vote('a', 'ann', VoteKind.clear, 5)]);
      expect(joined.eventOf['c'], 'b');
      final still = assessHazard(joined.events['b']!, _at(6));
      expect((still.status, still.witnesses, still.clearWeight), (HazardStatus.unverified, 1, 0));
      expect(assessHazard(joined.events['a']!, _at(6)).status, HazardStatus.withdrawn);
    });

    test('a later one: it is no vote against the rest', () {
      final joined = _join([...log, _vote('c', 'cat', VoteKind.clear, 5)]);
      final still = assessHazard(joined.events['a']!, _at(6));
      expect((still.status, still.witnesses, still.clearWeight), (HazardStatus.unverified, 1, 0));
    });

    test('and putting it back', () {
      final joined = _join([...log, _vote('c', 'cat', VoteKind.clear, 5), _vote('c', 'cat', VoteKind.confirm, 6)]);
      expect(joined.events.values.single.reports, hasLength(3));
    });

    test('does not bring back what others had voted away', () {
      final gone = [_vote('a', 'x', VoteKind.clear, 8), _vote('a', 'y', VoteKind.clear, 8), _vote('a', 'z', VoteKind.clear, 9)];
      expect(assessHazard(_join([...log, ...gone]).events['a']!, _at(10)).status, HazardStatus.cleared);
      final after = _join([...log, ...gone, _vote('a', 'ann', VoteKind.clear, 12)]);
      expect(assessHazard(after.events['b']!, _at(13)).status, HazardStatus.cleared);
    });
  });

  test('every phone gets the same, in whatever order it all arrives, some of it twice', () {
    final random = Random(7);
    const types = [HazardType.crash, HazardType.police, HazardType.flood];
    final log = [
      for (var i = 0; i < 120; i++)
        _says(
          _report(
            'r$i',
            'p${random.nextInt(25)}',
            type: types[random.nextInt(3)],
            east: random.nextInt(6000).toDouble(),
            minute: random.nextInt(400),
          ),
        ),
      for (var i = 0; i < 200; i++)
        _vote('r${random.nextInt(120)}', 'p${random.nextInt(25)}', VoteKind.values[random.nextInt(2)], random.nextInt(500)),
    ];
    final expected = _shape(_join(log));
    expect(expected, contains('+'));
    for (var i = 0; i < 20; i++) {
      expect(_shape(_join([...log, ...log.take(40)]..shuffle(random))), expected);
    }
  });

  test('a summer of fires and a busy day of reports take no time to speak of', () {
    final random = Random(3);
    final reports = foldHazardEvents([
      for (var i = 0; i < 3000; i++)
        _says(_report('o$i', 'feed', type: HazardType.fire, official: true, east: random.nextInt(900000).toDouble())),
      for (var i = 0; i < 2000; i++)
        _says(_report('r$i', 'p$i', type: HazardType.police, east: random.nextInt(60000).toDouble(), minute: random.nextInt(1400))),
    ]);
    final watch = Stopwatch()..start();
    joinReports(reports);
    // ignore: avoid_print
    print('joined ${reports.length} in ${watch.elapsedMilliseconds} ms');
    expect(watch.elapsedMilliseconds, lessThan(1500));
  });

  group('no ground is lost', () {
    // Two fires a good way apart, as one mark: each has its own 500 metres.
    final fire = _join([
      _says(_report('a', 'ann', type: HazardType.fire)),
      _says(_report('b', 'ben', type: HazardType.fire, east: 1800, minute: 1)),
    ]).events.values.single;

    test('directions keep out of both places', () {
      final areas = avoidAreas([fire], now: _at(5)).where((a) => a.core).toList();
      expect(areas, hasLength(2));
      expect(areas.map((a) => a.source).toSet(), {'a'});
      expect(areas.any((a) => const Distance().distance(a.center, _east(1800)) < 5), isTrue);
      expect(areas.every((a) => a.radiusMeters >= avoidRadiusMeters(HazardType.fire)), isTrue);
    });

    test('and whoever is next to the second is warned of it there', () {
      final outlook = outlookFor(_east(1900), [fire], now: _at(5));
      expect(outlook.stateAt(_at(5)), OutlookState.now);
      expect(outlook.threats.single.metersAway, closeTo(100, 5));
      expect(outlook.threats.single.hazard.longitude, closeTo(_east(1800).longitude, 1e-9));
      expect(outlook.warnedOf, {'a'});
    });

    test('a road past the second is told of it, though the mark is far off', () {
      // Two kilometres north to south, 1800 m east of the mark.
      final b = PackBuilder();
      LatLng south(double m) => const Distance().offset(_east(1800), m.abs(), m < 0 ? 0 : 180);
      final ends = [for (final m in [-2000.0, 2000.0]) b.vertex(south(m).latitude, south(m).longitude)];
      b.edge(ends[0], ends[1], name: 'Far Rd');
      final track = RouteTrack(Router(RoutingGraph.decode(b.build())).plan(south(-2000), south(2000), TravelMode.car));
      final ahead = hazardsAhead(track, 0, [fire], now: _at(5)).single;
      expect(ahead.hazard.id, 'a');
      expect(ahead.aheadMeters, closeTo(2000 - avoidRadiusMeters(HazardType.fire), 60));
      final alone = fire.copyWith(alsoAt: const []);
      expect(hazardsAhead(track, 0, [alone], now: _at(5)), isEmpty, reason: 'that is what the other place is for');
    });

    test('and the list says how far the nearest is', () {
      expect(metersToNearest(fire, _east(1900).latitude, _east(1900).longitude), closeTo(100, 5));
      final other = _report('z', 'zoe', type: HazardType.fire, east: 2600);
      final to = _east(1900);
      final sorted = sortHazards([other, fire], HazardSort.nearest, latitude: to.latitude, longitude: to.longitude);
      expect(sorted.first.id, 'a');
    });
  });

  group('when the first reporter takes it back, it is still the same flood', () {
    final flood = [
      _says(_report('a', 'ann', type: HazardType.flood)),
      _says(_report('b', 'ben', type: HazardType.flood, east: 300, minute: 1)),
    ];
    final gone = _vote('a', 'ann', VoteKind.clear, 3);

    test('known by any of its reports', () {
      final before = _join(flood).events['a']!, after = _join([...flood, gone]).events['b']!;
      expect(after.id, isNot(before.id));
      expect(after.isSameEventAs(before), isTrue);
      expect(after.isSameEventAs(_report('c', 'cat')), isFalse);
    });

    List<Warning> warnings(Iterable<HazardEvent> log) => warningsFor(
      outlookFor(_east(100), _join(log).events.values.where((h) => assessHazard(h, _at(4)).status.isActive), now: _at(4)),
      const [],
      isMine: (_) => false,
      direction: (_) => 'W',
      clock: (_) => '',
    );

    test('nobody is warned of it twice', () {
      final log = WarningLog();
      expect(log.next(warnings(flood)), isNotNull);
      log.give(warnings(flood), _at(4));
      final now = warnings([...flood, gone]);
      expect(now.single.hazard!.id, 'b');
      expect(log.next(now), isNull);
    });

    test('also when the second report came after the warning', () {
      final log = WarningLog()..give(warnings(flood.take(1)), _at(2));
      log.stillOn(warnings(flood));
      expect(log.next(warnings([...flood, gone])), isNull);
      expect(log.next(warnings([_says(_report('z', 'zoe', type: HazardType.flood))])), isNotNull, reason: 'another is news');
    });
  });

  group('credit', () {
    final later = _t0.add(const Duration(days: 2));
    Map<String, ReporterRecord> records(Iterable<HazardEvent> log) => computeReputation(_join(log).events.values, later);

    test('goes to everybody who reported it before it was confirmed', () {
      final r = records([
        for (final (i, who) in ['ann', 'ben', 'cat', 'dan'].indexed) _says(_report('r$i', who, minute: i)),
      ]);
      expect([for (final who in ['ann', 'ben', 'cat']) r[who]!.goodReports], [1, 1, 1]);
      expect(r['cat']!.goodVotes, 0, reason: 'not twice');
      // By then it had been on everybody's map: a vote's worth.
      expect((r['dan']!.goodReports, r['dan']!.goodVotes), (0, 1));
      expect(r['ann']!.confirmationsReceived, 3);
      expect(r['cat']!.confirmationsReceived, 1, reason: 'only who came after');
    });

    test('once per event, however often it is reported', () {
      final r = records([
        for (var i = 0; i < 5; i++) _says(_report('r$i', 'ann', minute: i)),
        _says(_report('x', 'ben', minute: 6)),
        _says(_report('y', 'cat', minute: 7)),
      ]);
      expect(r['ann']!.goodReports, 1);
    });

    test('and so does the blame for a false alarm', () {
      final r = records([
        _says(_report('a', 'ann')),
        _says(_report('b', 'ben', minute: 1)),
        for (final who in ['x', 'y', 'z']) _vote('a', who, VoteKind.clear, 5),
      ]);
      expect([r['ann']!.badReports, r['ben']!.badReports], [1, 1]);
      expect(r['x']!.goodVotes, 1);
    });
  });

  group('on this phone', () {
    late HazardRepository repo;
    var now = _t0;
    Future<HazardRepository> open(List<HazardEvent> from) async {
      SharedPreferences.setMockInitialValues({});
      now = _at(5);
      final repo = HazardRepository(deviceId: 'me', clock: () => now);
      addTearDown(repo.dispose);
      await repo.load();
      repo.receive(from);
      return repo;
    }

    Future<Hazard> mine({double east = 60}) => repo.report(
      type: HazardType.crash,
      severity: HazardSeverity.moderate,
      latitude: _east(east).latitude,
      longitude: _east(east).longitude,
      distanceMeters: 0,
    );

    test('reporting what somebody else did is yours too, and only yours to take back', () async {
      repo = await open([_says(_report('a', 'ann'))]);
      final report = await mine();
      final crash = repo.byId(report.id)!;
      expect((crash.id, repo.hazards.length), ('a', 1));
      expect(repo.isMine(crash), isTrue);
      expect(repo.shows(crash, showUnverified: false), isTrue, reason: 'you saw it, confirmed or not');
      expect(repo.othersWhoReported(report), 1);
      expect(repo.myLiveReports.single.id, report.id);
      expect(repo.canTakeBack(crash), isTrue);
      expect(repo.thanks.value, isNull, reason: 'nobody backed you up: you backed them up');

      await repo.takeBack(crash.id, doubles: true);
      final left = repo.byId('a')!;
      expect(repo.isMine(left), isFalse);
      final assessed = repo.assess(left);
      expect((assessed.status, assessed.clearWeight), (HazardStatus.unverified, 0));
      expect(repo.myLiveReports, isEmpty);

      now = _at(6);
      await repo.putBack(crash.id);
      expect(repo.isMine(repo.byId('a')!), isTrue);
    });

    test('somebody who reports the same as you has backed you up', () async {
      repo = await open([]);
      final report = await mine();
      now = _at(9);
      repo.receive([_says(_report('b', 'ben', minute: 8))]);
      expect(repo.thanks.value?.confirmations, 1);
      expect(repo.thanks.value?.hazard.id, report.id);
      // They saw it for themselves; you may still have been wrong.
      expect(repo.canTakeBack(report), isTrue);
      await repo.takeBack(report.id, doubles: true);
      expect(repo.assess(repo.byId('b')!).status, HazardStatus.unverified);
    });

    test('"still there" on a joined mark keeps the first reporter to it', () async {
      repo = await open([_says(_report('a', 'ann')), _says(_report('b', 'ben', minute: 1))]);
      await repo.vote('b', VoteKind.confirm, distanceMeters: 50);
      expect(repo.byId('a')!.votes.map((v) => v.deviceId), containsAll(['ben', 'me']));
      expect(repo.assess(repo.byId('b')!).status, HazardStatus.verified);
    });

    test('an earlier report that arrives late leads, and every id still finds it', () async {
      repo = await open([_says(_report('b', 'ben', minute: 2))]);
      expect(repo.byId('b')!.id, 'b');
      repo.receive([_says(_report('a', 'ann'))]);
      expect([repo.byId('a')!.id, repo.byId('b')!.id], ['a', 'a']);
    });

    test('the first report counts for the badge, joined or not', () async {
      repo = await open([_says(_report('a', 'ann'))]);
      await mine();
      expect(repo.reportsMade, 1);
    });

    test('a drill keeps its reports apart', () {
      final drill = HazardRepository.sandbox(deviceId: 'me', clock: () => _at(5))
        ..receive([_says(_report('a', 'ann')), _says(_report('b', 'ben', minute: 1))]);
      addTearDown(drill.dispose);
      expect(drill.hazards, hasLength(2));
    });

    test('long after it is over, all its reports leave the store', () async {
      repo = await open([_says(_report('a', 'ann')), _says(_report('b', 'ben', minute: 1))]);
      now = _t0.add(const Duration(days: 70));
      repo.receive([]);
      await Future<void>.delayed(Duration.zero);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('hazardLog'), '[]');
    });
  });
}

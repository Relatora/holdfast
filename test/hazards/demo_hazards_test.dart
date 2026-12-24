import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/demo_hazards.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/hazards/hazard_sheets.dart';
import 'package:holdfast/map/resilient_tile_provider.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/settings/settings_screen.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'road_tiles.dart';

// Nowhere special, and south of the equator: Suva, with a lake to its east.
const _center = LatLng(-18.14, 178.44);
const _lakeWest = 178.45, _lakeEast = 178.52;

/// Streets every 500 m or so, running from land straight on over the lake.
List<Drawn> _town({bool overLake = true}) => [
  water(const [(_lakeWest, -18.0), (_lakeEast, -18.0), (_lakeEast, -18.3), (_lakeWest, -18.3)]),
  for (var i = -8; i <= 8; i++)
    for (var j = -10; j < (overLake ? 10 : 2); j++)
      road(i % 4 == 0 ? 'major_road' : 'minor_road', [
        (178.44 + j * 0.005, -18.14 + i * 0.005),
        (178.44 + (j + 1) * 0.005, -18.14 + i * 0.005),
      ]),
];

Hazard _hazard(String id, String by, [HazardType type = HazardType.fire]) => Hazard(
  id: id,
  type: type,
  severity: HazardSeverity.high,
  latitude: -18.14,
  longitude: 178.43,
  reportedBy: by,
  reportedAt: DateTime.now().toUtc().subtract(const Duration(minutes: 30)),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('where they go', () {
    test('on roads, never on the water, and apart from each other', () async {
      final map = RoadTiles(_town());
      for (var seed = 0; seed < 12; seed++) {
        final placed = await placeDemoHazards(map, _center, random: Random(seed));
        expect(placed.map((p) => p.$1), demoHazards);
        for (final (hazard, at) in placed) {
          expect(at.longitude < _lakeWest || at.longitude > _lakeEast, isTrue, reason: '$seed ${hazard.type}: $at');
          final row = (at.latitude + 18.14) / 0.005;
          expect(row, closeTo(row.roundToDouble(), 0.02), reason: 'on a street');
          expect(const Distance()(at, _center), lessThan(demoReachMeters * 1.02));
          for (final (other, there) in placed) {
            if (other != hazard) expect(const Distance()(at, there), greaterThan(240));
          }
        }
      }
    });

    test('the flood is by the water, and the road that is blocked a main one', () async {
      for (var seed = 0; seed < 12; seed++) {
        final placed = {
          for (final (hazard, at) in await placeDemoHazards(RoadTiles(_town()), _center, random: Random(seed)))
            hazard.type: at,
        };
        final flood = placed[HazardType.flood]!;
        final toShore = min((flood.longitude - _lakeWest).abs(), (flood.longitude - _lakeEast).abs());
        expect(toShore * 111320 * cos(18.14 * pi / 180), lessThan(330));
        final row = ((placed[HazardType.roadBlocked]!.latitude + 18.14) / 0.005).round();
        expect(row % 4, 0);
      }
    });

    test('with no water near, the flood is on a road all the same', () async {
      final placed = await placeDemoHazards(RoadTiles(_town().skip(1).toList()), _center);
      expect(placed, hasLength(demoHazards.length));
    });

    test('not on a railway, a ferry, a path, a bridge or in a tunnel', () async {
      const line = [(178.40, -18.14), (178.41, -18.14), (178.42, -18.14)];
      final map = RoadTiles([
        for (final kind in ['rail', 'ferry', 'path', 'aeroway']) road(kind, line),
        road('major_road', line, flags: {'is_bridge'}),
        road('highway', line, flags: {'is_tunnel'}),
      ]);
      expect(await placeDemoHazards(map, _center), isEmpty);
    });

    test('nowhere at sea, and fewer where there is one short road', () async {
      expect(await placeDemoHazards(RoadTiles([_town().first]), _center), isEmpty);
      final lane = RoadTiles([road('minor_road', const [(178.430, -18.14), (178.431, -18.14)])]);
      expect(await placeDemoHazards(lane, _center), hasLength(1));
    });
  });

  group('on the map', () {
    final placed = [for (final (i, d) in demoHazards.indexed) (d, LatLng(-18.14, 178.40 + i * 0.01))];

    test('adding them again replaces them, and removing leaves everything else', () async {
      final repo = HazardRepository(deviceId: 'me');
      await repo.load();
      final mine = await repo.report(
        type: HazardType.fire,
        severity: HazardSeverity.high,
        latitude: -18.14,
        longitude: 178.43,
      );
      await repo.addDemoHazards(placed);
      await repo.addDemoHazards(placed);
      expect(repo.demoHazards, hasLength(5));
      expect(repo.hazards, hasLength(6));
      await repo.removeDemoHazards();
      expect(repo.hazards.map((h) => h.id), [mine.id]);

      // Gone for good, not only from the screen.
      final again = HazardRepository(deviceId: 'me');
      await again.load();
      expect(again.hazards.map((h) => h.id), [mine.id]);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('hazardLog'), isNot(contains('demo-')));
      repo.dispose();
      again.dispose();
    });

    test('those of earlier versions go too, with a vote still waiting to be sent', () async {
      final old = _hazard('old', 'demo-reporter-2');
      final vote = HazardEvent.vote(
        'v',
        'old',
        HazardVote(deviceId: 'me', kind: VoteKind.clear, at: DateTime.now().toUtc()),
      );
      SharedPreferences.setMockInitialValues({
        'hazardLog': jsonEncode([HazardEvent.report('r', old).toJson(), vote.toJson()]),
        'hazardOutbox': ['v'],
      });
      final repo = HazardRepository(deviceId: 'me');
      await repo.load();
      expect(repo.byId('old'), isNotNull);
      await repo.removeDemoHazards();
      expect(repo.hazards, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('hazardOutbox'), isEmpty);
      repo.dispose();
    });

    test('they are named as demos', () {
      expect(_hazard('d', 'demo-reporter-0').label, 'Demo fire');
      expect(_hazard('d', 'someone').label, 'Fire');
    });
  });

  late AppSettings settings;
  setUp(() async => settings = await AppSettings.load());
  Widget app(HazardRepository repo, Widget child) => MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: repo),
      ChangeNotifierProvider.value(value: settings),
    ],
    child: MaterialApp(home: Scaffold(body: child)),
  );

  testWidgets('its page says it is a demo, takes no votes and removes them all', (tester) async {
    final repo = HazardRepository.sandbox(deviceId: 'me');
    await repo.addDemoHazards([(demoHazards.first, _center), (demoHazards.last, const LatLng(-18.15, 178.44))]);
    await tester.pumpWidget(
      app(
        repo,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showHazardDetailsSheet(context, repo.demoHazards.first.id),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Demo flood'), findsOneWidget);
    expect(find.textContaining('not a real hazard'), findsOneWidget);
    expect(find.text('Still there'), findsNothing);
    await tester.tap(find.text('Remove all demo hazards'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(repo.hazards, isEmpty);
    await tester.pumpWidget(const SizedBox());
    repo.dispose();
  });

  testWidgets('Settings adds them and takes them off, and says when there is nowhere', (tester) async {
    final repo = HazardRepository.sandbox(deviceId: 'me');
    TileArchive? map;
    await tester.pumpWidget(app(repo, DemoHazardTiles(mapCenter: () => _center, openMap: () async => map)));
    expect(find.text('Remove demo hazards'), findsNothing);
    await tester.tap(find.text('Add demo hazards'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('no roads on the map here'), findsOneWidget);
    expect(repo.hazards, isEmpty);

    await repo.addDemoHazards([(demoHazards.first, _center)]);
    await tester.pump();
    expect(find.text('1 is on your map'), findsOneWidget);
    await tester.tap(find.text('Remove demo hazards'));
    await tester.pump();
    expect(repo.hazards, isEmpty);
    expect(find.text('Remove demo hazards'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    repo.dispose();
  });
}

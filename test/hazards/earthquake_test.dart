import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/car_text.dart';
import 'package:holdfast/hazards/effects/distant.dart';
import 'package:holdfast/hazards/effects/shaking.dart';
import 'package:holdfast/hazards/effects/zones.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/hazards/hazard_engine.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/hazards/hazard_sheets.dart';
import 'package:holdfast/hazards/hazards_sheet.dart';
import 'package:holdfast/home/home_deck.dart';
import 'package:holdfast/home/map_menu.dart';
import 'package:holdfast/map/effects/effects_layer.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/outlook/outlook_text.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/routing/directions.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _now = DateTime.utc(2026, 12, 23, 13);
const _here = LatLng(40.44, -124.09);

/// [km] north of here.
LatLng _north(double km) => const Distance().offset(_here, km * 1000, 0);

Hazard _quake({
  double mag = 6.8,
  double depth = 10,
  double km = 0,
  Duration ago = const Duration(minutes: 40),
  bool tsunami = false,
  bool official = true,
  int revision = 1,
  String id = 'usgs:us1',
  bool measured = true,
}) => Hazard(
  id: id,
  type: HazardType.earthquake,
  severity: HazardSeverity.high,
  latitude: _north(km).latitude,
  longitude: _north(km).longitude,
  reportedBy: official ? 'usgs' : 'someone',
  reportedAt: _now.subtract(ago),
  official: official,
  details: {
    if (measured)
      ...hazardDetails(
        quake: QuakeDetails(magnitude: mag, depthKm: depth, place: '29 km SW of Ferndale, CA', tsunami: tsunami),
        source: ReportSource(name: 'U.S. Geological Survey', url: Uri.parse('https://earthquake.usgs.gov/x')),
      ),
    if (official) revisionKey: revision,
  },
);

Outlook _outlook(List<Hazard> hazards, {DateTime? now, bool confirmed = true}) =>
    outlookFor(_here, hazards, now: now ?? _now, confirmed: (_) => confirmed);

Statement _says(List<Hazard> hazards, {DateTime? now, DateTime? at, bool confirmed = true}) {
  final outlook = _outlook(hazards, now: now, confirmed: confirmed);
  return describe(outlook, at ?? outlook.now, here: true, clock: (t) => '${t.hour}:00');
}

HazardEvent _event(Hazard h, [String? id]) => HazardEvent.report(id ?? '${h.id}:${h.details[revisionKey]}', h);

HazardVote _vote(String device, VoteKind kind) =>
    HazardVote(deviceId: device, kind: kind, at: _now.subtract(const Duration(minutes: 5)), distanceMeters: 100);

void main() {
  group('how far it shook', () {
    double felt(double mag, double depth) =>
        shakingRadiusMeters(QuakeDetails(magnitude: mag, depthKm: depth), feltIntensity) / 1000;
    double strong(double mag, double depth) =>
        shakingRadiusMeters(QuakeDetails(magnitude: mag, depthKm: depth), strongIntensity) / 1000;

    test('follows the published formula', () {
      // Worked by hand from the paper's coefficients: M6, 10 km deep, right
      // above it: 2.085 + 1.428 * 6 - 1.402 * ln(sqrt(10^2 + 5.342^2)).
      expect(shakingAt(const QuakeDetails(magnitude: 6, depthKm: 10), 0), closeTo(7.25, 0.01));
      expect(strong(6, 10), inInclusiveRange(20, 30));
      expect(felt(6, 10), inInclusiveRange(100, 130));
    });

    test('grows with size, shrinks with depth, and is nothing far down', () {
      expect(felt(7, 10), greaterThan(felt(6, 10)));
      expect(felt(6, 60), lessThan(felt(6, 10)));
      expect(strong(4.5, 10), 0);
      expect(felt(4.6, 550), 0);
      expect(zoneRings(_quake(mag: 4.6, depth: 550)), isEmpty);
      expect([for (final r in zoneRings(_quake())) r.label], ['Strong shaking', 'Felt']);
      expect(zoneRings(_quake()).any((r) => r.danger), isFalse, reason: 'nowhere to keep out of');
    });

    test('is steady for whatever numbers a feed sends', () {
      for (final mag in [0.0, 4.5, 10.0]) {
        for (final depth in [0.0, 700.0]) {
          final q = QuakeDetails(magnitude: mag, depthKm: depth);
          expect(shakingAt(q, 0), inInclusiveRange(1, 10));
          expect(shakingAt(q, 20000000), inInclusiveRange(1, 10));
        }
      }
    });
  });

  group('a strong one right under you', () {
    final quake = _quake();

    test('blocks no route', () {
      expect(avoidAreas([quake], now: _now), isEmpty);
      expect(arrivalAt(quake, _here), isNull);
    });

    test('leaves you a way out', () {
      final shelter = Poi(
        id: 's',
        name: 'School',
        category: PoiCategory.shelter,
        latitude: _north(2).latitude,
        longitude: _north(2).longitude,
        tags: const {},
      );
      expect(wayOutFrom(_here, [shelter], [quake], now: _now), shelter);
    });

    test('is never asked about on the road', () {
      final track = RouteTrack(
        RoutePlan(
          mode: TravelMode.car,
          legs: [
            RouteLeg(
              kind: LegKind.car,
              points: [_here, _north(5)],
              meters: 5000,
              duration: const Duration(minutes: 5),
              steps: const [RouteStep(instruction: 'Head north', meters: 5000, turn: Turn.start, at: _here)],
            ),
          ],
        ),
      );
      expect(hazardsAhead(track, 0, [quake], now: _now), isEmpty);
    });

    test('is not "all clear": it says what comes next', () {
      final says = _says([quake]);
      expect(says.state, OutlookState.soon);
      expect(says.headline, 'Earthquake where you are');
      expect(says.detail, startsWith('Magnitude 6.8, 40 min ago. Expect aftershocks'));
      expect(says.detail, contains('Stay out of damaged buildings'));
    });
  });

  group('what the panel says', () {
    test('how far, and high ground when the sea may come', () {
      final says = _says([_quake(km: 25, tsunami: true)]);
      expect(says.headline, 'Earthquake 25 km from you');
      expect(says.detail, contains('high ground'));
      expect(_says([_quake(km: 25)]).detail, isNot(contains('high ground')));
    });

    test('no false alarm for the sea', () {
      // The USGS flagged this one: M5.5, 119 km under Atka, Alaska.
      expect(_quake(mag: 5.5, depth: 119, tsunami: true).quake!.mayRaiseTsunami, isFalse);
      expect(_says([_quake(mag: 5.5, tsunami: true)]).detail, isNot(contains('high ground')));
      expect(_quake(mag: 6.5, depth: 30, tsunami: true).quake!.mayRaiseTsunami, isTrue);
      expect(_quake(mag: 7.5, depth: 30).quake!.mayRaiseTsunami, isFalse, reason: 'on land');
    });

    test('a light shake is not made more of than it was', () {
      final says = _says([_quake(mag: 4.6, km: 12)]);
      expect(says.detail, contains('probably light'));
      expect(says.detail, isNot(contains('damaged')));
    });

    test('for a day after a strong one, a few hours after a light one', () {
      Statement later(Hazard h, int hours) => _says([h], now: h.reportedAt.add(Duration(hours: hours)));
      expect(later(_quake(), 23).state, OutlookState.soon);
      expect(later(_quake(), 25).state, OutlookState.clear);
      expect(later(_quake(mag: 4.6, km: 12), 2).state, OutlookState.soon);
      expect(later(_quake(mag: 4.6, km: 12), 4).state, OutlookState.clear);
      expect(_says([_quake()], at: _now.add(const Duration(hours: 2))).headline, 'Aftershocks still possible at 15:00');
    });

    test('a fire where you stand comes first', () {
      final fire = Hazard(
        id: 'f',
        type: HazardType.fire,
        severity: HazardSeverity.high,
        latitude: _here.latitude,
        longitude: _here.longitude,
        reportedBy: 'a',
        reportedAt: _now,
      );
      expect(_says([_quake(), fire]).headline, 'Fire where you are');
    });

    test('someone who felt one counts nearby, and is one report', () {
      final felt = _quake(official: false, measured: false, km: 3);
      final says = _says([felt], confirmed: false);
      expect(says.headline, 'Earthquake 3.0 km from you');
      expect(says.detail, contains('not confirmed yet'));
      expect(_says([_quake(official: false, measured: false, km: 60)]).state, OutlookState.clear);
    });

    test('one on the other side of the world is not news here', () {
      final far = _quake(km: 8000);
      expect(_says([far]).detail, 'No hazards reported on your map.');
      expect(isDistant(far, _here.latitude, _here.longitude), isTrue);
      expect(isDistant(_quake(km: 300), _here.latitude, _here.longitude), isFalse);
      // Far, but so large that it was felt.
      final huge = _quake(mag: 9, depth: 20, km: 700);
      expect(isDistant(huge, _here.latitude, _here.longitude), isFalse);
      expect(_says([huge]).state, OutlookState.soon);
    });

    test('the car says it in the room it has', () {
      for (final h in [_quake(), _quake(km: 25), _quake(km: 480, mag: 8.5, tsunami: true), _quake(measured: false)]) {
        for (final confirmed in [true, false]) {
          final says = describeForCar(_outlook([h], confirmed: confirmed), clock: (t) => '10:00 PM');
          expect(says.headline, startsWith('Earthquake'));
          expect(says.headline.length, lessThanOrEqualTo(carLineLength));
          expect(carLines(says.detail), lessThanOrEqualTo(carDetailLines), reason: says.detail);
        }
      }
    });
  });

  group('revisions', () {
    test('the latest stands, in whatever order they arrive', () {
      final first = _quake(mag: 6.4, revision: 100);
      // The revised one also moved the time, both ways round.
      for (final ago in const [Duration(minutes: 39), Duration(minutes: 41)]) {
        final second = _quake(mag: 6.1, revision: 200, ago: ago);
        for (final order in [
          [first, second],
          [second, first],
        ]) {
          final folded = foldHazardEvents(order.map(_event))['usgs:us1']!;
          expect(folded.quake!.magnitude, 6.1);
        }
        final standing = foldHazardEvents([_event(first), _event(second)]);
        expect(isSuperseded(_event(first), standing), isTrue);
        expect(isSuperseded(_event(second), standing), isFalse);
      }
    });

    test("an ordinary report can't take an official one's place", () {
      final forged = _quake(official: false, mag: 9, ago: const Duration(hours: 2));
      for (final order in [
        [_event(_quake()), _event(forged, 'x')],
        [_event(forged, 'x'), _event(_quake())],
      ]) {
        expect(foldHazardEvents(order)['usgs:us1']!.official, isTrue);
      }
    });

    test('a phone keeps only the latest, and drops it once it expires', () async {
      SharedPreferences.setMockInitialValues({});
      var clock = _now;
      final repo = HazardRepository(deviceId: 'me', clock: () => clock);
      await repo.load();
      addTearDown(repo.dispose);
      Future<List<Object?>> saved() async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return jsonDecode((await SharedPreferences.getInstance()).getString('hazardLog')!) as List<Object?>;
      }

      repo.receive([_event(_quake(revision: 1)), _event(_quake(revision: 2, mag: 6.9))]);
      expect(await saved(), hasLength(1));
      clock = _now.add(const Duration(days: 4));
      repo.receive(const []);
      expect(await saved(), isEmpty);
    });
  });

  group('votes', () {
    HazardStatus status(Hazard h) => assessHazard(h, _now).status;

    test("nobody can vote an official earthquake away", () {
      var quake = _quake();
      for (final device in ['a', 'b', 'c']) {
        quake = quake.withVote(_vote(device, VoteKind.clear));
      }
      expect(status(quake), HazardStatus.verified);
    });

    test('and one its feed took back by mistake returns', () {
      // The server's own words, in the order it says them, and jumbled.
      HazardEvent word(VoteKind kind, int minutesAgo) => HazardEvent.vote(
        '$kind$minutesAgo',
        'usgs:us1',
        HazardVote(
          deviceId: 'usgs',
          kind: kind,
          at: _now.subtract(Duration(minutes: minutesAgo)),
        ),
      );
      final said = [_event(_quake()), word(VoteKind.clear, 20), word(VoteKind.confirm, 10)];
      for (final order in [said, said.reversed.toList()]) {
        expect(status(foldHazardEvents(order)['usgs:us1']!), HazardStatus.verified);
      }
      // Deleted a second time.
      expect(status(foldHazardEvents([...said, word(VoteKind.clear, 1)])['usgs:us1']!), HazardStatus.withdrawn);
    });

    test('but its own feed can take it back', () {
      expect(status(_quake().withVote(_vote('usgs', VoteKind.clear))), HazardStatus.withdrawn);
      expect(
        status(_quake().withVote(_vote('usgs', VoteKind.clear)).withVote(_vote('a', VoteKind.confirm))),
        HazardStatus.withdrawn,
      );
    });

    test('one that somebody felt is confirmed like any report', () {
      final felt = _quake(official: false, measured: false);
      expect(status(felt), HazardStatus.unverified);
      expect(
        status(felt.withVote(_vote('a', VoteKind.confirm)).withVote(_vote('b', VoteKind.confirm))),
        HazardStatus.verified,
      );
    });
  });

  test('ripples for a day, and none without a magnitude', () {
    expect(hasEffects(_quake(), now: _now), isTrue);
    expect(hasEffects(_quake(), now: _now.add(const Duration(days: 1))), isFalse);
    expect(hasEffects(_quake(measured: false), now: _now), isFalse);
  });

  test('numbers that make no sense are left out', () {
    expect(QuakeDetails.fromJson({'mag': 'big', 'depthKm': 3}), isNull);
    expect(QuakeDetails.fromJson({'mag': 60, 'depthKm': 3}), isNull);
    expect(QuakeDetails.fromJson({'mag': 5, 'depthKm': -1.2})!.depthKm, 0);
    final q = QuakeDetails.fromJson(jsonDecode(jsonEncode(_quake(tsunami: true).details['quake'])))!;
    expect((q.magnitude, q.depthKm, q.place, q.tsunami), (6.8, 10, '29 km SW of Ferndale, CA', true));
  });

  test('the menu counts them without hiding any', () {
    expect(MapMenuButton.hazardCount(0, 0), 'None on the map');
    expect(MapMenuButton.hazardCount(4, 0), '4 on the map');
    expect(MapMenuButton.hazardCount(4, 34), '4, plus 34 far away');
    expect(MapMenuButton.hazardCount(0, 1), 'Only 1 far away');
  });

  group('on screen', () {
    Future<HazardRepository> open(WidgetTester tester, List<Hazard> hazards, void Function(BuildContext) show) async {
      SharedPreferences.setMockInitialValues({});
      final repo = HazardRepository(deviceId: 'me', persist: false, clock: () => _now);
      final settings = await AppSettings.load();
      addTearDown(repo.dispose);
      repo.receive(hazards.map((h) => _event(h, h.id)));
      tester.view
        ..physicalSize = const Size(420, 1400)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<HazardRepository>.value(value: repo),
            ChangeNotifierProvider<AppSettings>.value(value: settings),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(onPressed: () => show(context), child: const Text('open')),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return repo;
    }

    testWidgets('an official one shows its numbers and asks nobody to vote', (tester) async {
      await open(tester, [_quake(tsunami: true)], (c) => showHazardDetailsSheet(c, 'usgs:us1'));
      expect(find.text('Magnitude 6.8, 10 km deep'), findsOneWidget);
      expect(find.text('29 km SW of Ferndale, CA'), findsOneWidget);
      expect(find.textContaining('Strong shaking out to about'), findsOneWidget);
      expect(find.text('A tsunami is possible'), findsOneWidget);
      expect(find.textContaining('Straight from its own feed'), findsOneWidget);
      expect(find.textContaining('Leaves the map in'), findsOneWidget);
      expect(find.text('Still there'), findsNothing);
      expect(find.text("It's gone"), findsNothing);
      expect(find.text('I felt it too'), findsNothing);
    });

    testWidgets('one somebody felt asks whether you did', (tester) async {
      await open(tester, [
        _quake(id: 'mine', official: false, measured: false),
      ], (c) => showHazardDetailsSheet(c, 'mine'));
      expect(find.text('I felt it too'), findsOneWidget);
      expect(find.text('I felt nothing'), findsOneWidget);
    });

    testWidgets('the list keeps distant ones behind a switch', (tester) async {
      await open(tester, [
        _quake(km: 25),
        _quake(id: 'usgs:far', km: 8000, mag: 5.2),
      ], (c) => showHazardsSheet(c, from: _here));
      expect(find.text('Hazards (1)'), findsOneWidget);
      await tester.tap(find.text('1 distant earthquake'));
      await tester.pumpAndSettle();
      expect(find.text('Hazards (2)'), findsOneWidget);
      expect(find.text('Earthquake, magnitude 5.2'), findsOneWidget);
    });
  });
}

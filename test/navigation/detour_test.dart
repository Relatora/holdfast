import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/navigation/detour.dart';
import 'package:holdfast/navigation/drive_controller.dart';
import 'package:holdfast/navigation/other_ways.dart';
import 'package:holdfast/routing/router.dart';
import 'package:latlong2/latlong.dart';

import '../routing/router_test.dart' show routerFor;
import 'bypass.dart';

Hazard _on(LatLng at, {String id = 'tree', HazardType type = HazardType.roadBlocked}) => Hazard(
  id: id,
  type: type,
  severity: HazardSeverity.high,
  latitude: at.latitude,
  longitude: at.longitude,
  reportedBy: 'someone',
  reportedAt: DateTime.now(),
);

List<Avoid> _areas(Hazard h) => [Avoid(LatLng(h.latitude, h.longitude), 100, source: h.id, core: h.id != 'rumour')];

void main() {
  late TestRoad road;
  late DriveController drive;
  final router = routerFor(town());

  Future<void> go(WidgetTester tester, LatLng at) async {
    road.go(at);
    await tester.pump();
  }

  Future<void> begin(WidgetTester tester, {DriveSource source = DriveSource.device}) async {
    drive.start(router.plan(start, end, TravelMode.car), source: source);
    await go(tester, start);
  }

  void setUpDrive() {
    road = TestRoad();
    drive = DriveController(locator: road);
    addTearDown(drive.dispose);
  }

  group('other ways', () {
    late OtherWays ways;
    late List<LatLng> asked;
    setUp(() {
      setUpDrive();
      asked = [];
      ways = OtherWays(
        drive: drive,
        find: (from, heading) async {
          asked.add(from);
          return router.ways(from, end, TravelMode.car, heading: heading).toList();
        },
      );
      addTearDown(ways.dispose);
    });

    testWidgets('come up shortly after setting off, and go once passed', (tester) async {
      await begin(tester);
      expect(ways.ways, isEmpty);
      await tester.pump(OtherWays.patience);
      await tester.pump();
      expect(ways.ways.single.label, startsWith('+'));

      await go(tester, const LatLng(45, -74.985));
      expect(ways.ways, isEmpty, reason: 'it turned off behind you');
      // Past the fork and off the road: into the other one.
      expect(ways.under(const LatLng(45.003, -74.9895)), isNotNull);
      expect(ways.under(const LatLng(45.02, -74.98)), isNull);
      drive.stop();
      await tester.pump();
      expect(ways.under(beside), isNull);
    });

    testWidgets('are looked for again further on, not at every step', (tester) async {
      await begin(tester);
      await tester.pump(OtherWays.patience);
      await go(tester, const LatLng(45, -74.985));
      await tester.pump(OtherWays.patience);
      expect(asked, hasLength(2));
      for (var lon = -74.9849; lon < -74.976; lon += 0.001) {
        await go(tester, LatLng(45, lon));
        await tester.pump(OtherWays.patience);
      }
      expect(asked, hasLength(2));
    });

    testWidgets('are looked for less and less often on the only road there is', (tester) async {
      final only = routerFor(town(bypass: false));
      final along = <double>[];
      final seldom = OtherWays(
        drive: drive,
        find: (from, heading) async {
          along.add(drive.progress!.alongMeters);
          return [only.plan(from, end, TravelMode.car)];
        },
      );
      addTearDown(seldom.dispose);
      drive.start(only.plan(start, end, TravelMode.car), source: DriveSource.device);
      for (var lon = -75.0; lon < -74.96; lon += 0.001) {
        await go(tester, LatLng(45, lon));
        await tester.pump(OtherWays.patience);
      }
      expect(along, hasLength(2));
      expect(along.last, greaterThan(1600));
    });

    testWidgets('are not looked for when there is little of the trip left', (tester) async {
      await begin(tester);
      await go(tester, const LatLng(45, -74.945));
      await tester.pump(OtherWays.patience);
      expect(asked, isEmpty);
    });
  });

  group('a way round', () {
    late List<Hazard> hazards;
    late DetourWatch detours;
    late List<RoutePlan> taken;
    late List<Detour> told;
    late int asked;
    Completer<void>? wait;
    RoutePlan? Function(LatLng, double, Hazard)? way;

    setUp(() {
      setUpDrive();
      hazards = [];
      taken = [];
      told = [];
      asked = 0;
      wait = null;
      way = (from, heading, hazard) {
        final plan = router.plan(from, end, TravelMode.car, heading: heading, avoid: hazards.expand(_areas).toList());
        return plan.through.contains(hazard.id) ? null : plan;
      };
      detours = DetourWatch(
        drive: drive,
        hazards: () => hazards.where((h) => h.id != 'rumour'),
        everyHazard: () => hazards,
        areasOf: _areas,
        around: (from, heading, hazard) async {
          asked++;
          await wait?.future;
          return way!(from, heading, hazard);
        },
        take: (plan) {
          taken.add(plan);
          drive.change(plan);
        },
        onOffer: told.add,
      );
      addTearDown(detours.dispose);
    });

    testWidgets('is offered, and taken by itself when nobody says no', (tester) async {
      hazards = [_on(middle)];
      await begin(tester);
      final offer = detours.offer!;
      expect(told, [offer]);
      expect(offer.title, '${hazards.single.kindLabel} ahead');
      expect(offer.cost, matches(r'^Going around takes \d+ minutes? longer\.$'));
      expect(offer.aheadMeters, closeTo(2364 - 100, 15));
      expect(offer.thinking, DetourWatch.thinkingTime);
      expect(detours.speaksFor(hazards.single), isTrue);

      await tester.pump(const Duration(seconds: 9));
      expect(taken, isEmpty);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(taken, hasLength(1));
      expect(detours.offer, isNull);
      expect(drive.track!.points, contains(beside));
      // The new road is clear, so nothing is offered on it.
      await tester.pump(const Duration(seconds: 20));
      expect(told, hasLength(1));
    });

    testWidgets('is taken from where you are by then', (tester) async {
      hazards = [_on(middle)];
      await begin(tester);
      await go(tester, const LatLng(45, -74.996));
      await detours.accept();
      expect(taken.single.points.first.longitude, closeTo(-74.996, 1e-6));
      expect(detours.offer, isNull);
      await tester.pump(const Duration(seconds: 12));
      expect(taken, hasLength(1), reason: 'the clock was stopped');
    });

    testWidgets('staying on is staying on, for the rest of this trip', (tester) async {
      hazards = [_on(middle)];
      await begin(tester);
      detours.decline();
      await tester.pump(const Duration(seconds: 12));
      await go(tester, const LatLng(45, -74.991));
      await detours.look();
      expect(taken, isEmpty);
      expect(told, hasLength(1));
      expect(detours.speaksFor(hazards.single), isFalse, reason: 'it is an alert like any other now');
      // The next trip is a new one.
      drive.stop();
      await begin(tester);
      expect(told, hasLength(2));
      detours.decline();
    });

    testWidgets('has less time to think when the turning is near', (tester) async {
      await begin(tester);
      await go(tester, const LatLng(45, -74.9912));
      hazards = [_on(middle)];
      await detours.look();
      expect(detours.offer!.thinking, lessThan(DetourWatch.thinkingTime));
      expect(detours.offer!.thinking, greaterThanOrEqualTo(const Duration(seconds: 4)));
      detours.decline();
    });

    testWidgets('goes away with what it was for', (tester) async {
      hazards = [_on(middle)];
      await begin(tester);
      hazards = [];
      await detours.look();
      expect(detours.offer, isNull);
      await tester.pump(const Duration(seconds: 12));
      expect(taken, isEmpty);
    });

    testWidgets('is not offered when the hazard is over before it is found', (tester) async {
      wait = Completer();
      hazards = [_on(middle)];
      await begin(tester);
      expect(detours.speaksFor(hazards.single), isTrue, reason: 'one voice for one hazard');
      hazards = [];
      detours.look();
      wait!.complete();
      await tester.pump();
      await tester.pump();
      expect(told, isEmpty);
    });

    testWidgets('where there is none, none is offered, and it is asked once', (tester) async {
      way = (_, _, _) => null;
      hazards = [_on(middle)];
      await begin(tester);
      await detours.look();
      expect(told, isEmpty);
      expect(asked, 1);
      expect(detours.speaksFor(hazards.single), isFalse);
    });

    testWidgets('that takes far longer waits to be wanted', (tester) async {
      final far = router.plan(start, end, TravelMode.car, avoid: const [Avoid(middle, 100)]);
      way = (_, _, _) => RoutePlan(
        mode: far.mode,
        legs: [
          for (final leg in far.legs)
            RouteLeg(
              kind: leg.kind,
              points: leg.points,
              meters: leg.meters,
              duration: const Duration(hours: 1),
              steps: leg.steps,
            ),
        ],
        avoided: 0,
      );
      hazards = [_on(middle)];
      await begin(tester);
      expect(detours.offer!.thinking, isNull);
      expect(detours.offer!.left, isNull);
      await tester.pump(const Duration(minutes: 1));
      expect(taken, isEmpty);
      await detours.accept();
      expect(taken, hasLength(1));
    });

    testWidgets('past something else waits to be wanted, and says so', (tester) async {
      hazards = [_on(middle), _on(beside, id: 'rumour', type: HazardType.fire)];
      await begin(tester);
      final offer = detours.offer!;
      expect(offer.cost, endsWith('longer, past another hazard: fire.'));
      expect(offer.thinking, isNull);
      await tester.pump(const Duration(minutes: 1));
      expect(taken, isEmpty);
      await detours.accept();
      expect(taken.single.points, contains(beside));
    });

    testWidgets('past the police is a way round like any other', (tester) async {
      hazards = [_on(middle), _on(beside, id: 'rumour', type: HazardType.police)];
      await begin(tester);
      expect(detours.offer!.past, isNull);
      expect(detours.offer!.thinking, isNotNull);
      detours.decline();
    });

    testWidgets('that has something on it by the time it is taken is not taken unasked', (tester) async {
      hazards = [_on(middle)];
      await begin(tester);
      expect(detours.offer!.thinking, isNotNull);
      await go(tester, const LatLng(45, -74.985));
      hazards = [...hazards, _on(beside, id: 'rumour', type: HazardType.fire)];
      await tester.pump(const Duration(seconds: 11));
      await tester.pump();
      expect(taken, isEmpty);
      expect(detours.offer, isNull);
    });

    testWidgets('that gets something on it before the turning is asked about anew', (tester) async {
      hazards = [_on(middle)];
      await begin(tester);
      final first = detours.offer!;
      expect(first.thinking, isNotNull);
      hazards = [...hazards, _on(beside, id: 'rumour', type: HazardType.fire)];
      await tester.pump(const Duration(seconds: 11));
      await tester.pump();
      expect(taken, isEmpty, reason: 'nobody agreed to a fire');
      final second = detours.offer!;
      expect(second, isNot(same(first)));
      expect(second.past, 'fire');
      expect(second.thinking, isNull);
      await tester.pump(const Duration(minutes: 1));
      expect(taken, isEmpty);
      await detours.accept();
      expect(taken, hasLength(1));
    });

    testWidgets('no comes too late once it is being taken', (tester) async {
      hazards = [_on(middle)];
      await begin(tester);
      wait = Completer();
      final going = detours.accept();
      detours.decline();
      wait!.complete();
      await going;
      expect(taken, hasLength(1));
    });

    testWidgets('the nearer thing comes first', (tester) async {
      hazards = [_on(const LatLng(45, -74.96), id: 'far')];
      await begin(tester);
      expect(detours.offer!.hazard.id, 'far');
      hazards = [...hazards, _on(const LatLng(45, -74.98), id: 'near')];
      await detours.look();
      expect(detours.offer!.hazard.id, 'near');
      detours.decline();
    });

    testWidgets('not for the police, nor beside the road, nor in a preview', (tester) async {
      hazards = [_on(middle, type: HazardType.police, id: 'police'), _on(const LatLng(45.05, -74.97), id: 'beside')];
      await begin(tester);
      expect(asked, 0);
      drive.stop();
      hazards = [_on(middle)];
      await begin(tester, source: DriveSource.preview);
      await tester.pump(const Duration(seconds: 2));
      expect(told, isEmpty);
      drive.stop();
      await tester.pump();
    });
  });

  testWidgets('a preview goes over to another way, and on from the same place', (tester) async {
    setUpDrive();
    drive.start(router.plan(start, end, TravelMode.car), source: DriveSource.preview);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pump(const Duration(milliseconds: 100));
    final at = drive.progress!.at, arrives = drive.now;
    drive.change(router.ways(at, end, TravelMode.car).last);
    await tester.pump(const Duration(milliseconds: 100));
    expect(const Distance()(drive.progress!.at, at), lessThan(120));
    expect(drive.now.difference(arrives).abs(), lessThan(const Duration(seconds: 30)));
    expect(drive.track!.points, contains(beside));
    drive.stop();
    await tester.pump();
  });
}

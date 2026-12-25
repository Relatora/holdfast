import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/outlook/outlook_text.dart';
import 'package:holdfast/routing/directions.dart';
import 'package:holdfast/routing/route_answer.dart';
import 'package:holdfast/routing/router.dart';

import 'router_test.dart' show ne, routerFor, sw, town;

final _now = DateTime.utc(2026, 12, 22, 13);
String _clock(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';

/// Smoke from [km] west of the town, blowing across it.
Hazard _smoke(double km) => Hazard(
  id: 'fire',
  type: HazardType.fire,
  severity: HazardSeverity.high,
  latitude: sw.latitude,
  longitude: sw.longitude - km / 78.7,
  reportedBy: 'a',
  reportedAt: _now,
  details: hazardDetails(wind: const Wind(fromDegrees: 270, speedKmh: 10)),
);

void main() {
  final plan = routerFor(town()).plan(sw, ne, TravelMode.walk);
  describeAt(LeaveBy leave, Duration ahead) =>
      describeRoute(plan, 'NE corner', leave, now: _now, start: _now.add(ahead), clock: _clock);

  test('nothing about: just how long, how far and when you get there', () {
    expect(leaveByFor(plan, const [], now: _now).at, isNull);
    final says = describeAt(LeaveBy.never, Duration.zero);
    expect(says.state, OutlookState.clear);
    expect(says.headline, startsWith('NE corner, '));
    expect(says.headline, endsWith('on foot'));
    expect(says.detail, contains('arrive 13:'));
    expect(says.detail, isNot(contains('Leave by')));
  });

  test('it says when the road ends well before the place, and not for a driveway', () {
    String detail(double setBack) => describeRoute(
      plan,
      'Airport',
      LeaveBy.never,
      now: _now,
      start: _now,
      clock: _clock,
      setBack: setBack,
    ).detail;
    expect(detail(620), contains('The road ends about 620 m from it.'));
    expect(detail(90), isNot(contains('road ends')));
  });

  test('the smoke of a demo is no reason to hurry', () {
    final demo = Hazard.fromJson({..._smoke(15).toJson(), 'reportedBy': '${Hazard.demoReporter}2'});
    expect(leaveByFor(plan, [demo], now: _now).at, isNull);
  });

  test('smoke on its way: leave by the time it takes less the walk', () {
    final leave = leaveByFor(plan, [_smoke(15)], now: _now);
    expect(leave.at, isNotNull);
    expect(leave.at!.isAfter(_now), isTrue);
    expect(leave.at!.isBefore(_now.add(const Duration(minutes: 90))), isTrue);
    expect(describeAt(leave, Duration.zero).state, OutlookState.soon);
    expect(describeAt(leave, Duration.zero).detail, contains('stay ahead of the smoke all the way'));

    final late = describeAt(leave, const Duration(hours: 3));
    expect(late.state, OutlookState.now);
    expect(late.headline, 'Too late to leave at 16:00');
    expect(late.detail, contains('last safe start is about ${_clock(leave.at!)}'));
  });

  test('already too late says so, without a time that has passed', () {
    final says = describeAt(LeaveBy(_now.subtract(const Duration(minutes: 5)), _smoke(5)), Duration.zero);
    expect(says.headline, 'It is too late for this route');
    expect(says.detail, contains('get indoors'));
  });

  group('in the path of a cloud, which rules out every road', () {
    RoutePlan out(List<Hazard> hazards) =>
        routerFor(town()).plan(sw, ne, TravelMode.walk, avoid: avoidAreas(hazards, now: _now));
    Statement say(RoutePlan plan, List<Hazard> hazards) => describeRoute(
      plan,
      'NE corner',
      leaveByFor(plan, hazards, now: _now),
      now: _now,
      start: _now,
      clock: _clock,
    );

    test('it is still to come: go now and you stay ahead of it', () {
      final hazards = [_smoke(15)];
      final plan = out(hazards);
      expect(plan.throughHazard, isTrue);
      final says = say(plan, hazards);
      expect(says.state, OutlookState.soon);
      expect(says.detail, contains('stay ahead of the smoke all the way'));
      expect(says.detail, isNot(contains('No route avoids')));
    });

    test('you are in it, and so is the whole way', () {
      final here = Hazard(
        id: 'ash',
        type: HazardType.volcanicEruption,
        severity: HazardSeverity.high,
        latitude: sw.latitude,
        longitude: sw.longitude,
        reportedBy: 'a',
        reportedAt: _now.subtract(const Duration(hours: 1)),
      );
      final says = say(out([here]), [here]);
      expect(says.state, OutlookState.now);
      expect(says.detail, contains('all the way. Get indoors'));
    });

    test('you are in it, and this gets you out', () {
      final here = Hazard(
        id: 'fire',
        type: HazardType.fire,
        severity: HazardSeverity.high,
        latitude: sw.latitude,
        longitude: sw.longitude,
        reportedBy: 'a',
        reportedAt: _now.subtract(const Duration(hours: 1)),
      );
      final says = say(out([here]), [here]);
      expect(says.state, OutlookState.soon);
      expect(says.detail, contains('It takes you out of the'));
    });

    test('poisoned ground has no hour to be ahead of', () {
      final plan = routerFor(town()).plan(sw, ne, TravelMode.walk, avoid: [Avoid(ne, 150)]);
      expect(say(plan, const []).detail, contains('No route avoids every hazard'));
    });
  });

  test('a cloud counts as one hazard, however many circles it is avoided by', () {
    final areas = avoidAreas([_smoke(45)], now: _now);
    expect(areas.length, greaterThan(3));
    expect(routerFor(town()).plan(sw, ne, TravelMode.walk, avoid: areas).avoided, 1);
  });
}

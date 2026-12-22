import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/outlook/outlook.dart';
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

  test('a cloud counts as one hazard, however many circles it is avoided by', () {
    final areas = avoidAreas([_smoke(200)], now: _now);
    expect(areas.length, greaterThan(3));
    expect(routerFor(town()).plan(sw, ne, TravelMode.walk, avoid: areas).avoided, 1);
  });
}

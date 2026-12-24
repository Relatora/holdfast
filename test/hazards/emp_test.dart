import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/car_text.dart';
import 'package:holdfast/hazards/effects/danger_zone.dart';
import 'package:holdfast/hazards/effects/pulse.dart';
import 'package:holdfast/hazards/effects/zones.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/hazards/report_draft.dart';
import 'package:holdfast/map/effects/effects_layer.dart';
import 'package:holdfast/map/effects/effects_model.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/outlook/outlook_text.dart';
import 'package:holdfast/placement/place_flow.dart';
import 'package:holdfast/warning/warning.dart';
import 'package:holdfast/weather/weather_alert.dart';
import 'package:latlong2/latlong.dart';

final _then = DateTime.utc(2026, 12, 24, 12);
const _sarnia = LatLng(42.97, -82.40);

Hazard _pulse({BurstHeight? height = BurstHeight.space, LatLng at = _sarnia}) => Hazard(
  id: 'emp',
  type: HazardType.emp,
  severity: HazardSeverity.extreme,
  latitude: at.latitude,
  longitude: at.longitude,
  reportedBy: 'someone',
  reportedAt: _then.subtract(const Duration(minutes: 5)),
  details: hazardDetails(emp: height == null ? null : EmpDetails(height: height)),
);

LatLng _off(double km) => const Distance().offset(_sarnia, km * 1000, 270);

Outlook _outlook(Hazard hazard, {bool confirmed = true, LatLng at = _sarnia}) =>
    outlookFor(at, [hazard], now: _then, confirmed: (_) => confirmed);

String _clock(DateTime t) => '${t.hour}:00';

void main() {
  test('reaches as far as the burst can be seen from', () {
    // The figures usually given: about 600, 1,100 and 2,200 km.
    expect(horizonMeters(30000) / 1000, closeTo(617, 5));
    expect(horizonMeters(100000) / 1000, closeTo(1121, 5));
    expect(horizonMeters(400000) / 1000, closeTo(2201, 5));
    expect(zoneRings(_pulse()).single.label, 'Could reach 2200 km');
    expect(zoneRings(_pulse()).single.danger, isFalse);
    expect(zoneRings(_pulse(height: null)), isEmpty);
  });

  test('closes no road and stays in nobody\'s way', () {
    expect(dangerZoneMeters(_pulse()), 0);
    expect(_outlook(_pulse()).first, isNull);
    expect(leaveBy([(at: _sarnia, after: Duration.zero)], [_pulse()], now: _then).at, isNull);
  });

  test('a confirmed one is told of all over its circle, for a day', () {
    final far = _outlook(_pulse(at: _off(1500)));
    expect(far.stateAt(_then), OutlookState.soon);
    final says = describe(far, _then, here: true, clock: _clock);
    expect(says.headline, 'An EMP hit where you are');
    expect(says.detail, allOf(contains('5 min ago'), contains('water')));
    expect(far.stateAt(_then.add(const Duration(hours: 24))), OutlookState.clear);
    expect(_outlook(_pulse(at: _off(2500))).stateAt(_then), OutlookState.clear);
  });

  test('one person\'s word warns only those around it', () {
    expect(_outlook(_pulse(at: _off(1500)), confirmed: false).stateAt(_then), OutlookState.clear);
    final near = _outlook(_pulse(at: _off(20)), confirmed: false);
    final says = describe(near, _then, here: true, clock: _clock);
    expect(says.headline, 'An EMP hit 20 km from you');
    expect(says.detail, contains('not confirmed yet'));
  });

  test('of an unknown height it is about the place it was reported', () {
    expect(_outlook(_pulse(height: null)).stateAt(_then), OutlookState.soon);
    expect(_outlook(_pulse(height: null, at: _off(300))).stateAt(_then), OutlookState.clear);
  });

  test('plays the big warning, and fits the car', () {
    final outlook = _outlook(_pulse(at: _off(1500)));
    final warning = warningsFor(
      outlook,
      const <WeatherAlert>[],
      isMine: (_) => false,
      direction: (_) => 'W',
      clock: _clock,
    ).single;
    expect(warning.level, WarningLevel.soon);
    expect(warning.headline, 'An EMP hit where you are');
    final car = describeForCar(_outlook(_pulse(), confirmed: false), clock: _clock);
    expect(car.headline.length, lessThanOrEqualTo(carLineLength));
    expect(car.detail, contains('Not confirmed.'));
    expect(carLines(car.detail), lessThanOrEqualTo(carDetailLines));
  });

  test('is always checked on the map before it goes', () => expect(needsPin(HazardType.emp), isTrue));

  test('the draft carries a height only when one was given, and only for a pulse', () {
    final draft = ReportDraft(at: _sarnia, type: HazardType.emp);
    expect(draft.preview(_then)!.emp, isNull);
    draft.update(() => draft.empHeight = BurstHeight.edgeOfSpace);
    expect(draft.preview(_then)!.emp!.height, BurstHeight.edgeOfSpace);
    draft.chooseType(HazardType.fire);
    expect(draft.preview(_then)!.emp, isNull);
  });

  test('a height nobody knows is no height', () {
    for (final raw in [
      null,
      3,
      <String, Object?>{},
      {'height': 'moon'},
    ]) {
      expect(EmpDetails.fromJson(raw), isNull, reason: '$raw');
    }
  });

  test('its ring runs out over the map while it is news', () {
    final reach = horizonMeters(400000);
    for (var t = 0.0; t < 5; t += 0.1) {
      final front = pulseFronts(_pulse(), t).single;
      expect(front.radiusMeters, inInclusiveRange(0, reach));
      expect(front.opacity, inInclusiveRange(0, 1));
    }
    expect(hasEffects(_pulse(), now: _then), isTrue);
    expect(hasEffects(_pulse(), now: _then.add(const Duration(days: 2))), isFalse);
    expect(hasEffects(_pulse(height: null), now: _then), isFalse);
  });

  test('official words about one are no small print', () {
    WeatherAlert? read(String severity) => parseNws({
      'features': [
        {
          'id': 'x',
          'properties': {
            'id': 'urn:x',
            'event': 'Civil Emergency Message',
            'status': 'Actual',
            'messageType': 'Alert',
            'severity': severity,
            'sent': '2026-12-24T11:00:00Z',
            'effective': '2026-12-24T11:00:00Z',
            'onset': '2026-12-24T11:00:00Z',
            'expires': '2026-12-24T20:00:00Z',
            'ends': null,
            'areaDesc': 'St. Clair',
            'headline': 'Power is out across the state',
            'description': 'Stay indoors.',
            'instruction': 'Save water.',
          },
          'geometry': null,
        },
      ],
    }).firstOrNull;
    expect(read('Extreme')?.level, AlertLevel.serious);
    expect(read('Minor')?.level, AlertLevel.note);
  });
}

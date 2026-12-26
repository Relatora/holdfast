import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/car_text.dart';
import 'package:holdfast/hazards/effects/danger_zone.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/outlook/outlook_text.dart' show Statement;
import 'package:latlong2/latlong.dart';

final _now = DateTime(2026, 12, 22, 22, 16);
const _here = LatLng(45.42, -75.70);

/// The longest a clock gets.
String _clock(DateTime t) => '10:${t.minute.toString().padLeft(2, '0')} PM';

Hazard _hazard(HazardType type, {double west = 0, Wind? wind, DateTime? planned, TsunamiDetails? tsunami}) {
  final at = const Distance().offset(_here, west, 270);
  return Hazard(
    id: '$type$west',
    type: type,
    severity: HazardSeverity.high,
    latitude: at.latitude,
    longitude: at.longitude,
    reportedBy: 'a',
    reportedAt: _now,
    details: hazardDetails(wind: wind, startsAt: planned, tsunami: tsunami),
  );
}

Statement _says(List<Hazard> hazards, {bool confirmed = false}) =>
    describeForCar(outlookFor(_here, hazards, now: _now, confirmed: (_) => confirmed), clock: _clock);

void _fits(Statement says) {
  expect(says.headline.length, lessThanOrEqualTo(carLineLength), reason: says.headline);
  expect(carLines(says.detail), lessThanOrEqualTo(carDetailLines), reason: says.detail);
}

void main() {
  const wind = Wind(fromDegrees: 270, speedKmh: 12);

  test('breaks lines between words, as the car does', () {
    expect(carLines('Get indoors.'), 1);
    expect(carLines('Get indoors, shut windows and vents.'), 2);
    expect(carLines('Get indoors, shut windows and vents, and seal the gaps with tape or wet towels.'), 4);
  });

  test('every answer about every hazard fits the card, and owns up to a lone report', () {
    var threats = 0;
    for (final type in HazardType.values) {
      for (final hazard in [
        _hazard(type),
        for (final meters in [900.0, 7800.0, 14900.0]) ...[
          _hazard(type, west: meters, wind: wind),
          _hazard(type, west: meters),
        ],
        // Planned: in minutes, in hours, here and up the wind.
        for (final ahead in const [Duration(minutes: 47), Duration(hours: 5, minutes: 55)]) ...[
          _hazard(type, wind: wind, planned: _now.add(ahead)),
          _hazard(type, planned: _now.add(ahead)),
        ],
      ]) {
        final says = _says([hazard]);
        _fits(says);
        _fits(_says([hazard, _hazard(HazardType.fire)]));
        if (says.state == OutlookState.clear) continue;
        threats++;
        expect(says.detail, endsWith('Not confirmed.'), reason: '${says.headline}: ${says.detail}');
        expect(_says([hazard], confirmed: true).detail, isNot(contains('confirmed')));
      }
    }
    expect(threats, greaterThan(HazardType.values.length * 2));
  });

  test('says what the phone says, shorter', () {
    final spill = _hazard(HazardType.chemicalSpill, west: 900, wind: wind);
    expect(_says([spill]).headline, 'Chemical cloud in 4 min');
    expect(_says([spill]).state, OutlookState.soon);
    expect(_says([]).headline, 'All clear around you');
    expect(_says([_hazard(HazardType.flood, west: 900000)]).detail, 'Nothing within 200 km.');
    expect(_says([_hazard(HazardType.flood, west: 90000)]).detail, 'Flood 90 km away.');
    const still = Wind(fromDegrees: 90, speedKmh: 2), away = Wind(fromDegrees: 90, speedKmh: 12);
    final near = _hazard(HazardType.fire, west: 6000, wind: still);
    expect(_says([near]).detail, 'Fire 6.0 km away, hardly drifting.');
    _fits(_says([_hazard(HazardType.radiation, west: 6000, wind: still)]));
    expect(_says([_hazard(HazardType.fire, west: 6000, wind: away)]).detail, 'Fire 6.0 km away, drifting clear.');

    final fire = _hazard(HazardType.fire);
    expect(dangerZoneMeters(fire), greaterThan(0));
    expect(_says([fire], confirmed: true).headline, 'Fire here');
    expect(_says([fire, _hazard(HazardType.gasLeak)], confirmed: true).state, OutlookState.now);
  });

  test('a time is never later than it is', () {
    final later = _hazard(HazardType.unrest, planned: _now.add(const Duration(hours: 2, minutes: 50)));
    expect(_says([later]).headline, 'Unrest in 2 h');
  });

  test('arriving, and not knowing where you are', () {
    for (final type in HazardType.values) {
      _fits(arrivedForCar('', clearOf: type, state: OutlookState.clear));
    }
    final out = arrivedForCar('Fire Station 4', clearOf: HazardType.chemicalSpill, state: OutlookState.clear);
    expect(out.detail, 'Clear of the chemical cloud. Fire Station 4.');
    _fits(out);
    expect(arrivedForCar('', state: OutlookState.clear).detail, isEmpty);
    _fits(lostForCar);
    _fits(findingForCar);
  });
}

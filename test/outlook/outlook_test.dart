import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/aviation_impact.dart' show pointInPolygon;
import 'package:holdfast/hazards/effects/spread.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/outlook/outlook_text.dart';
import 'package:latlong2/latlong.dart';

final _now = DateTime.utc(2026, 12, 22, 13);
const _origin = LatLng(42.97, -82.40);
const _distance = Distance();

Hazard _hazard(
  HazardType type, {
  Wind? wind = const Wind(fromDegrees: 270, speedKmh: 12), // carries things east
  DateTime? reported,
  DateTime? planned,
  TsunamiDetails? tsunami,
  NuclearDetails? nuclear,
  String id = 'h',
  LatLng at = _origin,
}) => Hazard(
  id: id,
  type: type,
  severity: HazardSeverity.high,
  latitude: at.latitude,
  longitude: at.longitude,
  reportedBy: 'a',
  reportedAt: reported ?? _now,
  details: hazardDetails(wind: wind, startsAt: planned, tsunami: tsunami, nuclear: nuclear),
);

/// [east] and [north] metres from the hazard.
LatLng _at(double east, [double north = 0]) =>
    _distance.offset(_distance.offset(_origin, east, 90), north, north < 0 ? 180 : 0);

String _clock(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';

void main() {
  group('when a cloud arrives', () {
    test('agrees with the cloud the map draws at that moment', () {
      for (final type in [HazardType.fire, HazardType.leadDust, HazardType.chemicalSpill, HazardType.radiation]) {
        final hazard = _hazard(type);
        for (final place in [_at(4000), _at(6000, 900), _at(3000, -700), _at(8000, 1500), _at(9000, 2200)]) {
          final hours = plumeReachesAfter(hazard, place);
          if (hours == null) {
            expect(pointInPolygon(place, plumeAfter(hazard, 6)!.outline), isFalse, reason: '$type $place never');
            continue;
          }
          // The outline is drawn with corners, up to 1% inside the true
          // curve, so look a little either side of the moment.
          expect(
            pointInPolygon(place, plumeAfter(hazard, hours * 1.02 + 0.01)!.outline),
            isTrue,
            reason: '$type $place just after $hours h',
          );
          if (hours > 0.05) {
            expect(
              pointInPolygon(place, plumeAfter(hazard, hours * 0.98 - 0.01)!.outline),
              isFalse,
              reason: '$type $place just before $hours h',
            );
          }
        }
      }
    });

    test('never upwind, to the side, or past where the dust settles', () {
      final spill = _hazard(HazardType.chemicalSpill); // settles by 10 km
      expect(plumeReachesAfter(spill, _at(-2000)), isNull);
      expect(plumeReachesAfter(spill, _at(2000, 3000)), isNull);
      expect(plumeReachesAfter(spill, _at(14000)), isNull);
      expect(plumeReachesAfter(spill, _at(50)), 0);
    });

    test('in calm air it creeps out every way', () {
      final spill = _hazard(HazardType.chemicalSpill, wind: const Wind(fromDegrees: 0, speedKmh: 1));
      expect(plumeReachesAfter(spill, _at(-700)), closeTo(2, 0.02));
      expect(plumeReachesAfter(spill, _at(0, 700)), closeTo(2, 0.02));
      expect(plumeReachesAfter(spill, _at(5000)), isNull);
    });
  });

  group('the outlook', () {
    test('counts from when it was reported, not from now', () {
      final fresh = outlookFor(_at(9000), [_hazard(HazardType.fire)], now: _now);
      final old = outlookFor(_at(9000), [
        _hazard(HazardType.fire, reported: _now.subtract(const Duration(minutes: 20))),
      ], now: _now);
      expect(fresh.first!.arrives!.difference(old.first!.arrives!), const Duration(minutes: 20));
    });

    test('a planned release has not started', () {
      final at = _now.add(const Duration(hours: 1));
      final outlook = outlookFor(_at(0), [_hazard(HazardType.leadDust, planned: at)], now: _now);
      expect(outlook.first!.arrives, at);
      expect(outlook.stateAt(_now), OutlookState.soon);
      expect(outlook.stateAt(at), OutlookState.now);
    });

    test('the soonest of several leads', () {
      final outlook = outlookFor(_at(5000), [
        _hazard(HazardType.leadDust, id: 'slow', wind: const Wind(fromDegrees: 270, speedKmh: 6)),
        _hazard(HazardType.fire, id: 'fast', wind: const Wind(fromDegrees: 270, speedKmh: 30)),
        _hazard(HazardType.flood, id: 'far', at: _at(-3000), wind: null),
      ], now: _now);
      expect(outlook.first!.hazard.id, 'fast');
      expect(outlook.nearest!.metersAway, closeTo(5000, 20), reason: 'the flood is further');
      expect(outlook.stateAt(_now), OutlookState.soon);
      expect(outlook.stateAt(_now.add(const Duration(hours: 1))), OutlookState.now);
      expect(outlook.here(_now.add(const Duration(minutes: 30))).map((t) => t.hazard.id), ['fast']);
    });

    test('a drifting hazard with no wind is a maybe, not all clear', () {
      final near = outlookFor(_at(4000), [_hazard(HazardType.fire, wind: null)], now: _now);
      expect(near.stateAt(_now), OutlookState.soon);
      expect(near.uncertain, isNotNull);
      final far = outlookFor(_at(60000), [_hazard(HazardType.fire, wind: null)], now: _now);
      expect(far.stateAt(_now), OutlookState.clear);
    });

    test('a hazard that stays put only counts where it is', () {
      final flood = _hazard(HazardType.flood, wind: null);
      expect(outlookFor(_at(100), [flood], now: _now).stateAt(_now), OutlookState.now);
      expect(outlookFor(_at(2000), [flood], now: _now).stateAt(_now), OutlookState.clear);
    });

    test('a tsunami arrives at the speed of its wave', () {
      const depth = TsunamiDepth.deepOcean;
      final wave = _hazard(HazardType.tsunami, wind: null, tsunami: const TsunamiDetails(depth: depth));
      final place = _at(depth.speedMetersPerSecond * 1800);
      final arrives = outlookFor(place, [wave], now: _now).first!.arrives!;
      expect(arrives.difference(_now).inSeconds, closeTo(1800, 10));
    });
  });

  group('leaving in time', () {
    List<({LatLng at, Duration after})> drive(List<LatLng> points, {int minutesEach = 5}) => [
      for (final (i, p) in points.indexed) (at: p, after: Duration(minutes: i * minutesEach)),
    ];

    test('is set by the point the cloud nearly beats you to', () {
      final fire = _hazard(HazardType.fire);
      final route = drive([_at(9000), _at(9000, 1500), _at(9000, 6000)]);
      final expected = [
        for (final p in route)
          if (arrivalAt(fire, p.at) case final at?) at.subtract(p.after),
      ].reduce((a, b) => a.isBefore(b) ? a : b);
      final leave = leaveBy(route, [fire], now: _now);
      expect(leave.at, expected);
      expect(leave.because!.type, HazardType.fire);
      expect(leave.tooLate(_now), isFalse);
      expect(leave.tooLate(expected.add(const Duration(seconds: 1))), isTrue);
    });

    test('no deadline when nothing comes near the route', () {
      expect(leaveBy(drive([_at(-3000), _at(-6000)]), [_hazard(HazardType.fire)], now: _now).at, isNull);
    });

    test('starting inside it, only the road after you are out counts', () {
      final fire = _hazard(HazardType.fire, reported: _now.subtract(const Duration(hours: 1)));
      final out = drive([_at(3000), _at(3000, 700), _at(3000, 4000), _at(-5000, 4000)]);
      expect(leaveBy(out, [fire], now: _now).at, isNull);
      final back = drive([_at(3000), _at(3000, 4000), _at(4000)]);
      expect(leaveBy(back, [fire], now: _now).tooLate(_now), isTrue);
    });
  });

  test('the dial gives the next hour the most room, and turns both ways', () {
    expect(dialTime(0), Duration.zero);
    expect(dialTime(1), outlookHorizon);
    expect(dialTime(0.5), const Duration(minutes: 90));
    for (final m in [0, 1, 15, 60, 180, 360]) {
      expect(dialTime(dialTurn(Duration(minutes: m))).inSeconds, closeTo(m * 60, 1));
    }
  });

  group('the sentence', () {
    Statement say(
      LatLng place,
      List<Hazard> hazards, {
      Duration ahead = Duration.zero,
      bool here = true,
      bool sure = true,
    }) => describe(
      outlookFor(place, hazards, now: _now, confirmed: (_) => sure),
      _now.add(ahead),
      here: here,
      clock: _clock,
    );

    test('nothing reported', () {
      final s = say(_at(0), []);
      expect(s.headline, 'All clear around you');
      expect(s.state, OutlookState.clear);
      expect(say(_at(0), [], here: false).headline, 'All clear around this spot');
      expect(say(_at(0), [], ahead: const Duration(hours: 2)).headline, 'Still clear at 15:00');
    });

    test('a hazard on another continent is not the nearest anything', () {
      final far = say(const LatLng(51.5, -0.1), [_hazard(HazardType.flood)]);
      expect(far.state, OutlookState.clear);
      expect(far.detail, 'Nothing reported within 200 km.');
      expect(say(_at(150000), [_hazard(HazardType.flood)]).detail, startsWith('Nearest: flood, 150 km away'));
    });

    test('on its way: how long, and when', () {
      final s = say(_at(9000), [_hazard(HazardType.leadDust)]);
      expect(s.headline, matches(r'^Lead dust reaches you in \d+ min$'));
      expect(s.detail, contains('About 13:'));
      expect(s.detail, isNot(contains('one report')));
    });

    test('later on the dial: how far off it is, then in it', () {
      final hazards = [_hazard(HazardType.leadDust)];
      expect(
        say(_at(9000), hazards, ahead: const Duration(minutes: 15)).headline,
        matches(r'^At 13:15 it is [\d.]+ km from you$'),
      );
      final inside = say(_at(9000), hazards, ahead: const Duration(hours: 2));
      expect(inside.headline, 'At 15:00 you would be in the lead dust');
      expect(inside.state, OutlookState.now);
    });

    test('in it now: what to do', () {
      final s = say(_at(3000), [_hazard(HazardType.fire, reported: _now.subtract(const Duration(hours: 1)))]);
      expect(s.headline, 'You are in the smoke');
      expect(s.detail, startsWith('Go indoors'));
      expect(say(_at(20), [_hazard(HazardType.flood, wind: null)]).headline, 'Flood where you are');
    });

    test('says when only one person has reported it', () {
      expect(say(_at(9000), [_hazard(HazardType.leadDust)], sure: false).detail, endsWith('not confirmed yet.'));
    });

    test('a wave is a warning for the coast, not a certainty', () {
      final wave = _hazard(
        HazardType.tsunami,
        wind: null,
        tsunami: const TsunamiDetails(depth: TsunamiDepth.deepOcean),
      );
      final s = say(_at(300000), [wave]);
      expect(s.headline, startsWith('The first wave could reach you in'));
      expect(s.detail, contains('Only the coast'));
    });

    test('no wind known: could, and why', () {
      final s = say(_at(4000), [_hazard(HazardType.gasLeak, wind: null)]);
      expect(s.headline, 'Gas could reach you');
      expect(s.detail, contains('nobody has said which way the wind blows'));
    });

    test('every kind of hazard has a name on the wind and advice', () {
      for (final type in HazardType.values) {
        expect(driftName(type), isNotEmpty);
        expect(adviceFor(type).length, inInclusiveRange(10, 110), reason: type.name);
      }
    });
  });
}

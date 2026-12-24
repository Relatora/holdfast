import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/effects/nuclear_effects.dart';
import 'package:holdfast/hazards/effects/survival_odds.dart';
import 'package:holdfast/hazards/hazard_details.dart';

void main() {
  NuclearDetails bomb(double kt, [BurstType burst = BurstType.air]) => NuclearDetails(yieldKt: kt, burst: burst);
  double ring(NuclearDetails b, RingKind k) => nuclearEffects(b).firstWhere((r) => r.kind == k).radiusMeters;

  test('nobody lives in the fireball, and everybody far away does', () {
    for (final preset in NuclearPreset.values) {
      final b = bomb(preset.yieldKt);
      for (final s in Shelter.values) {
        expect(survivalOdds(b, ring(b, RingKind.fireball) * 0.9, s), 0, reason: preset.name);
        expect(survivalOdds(b, ring(b, RingKind.lightBlast) * 4, s), closeTo(1, 0.001), reason: preset.name);
      }
    }
  });

  test('further away and better sheltered is never worse', () {
    for (final preset in NuclearPreset.values) {
      for (final burst in BurstType.values) {
        final b = bomb(preset.yieldKt, burst);
        for (final s in Shelter.values) {
          var before = 0.0;
          for (var m = 50.0; m < 150000; m *= 1.07) {
            final odds = survivalOdds(b, m, s);
            expect(odds, inInclusiveRange(0, 1));
            expect(odds, greaterThanOrEqualTo(before - 1e-9), reason: '${preset.name} ${s.name} at $m');
            before = odds;
          }
        }
        for (var m = 50.0; m < 150000; m *= 1.3) {
          final [outside, house, basement] = [for (final s in Shelter.values) survivalOdds(b, m, s)];
          expect(house, greaterThanOrEqualTo(outside));
          expect(basement, greaterThanOrEqualTo(house));
        }
      }
    }
  });

  test('a bigger bomb is never kinder at the same distance', () {
    for (final s in Shelter.values) {
      var before = 1.0;
      for (var kt = 0.02; kt < 50000; kt *= 2) {
        final odds = survivalOdds(bomb(kt), 3000, s);
        expect(odds, lessThanOrEqualTo(before + 1e-9));
        before = odds;
      }
    }
  });

  test('in a home it agrees with the published death rates at the blast rings', () {
    // A megaton, where the blast decides and radiation has faded.
    final b = bomb(1000);
    // OTA 1979: half die between 5 and 12 psi, 5% between 2 and 5.
    final at5 = ring(b, RingKind.moderateBlast);
    final at20 = ring(b, RingKind.heavyBlast);
    expect(survivalOdds(b, at5, Shelter.house), closeTo(0.8, 0.02));
    expect(survivalOdds(b, at5 * 0.72, Shelter.house), closeTo(0.5, 0.12));
    expect(survivalOdds(b, at20, Shelter.house), lessThan(0.02));
  });

  test('it is said in words no finer than it is known', () {
    expect(oddsLabel(0.004), 'Under 1 in 100');
    expect(oddsLabel(0.03), '3 in 100');
    expect(oddsLabel(0.53), '55 in 100');
    expect(oddsLabel(0.99), 'Nearly all');
    expect(blastArrives(3500).inSeconds, 10);
  });
}

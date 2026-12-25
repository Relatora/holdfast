import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/standing.dart';
import 'package:holdfast/location/locator.dart';
import 'package:latlong2/latlong.dart';

void main() {
  final start = DateTime.utc(2026, 12, 25, 12);
  DateTime at(int seconds) => start.add(Duration(seconds: seconds));
  Fix fix(int seconds, {double? speed, double north = 0, double off = 5, FixSource source = FixSource.gps}) => Fix(
    at: LatLng(-36.85 + north / 111320, 174.76),
    accuracyMeters: off,
    source: source,
    time: at(seconds),
    speedMps: speed,
  );

  test('stands once it has stood for a moment, and not when it rolls on', () {
    final standing = Standing();
    expect(standing.still(at(0)), isFalse, reason: 'nothing is known yet');
    standing.saw(fix(0, speed: 14));
    standing.saw(fix(1, speed: 0));
    expect(standing.still(at(1)), isFalse, reason: 'only just');
    for (var s = 2; s <= 11; s++) {
      standing.saw(fix(s, speed: 0.2));
    }
    expect(standing.still(at(11)), isTrue);
    standing.saw(fix(12, speed: 2));
    expect(standing.still(at(12)), isFalse);
  });

  test('a position that stopped coming says nothing', () {
    final standing = Standing();
    for (var s = 0; s <= 11; s++) {
      standing.saw(fix(s, speed: 0));
    }
    expect(standing.still(at(12)), isTrue);
    expect(standing.still(at(30)), isFalse);
  });

  test('without a measured speed it goes by the distance', () {
    final standing = Standing();
    for (var s = 0; s <= 11; s++) {
      standing.saw(fix(s, north: s.isEven ? 0 : 4));
    }
    expect(standing.still(at(11)), isTrue, reason: 'GPS drifts');
    standing.saw(fix(12, north: 40));
    expect(standing.still(at(12)), isFalse);
  });

  test('rough positions, as in a tunnel, say nothing', () {
    final standing = Standing();
    for (var s = 0; s <= 30; s++) {
      standing.saw(fix(s, north: s * 14, off: 800));
      expect(standing.still(at(s)), isFalse);
    }
    for (var s = 31; s <= 60; s++) {
      standing.saw(fix(s, source: FixSource.network));
      expect(standing.still(at(s)), isFalse);
    }
  });

  test('a speed of nought that is wrong does not fool it', () {
    final standing = Standing();
    for (var s = 0; s <= 30; s++) {
      standing.saw(fix(s, speed: 0, north: s * 14));
      expect(standing.still(at(s)), isFalse);
    }
  });
}

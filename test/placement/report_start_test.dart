import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/location/locator.dart';
import 'package:holdfast/placement/report_start.dart';
import 'package:latlong2/latlong.dart';

const _you = LatLng(42.97, -82.40);
const _middle = LatLng(42.98, -82.38);
const _pressed = LatLng(42.99, -82.36);
final _now = DateTime(2026, 12, 23, 15);

Fix _fix({double accuracy = 12, Duration age = const Duration(seconds: 30)}) =>
    Fix(at: _you, accuracyMeters: accuracy, source: FixSource.gps, time: _now.subtract(age));

ReportStart _start({Fix? fix, LatLng? pressed, bool inView = true, double zoom = 16}) =>
    ReportStart.onMap(centre: _middle, zoom: zoom, now: _now, inView: (_) => inView, pressed: pressed, fix: fix);

void main() {
  test('where you are, when that is known and on screen', () {
    final start = _start(fix: _fix());
    expect(start.at, _you);
    expect(start.spot, ReportSpot.you);
    expect(start.quick, isTrue);
  });

  test('the spot you pressed comes before where you are', () {
    final start = _start(fix: _fix(), pressed: _pressed);
    expect(start.at, _pressed);
    expect(start.spot, ReportSpot.pressed);
    expect(start.quick, isTrue);
  });

  test('a press on a map of the whole region still has to be put in place', () {
    final start = _start(fix: _fix(), pressed: _pressed, zoom: 9);
    expect(start.at, _pressed);
    expect(start.quick, isFalse);
    expect(start.chosen, isTrue, reason: 'a later position must not move it');
  });

  test('looking at another city, a report is about what you are looking at', () {
    final start = _start(fix: _fix(), inView: false);
    expect(start.at, _middle);
    expect(start.quick, isFalse);
  });

  test('an old or rough position is a place to start from, not an answer', () {
    for (final fix in [_fix(age: const Duration(minutes: 5)), _fix(accuracy: 600)]) {
      final start = _start(fix: fix);
      expect(start.at, _you);
      expect(start.spot, ReportSpot.pin, reason: 'it has to be looked at');
      expect(start.quick, isFalse);
    }
    expect(_start(fix: _fix(accuracy: 5000)).at, _middle, reason: 'the wrong side of the city is no help');
  });

  test('without a position it is the middle of the map', () {
    final start = _start();
    expect(start.at, _middle);
    expect(start.quick, isFalse);
  });
}

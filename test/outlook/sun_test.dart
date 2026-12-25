import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/outlook/sun.dart';
import 'package:latlong2/latlong.dart';

void main() {
  const greenwich = LatLng(51.4779, 0), equator = LatLng(0, 0);

  test('the sun is overhead on the equator at noon on an equinox', () {
    expect(sunElevation(equator, DateTime.utc(2026, 3, 20, 12)), greaterThan(87));
  });

  test('noon heights at the solstices match the tilt of the earth', () {
    expect(sunElevation(greenwich, DateTime.utc(2026, 6, 21, 12)), closeTo(90 - 51.48 + 23.44, 0.3));
    expect(sunElevation(greenwich, DateTime.utc(2026, 12, 21, 12)), closeTo(90 - 51.48 - 23.44, 0.3));
  });

  test('sunset on the winter solstice at Greenwich is about 15:53', () {
    final sunset = nextSunset(greenwich, DateTime.utc(2026, 12, 21, 12))!;
    expect(sunset.difference(DateTime.utc(2026, 12, 21, 15, 53)).inMinutes.abs(), lessThanOrEqualTo(3));
  });

  test('a time of day only means something near the clock it is read from', () {
    final now = DateTime(2026, 12, 24, 12);
    // Where the sun and this device's clock agree, wherever this runs.
    final here = now.timeZoneOffset.inMinutes / 60 * 15;
    double around(double lon) => (lon + 540) % 360 - 180;
    expect(keepsOtherHours(LatLng(0, around(here)), now), isFalse);
    expect(keepsOtherHours(LatLng(0, around(here + 45)), now), isFalse, reason: 'the far end of a wide time zone');
    expect(keepsOtherHours(LatLng(0, around(here - 45)), now), isFalse);
    expect(keepsOtherHours(LatLng(0, around(here + 90)), now), isTrue);
    expect(keepsOtherHours(LatLng(0, around(here + 180)), now), isTrue);
  });

  test('no sunset once it is dark, nor in the midnight sun', () {
    expect(nextSunset(greenwich, DateTime.utc(2026, 12, 21, 18)), isNull);
    expect(nextSunset(const LatLng(78, 15), DateTime.utc(2026, 6, 21, 18)), isNull);
    expect(isDark(const LatLng(78, 15), DateTime.utc(2026, 6, 21, 23)), isFalse);
  });
}

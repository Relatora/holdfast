/// Where the sun is, for the dial: it crosses the horizon as a sun and
/// carries on as a moon once it has set. In a power cut, how much daylight
/// is left is half the plan.
///
/// Plain arithmetic (the usual low-precision solar position formulas, good
/// to about a minute), so it needs no network and no tables.
library;

import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

const _rad = math.pi / 180;

/// How high the sun stands over [place] at [at], in degrees; negative below
/// the horizon.
double sunElevation(LatLng place, DateTime at) {
  final days = at.toUtc().difference(DateTime.utc(2000, 1, 1, 12)).inSeconds / Duration.secondsPerDay;
  final mean = (357.529 + 0.98560028 * days) * _rad;
  final longitude = (280.459 + 0.98564736 * days + 1.915 * math.sin(mean) + 0.020 * math.sin(2 * mean)) * _rad;
  const tilt = 23.439 * _rad;
  final declination = math.asin(math.sin(tilt) * math.sin(longitude));
  final ascension = math.atan2(math.cos(tilt) * math.sin(longitude), math.cos(longitude));
  final sidereal = (280.46062 + 360.98564737 * days + place.longitude) * _rad;
  final latitude = place.latitude * _rad;
  return math.asin(
        math.sin(latitude) * math.sin(declination) +
            math.cos(latitude) * math.cos(declination) * math.cos(sidereal - ascension),
      ) /
      _rad;
}

/// Set, counting the sun's own width and the air bending its light.
bool isDark(LatLng place, DateTime at) => sunElevation(place, at) < -0.833;

/// The next sunset within [within] of [from], to the minute; null when the
/// sun doesn't set by then, or already has.
DateTime? nextSunset(LatLng place, DateTime from, {Duration within = const Duration(hours: 6)}) {
  if (isDark(place, from)) return null;
  for (var minutes = 10; minutes <= within.inMinutes; minutes += 10) {
    if (!isDark(place, from.add(Duration(minutes: minutes)))) continue;
    for (var m = minutes - 9; m < minutes; m++) {
      final at = from.add(Duration(minutes: m));
      if (isDark(place, at)) return at;
    }
    return from.add(Duration(minutes: minutes));
  }
  return null;
}

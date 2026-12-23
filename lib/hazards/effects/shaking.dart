/// How strongly an earthquake shook a place, and for how long it matters.
///
/// Plain Dart. An earthquake is unlike every other hazard here: it is over
/// in a minute, and what it leaves behind is aftershocks and weakened
/// buildings, spread over a whole region. So it has no danger zone: nothing
/// in this file reaches the routes, which would otherwise refuse to cross a
/// city because the ground shook there this morning. It feeds the panel's
/// sentence and the rings on the map, and nothing else.
library;

import 'dart:math' as math;

import '../../pois/poi.dart' show distanceMeters;
import '../hazard.dart';
import '../hazard_details.dart';

/// Shaking on the Modified Mercalli scale at which most people indoors
/// notice, and at which weaker buildings start to be damaged.
const feltIntensity = 4.0, strongIntensity = 6.0;

/// The likely shaking, on the Modified Mercalli scale, [meters] along the
/// ground from the epicentre of [quake].
///
/// From Allen, Wald and Worden (2012), "Intensity attenuation for active
/// crustal regions", Journal of Seismology 16, in its version for the
/// distance to the hypocentre, so a deep earthquake shakes the ground above
/// it less. It is an average: soft ground shakes harder than rock, the old
/// rock of eastern North America carries shaking further, and beside a large
/// earthquake's long fault it is stronger than the epicentre suggests.
double shakingAt(QuakeDetails quake, double meters) {
  final m = quake.magnitude;
  final km = math.sqrt(math.pow(meters / 1000, 2) + math.pow(quake.depthKm, 2));
  final near = -0.209 + 2.042 * math.exp(m - 5);
  var intensity = 2.085 + 1.428 * m - 1.402 * math.log(math.sqrt(km * km + near * near));
  if (km > 50) intensity += 0.078 * math.log(km / 50);
  return intensity.clamp(1, 10).toDouble();
}

/// How far from the epicentre the shaking reaches [intensity]; 0 when it
/// doesn't anywhere.
double shakingRadiusMeters(QuakeDetails quake, double intensity) {
  if (shakingAt(quake, 0) < intensity) return 0;
  // It only falls with distance, so halve the gap until it is a few metres.
  var near = 0.0, far = 3000000.0;
  while (far - near > 50) {
    final middle = (near + far) / 2;
    if (shakingAt(quake, middle) >= intensity) {
      near = middle;
    } else {
      far = middle;
    }
  }
  return near;
}

/// How far around a report without a magnitude somebody else is likely to
/// have felt the same earthquake.
const _reportedFeltMeters = 20000.0;

/// What an earthquake means for one place.
class Shaken {
  const Shaken({required this.until, this.intensity});

  /// Until when the panel should still speak of it. Aftershocks are most
  /// frequent in the first day, and only worth a warning where the first
  /// one was strong.
  final DateTime until;

  /// Null for a report by someone who felt it: no magnitude, no estimate.
  final double? intensity;

  bool get strong => (intensity ?? 0) >= strongIntensity;
}

/// How [hazard] shook a place [meters] away, or null when it isn't an
/// earthquake or wasn't felt there.
Shaken? shakenBy(Hazard hazard, double meters) {
  if (hazard.type != HazardType.earthquake) return null;
  final quake = hazard.quake;
  if (quake == null) {
    return meters <= _reportedFeltMeters ? Shaken(until: hazard.reportedAt.add(const Duration(hours: 3))) : null;
  }
  final intensity = shakingAt(quake, meters);
  if (intensity < feltIntensity) return null;
  return Shaken(
    until: hazard.reportedAt.add(Duration(hours: intensity >= strongIntensity ? 24 : 3)),
    intensity: intensity,
  );
}

/// How far away an earthquake is still news. The feed covers the whole
/// world, and there are a dozen a day: beyond this, unless it was felt here,
/// one is only a marker on the map.
const _newsMeters = 500000.0;

/// Whether [hazard] is an earthquake on some other part of the globe, to be
/// left out of what is said about [latitude], [longitude].
bool isDistantQuake(Hazard hazard, double latitude, double longitude) {
  if (hazard.type != HazardType.earthquake) return false;
  final meters = distanceMeters(latitude, longitude, hazard.latitude, hazard.longitude);
  return meters > _newsMeters && shakenBy(hazard, meters) == null;
}

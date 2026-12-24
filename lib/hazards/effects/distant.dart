/// What is on the map but too far off to matter where you are.
///
/// Plain Dart. People report what is around them, but a feed covers the
/// whole world or a whole continent: a dozen earthquakes a day, and hundreds
/// of wildfires in summer. All of them are on the map. Beyond these distances
/// they stay out of the panel's sentence, the warnings and the counts.
library;

import '../../pois/poi.dart' show distanceMeters;
import '../hazard.dart';
import 'danger_zone.dart';
import 'shaking.dart';

/// How far away an earthquake is still news, unless it was felt here.
const quakeNewsMeters = 500000.0;

/// The same for a wildfire, from its edge. Thick smoke seldom gets further.
const fireNewsMeters = 200000.0;

/// How far away the nearest hazard is still worth naming where all is clear.
/// Beyond it "nearest" is no comfort and no use: another city, or another
/// continent.
const nearbyNewsMeters = 200000.0;

/// Whether [hazard] is one of a feed's on some other part of the globe, to be
/// left out of what is said about [latitude], [longitude].
bool isDistant(Hazard hazard, double latitude, double longitude) {
  double meters() => distanceMeters(latitude, longitude, hazard.latitude, hazard.longitude);
  return switch (hazard.type) {
    HazardType.earthquake => meters() > quakeNewsMeters && shakenBy(hazard, meters()) == null,
    HazardType.fire when hazard.official => meters() - dangerZoneMeters(hazard) > fireNewsMeters,
    _ => false,
  };
}

/// "3 distant earthquakes", "1 distant earthquake and 12 distant fires".
String describeDistant(Iterable<Hazard> hazards) {
  final fires = hazards.where((h) => h.type == HazardType.fire).length, quakes = hazards.length - fires;
  String count(int n, String what) => '$n distant $what${n == 1 ? '' : 's'}';
  return [if (quakes > 0) count(quakes, 'earthquake'), if (fires > 0) count(fires, 'fire')].join(' and ');
}

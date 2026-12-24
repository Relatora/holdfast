/// What is on the map but too far off to matter where you are.
///
/// Plain Dart. People report what is around them, but a feed covers the
/// whole world or a whole continent: a dozen earthquakes a day, and hundreds
/// of wildfires in summer, and some volcano is always erupting. All of them are on the map. Beyond these distances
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

/// The same for an eruption. The highest ash comes down this far off.
const eruptionNewsMeters = 300000.0;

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
    HazardType.volcanicEruption when hazard.official => meters() > eruptionNewsMeters,
    _ => false,
  };
}

/// "3 distant earthquakes", "2 distant earthquakes, 1 distant eruption and 12
/// distant fires".
String describeDistant(Iterable<Hazard> hazards) {
  String? count(HazardType type, String what) => switch (hazards.where((h) => h.type == type).length) {
    0 => null,
    1 => '1 distant $what',
    final n => '$n distant ${what}s',
  };
  final parts = [
    ?count(HazardType.earthquake, 'earthquake'),
    ?count(HazardType.volcanicEruption, 'eruption'),
    ?count(HazardType.fire, 'fire'),
  ];
  return [
    if (parts.length > 1) parts.take(parts.length - 1).join(', '),
    ...parts.skip(parts.length - 1),
  ].join(' and ');
}

/// How far away each kind in [hazards] has to be to count as distant.
String describeDistantRule(Iterable<Hazard> hazards) => [
  for (final (type, rule) in const [
    (HazardType.earthquake, 'Earthquakes over 500 km away and not felt here'),
    (HazardType.volcanicEruption, 'Eruptions over 300 km away'),
    (HazardType.fire, 'Wildfires over 200 km away'),
  ])
    if (hazards.any((h) => h.type == type)) '$rule. ',
].followedBy(['They are on the map either way.']).join();

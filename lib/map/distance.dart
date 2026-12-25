import 'dart:math' as math;

const _rad = math.pi / 180, _earth = 6371000.0;

/// Great-circle distance in metres (haversine). Accurate to well under 1%
/// at city scale, which is all "nearest supplies" needs.
double distanceMeters(double lat1, double lon1, double lat2, double lon2) {
  // A route search asks this for every junction it sees, a million times.
  final up = math.sin((lat2 - lat1) * _rad / 2), across = math.sin((lon2 - lon1) * _rad / 2);
  final a = up * up + math.cos(lat1 * _rad) * math.cos(lat2 * _rad) * across * across;
  return 2 * _earth * math.asin(math.sqrt(a));
}

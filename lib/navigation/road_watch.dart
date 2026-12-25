/// What a driver is warned of by the road itself: a stop sign or a railway
/// crossing coming up, and going faster than the signs allow.
///
/// Plain Dart. Neither warning may flicker: a sign that has been shown stays
/// until it is passed, and a speed counts once it has lasted.
library;

import 'package:latlong2/latlong.dart';

import '../routing/road_signs.dart';
import 'route_track.dart';

/// A sign you are about to come to.
class SignAhead {
  const SignAhead(this.sign, this.meters, this.at);
  final RoadSign sign;

  /// How far it still is.
  final double meters;
  final LatLng at;

  /// Whether [other] is the same sign: after planning again it is another
  /// distance along another route, and still in the same place.
  bool isSameAs(SignAhead? other) =>
      other != null && other.sign == sign && const Distance().distance(at, other.at) < RouteTrack.sameSignMeters;
}

class SignWatch {
  SignAhead? _shown;

  /// The sign to warn of now, eight seconds ahead at [pace] metres a second.
  /// Not of traffic lights: those are hard to miss, and often green.
  SignAhead? update(RouteTrack track, NavProgress progress, double pace) {
    final along = progress.alongMeters;
    final next = progress.state != NavState.guiding
        ? null
        : track.signs.where((s) => s.sign.warns && s.alongMeters > along - 5).firstOrNull;
    if (next == null) return _shown = null;
    final ahead = SignAhead(next.sign, next.alongMeters - along, track.pointAt(next.alongMeters));
    // Braking for it brings the eight seconds closer than the sign.
    final due = ahead.meters <= (pace * 8).clamp(60.0, 250.0) || ahead.isSameAs(_shown);
    return _shown = due ? ahead : null;
  }
}

/// Whether you are over the limit. It takes a few seconds to say so, and to
/// take it back you have to be properly under it: nobody drives at exactly
/// the limit, and a gauge that blinks at 51 is one you stop looking at.
class SpeedWatch {
  static const patience = Duration(seconds: 3);

  bool _over = false;
  DateTime? _since;

  bool update(double? kmh, SpeedLimit? limit, DateTime now) {
    if (kmh == null || limit == null || kmh <= limit.kmh + (_over ? 1 : 0)) {
      _since = null;
      return _over = false;
    }
    if (_over) return true;
    if (!limit.isBrokenBy(kmh)) {
      _since = null;
      return false;
    }
    final since = _since ??= now;
    return _over = now.difference(since) >= patience;
  }
}

/// What a driver is told of by the road itself: a stop sign, a railway
/// crossing or traffic lights coming up, and going faster than the signs
/// allow.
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

  /// The traffic lights you have already stopped at.
  SignAhead? _waitedAt;

  /// The sign to tell of now: a stop sign or a railway crossing eight seconds
  /// ahead at [pace] metres a second, or else, with [lights], traffic lights
  /// six seconds ahead.
  SignAhead? update(RouteTrack track, NavProgress progress, double pace, {bool lights = true}) {
    if (progress.state != NavState.guiding) return _shown = null;
    final along = progress.alongMeters;
    SignAhead? next(bool Function(RoadSign sign) wanted) {
      final sign = track.signs.where((s) => wanted(s.sign) && s.alongMeters > along - 5).firstOrNull;
      return sign == null ? null : SignAhead(sign.sign, sign.alongMeters - along, track.pointAt(sign.alongMeters));
    }

    // Braking for it brings the seconds closer than the sign.
    bool due(SignAhead ahead, double within) => ahead.meters <= within || ahead.isSameAs(_shown);
    // First what has to be stopped at, also with lights before it.
    final sign = next((s) => s.warns);
    if (sign != null && due(sign, (pace * 8).clamp(60.0, 250.0))) return _shown = sign;
    final light = lights ? next((s) => !s.warns) : null;
    if (light == null || !due(light, (pace * 6).clamp(40.0, 160.0))) return _shown = null;
    // A nudge has done its work once you stand there waiting for green.
    if (pace < 1.5) _waitedAt = light;
    return _shown = light.isSameAs(_waitedAt) ? null : light;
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

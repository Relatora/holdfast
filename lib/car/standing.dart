/// Tells standing still from driving, by the positions that come in.
library;

import 'dart:math' as math;

import '../location/locator.dart';
import '../pois/poi.dart' show distanceMeters;

/// Whether the car stands, for what may only move on its screen when it does.
/// When in doubt it doesn't: no position, a rough or old one, or too short a
/// stop.
/// It can't tell a long red light from a parking space.
class Standing {
  /// Slower than anybody drives, and faster than a parked GPS drifts.
  static const _walking = 0.7;

  /// A position that may be further off than this can't tell standing from
  /// driving, as in a tunnel.
  static const _sharp = 30;

  static const _long = Duration(seconds: 10), _old = Duration(seconds: 6);

  /// The first and the last position of this stop.
  Fix? _first, _last;

  void saw(Fix fix) {
    final first = _first;
    final speed = fix.speedMps;
    // Some devices give no speed, or nought for one they didn't measure: so
    // it must not have left the spot either, by more than it may be off.
    final left =
        first != null &&
        distanceMeters(first.at.latitude, first.at.longitude, fix.at.latitude, fix.at.longitude) >
            math.max(15, fix.accuracyMeters);
    final rough = fix.approximate || fix.accuracyMeters > _sharp;
    final moves = rough || left || (speed != null && speed > _walking);
    _first = moves ? null : first ?? fix;
    _last = fix;
  }

  bool still(DateTime now) => switch ((_first, _last)) {
    (final first?, final last?) => last.time.difference(first.time) >= _long && now.difference(last.time).abs() < _old,
    _ => false,
  };
}

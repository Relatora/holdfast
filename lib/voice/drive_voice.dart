/// What to say on the road, and when.
///
/// Plain Dart: positions go in, sentences come out, and most of the time
/// nothing does. Each turn is told up to three times: well ahead, close by,
/// and at the turn itself.
library;

import '../navigation/route_track.dart';
import '../routing/router.dart';

class DriveVoice {
  DriveVoice(this.track, {required this.destination});

  RouteTrack track;
  final String destination;

  bool _started = false;
  bool _lost = false, _failed = false, _arrived = false;
  final Set<String> _warned = {};
  int _stopsDone = 0;

  /// The turn being told, and how close it was when last told: 3 is well
  /// ahead, 1 is at the turn.
  double? _turnAt;
  int _told = 4;

  /// You are at a turn: the moment to feel it, with the phone in a pocket.
  bool get atTurn => _told == 1;

  /// The words for where you are now, or null. [pace] is how fast the road
  /// goes by, in metres a second: faster than [NavProgress] says in a
  /// preview that is played at speed.
  String? update(NavProgress p, {required double pace, HazardAhead? alert, bool rerouteFailed = false}) {
    if (_arrived) return null;
    if (p.state == NavState.arrived) {
      _arrived = true;
      return 'You have arrived at $destination.';
    }
    if (p.state == NavState.offRoute) {
      if (rerouteFailed && !_failed) {
        _failed = _lost = true;
        return 'No other way from here. Head back to the route.';
      }
      if (_lost) return null;
      _lost = true;
      return 'You are off the route.';
    }
    _failed = false;

    if (p.stopsDone > _stopsDone) {
      _stopsDone = p.stopsDone;
      final next = _stopsDone < track.stops.length ? track.stops[_stopsDone].label : destination;
      return 'You have reached ${track.stops[_stopsDone - 1].label}. Next, $next.';
    }

    // A hazard goes before a turn: the turn is told again as it gets closer.
    if (alert != null && _warned.add(alert.hazard.id)) return _warn(alert);

    final turn = _turn(p, pace);
    if (_lost) {
      _lost = false;
      return ['New route.', ?turn].join(' ');
    }
    if (!_started) {
      _started = true;
      final first = track.steps.firstOrNull;
      return [if (first != null) '${first.step.instruction}.', ?turn].join(' ');
    }
    return turn;
  }

  /// Guidance planned again. What was told about the old turns is void.
  void replan(RouteTrack next) {
    track = next;
    _stopsDone = 0;
    _lost = true;
    _turnAt = null;
    _told = 4;
  }

  String? _turn(NavProgress p, double pace) {
    final next = p.next;
    if (next == null) return null;
    if (_turnAt != next.alongMeters) {
      _turnAt = next.alongMeters;
      _told = 4;
    }
    final away = p.toNextMeters;
    // In seconds, so that it is as much warning on a motorway as on foot,
    // and never so late or so early that it is no use.
    final at = (pace * 4).clamp(12.0, 90.0);
    final close = (pace * 14).clamp(45.0, 450.0);
    final ahead = (pace * 45).clamp(150.0, 2000.0);
    final now = away <= at
        ? 1
        : away <= close
        ? 2
        : away <= ahead
        ? 3
        : 4;
    if (now >= _told) return null;
    // Just told, and about to be told again: once is enough.
    final skip = now == 3 && away < close * 1.6;
    _told = now;
    if (skip) return null;
    final what = next.step.instruction;
    if (now == 1) {
      // The arrival speaks for itself.
      if (next.step.turn == Turn.arrive) return null;
      final then = p.then;
      return then == null ? '$what.' : '$what, then ${_lower(then.step.instruction)}.';
    }
    return 'In ${spokenDistance(away)}, ${_lower(what)}.';
  }

  static String _warn(HazardAhead alert) {
    final what = alert.hazard.kindLabel;
    if (alert.aheadMeters < 15) return '$what here.';
    final where = alert.clearanceMeters <= 0 ? 'on the route' : 'beside the route';
    return '$what $where in ${spokenDistance(alert.aheadMeters)}.';
  }

  static String _lower(String s) => s.isEmpty ? s : s[0].toLowerCase() + s.substring(1);
}

/// "300 metres", "1.5 kilometres": rounded the way people say it.
String spokenDistance(double metres) {
  if (metres < 95) return '${(metres / 10).round().clamp(1, 9) * 10} metres';
  if (metres < 975) return '${(metres / 50).round() * 50} metres';
  final km = metres < 9950 ? (metres / 100).round() / 10 : (metres / 1000).round().toDouble();
  if (km == 1) return '1 kilometre';
  return '${km == km.roundToDouble() ? km.round() : km} kilometres';
}

/// What to say on the road, and when.
///
/// Plain Dart: positions go in, sentences come out, and most of the time
/// nothing does. Each turn is told up to three times: well ahead, close by,
/// and at the turn itself. Every sentence has a short sound to go in its
/// place, for those who want a quieter drive.
library;

import 'package:latlong2/latlong.dart';

import '../hazards/hazard.dart';
import '../navigation/road_watch.dart';
import '../navigation/route_track.dart';
import '../routing/lanes.dart';
import '../routing/road_signs.dart';
import '../routing/router.dart';
import 'cues.dart';
import 'sayable.dart';

/// Something to tell the driver: in [words], or as a [cue] where those are
/// not wanted.
class Told {
  const Told(this.words, this.cue, {this.after = false, this.atTurn = false});

  /// Null when a sound says enough.
  final String? words;

  /// Null when it isn't worth a sound.
  final Cue? cue;

  /// It can wait until the sentence before it is finished.
  final bool after;

  /// You are at a turn: the moment to feel it, with the phone in a pocket.
  final bool atTurn;
}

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

  /// The sign last told of, and where you were when a stop sign was last put
  /// into words.
  SignAhead? _sign;
  LatLng? _saidStop;

  /// Where you were when traffic lights last made a sound.
  LatLng? _nudged;

  /// What to tell where you are now, or null. [pace] is how fast the road
  /// goes by, in metres a second: faster than [NavProgress] says in a
  /// preview that is played at speed.
  Told? update(
    NavProgress p, {
    required double pace,
    HazardAhead? alert,
    SignAhead? sign,
    bool rerouteFailed = false,
  }) => _news(p, pace, alert, rerouteFailed) ?? _signAhead(p, pace, sign);

  Told? _news(NavProgress p, double pace, HazardAhead? alert, bool rerouteFailed) {
    if (_arrived) return null;
    if (p.state == NavState.arrived) {
      _arrived = true;
      final there = sayable(destination);
      return Told(there == null ? 'You have arrived.' : 'You have arrived at $there.', Cue.arrived);
    }
    if (p.state == NavState.offRoute) {
      if (rerouteFailed && !_failed) {
        _failed = _lost = true;
        return const Told('No other way from here. Head back to the route.', Cue.lost);
      }
      if (_lost) return null;
      _lost = true;
      return const Told('You are off the route.', Cue.lost);
    }
    _failed = false;

    if (p.stopsDone > _stopsDone) {
      _stopsDone = p.stopsDone;
      final next = _stopsDone < track.stops.length ? track.stops[_stopsDone].label : destination;
      final here = sayable(track.stops[_stopsDone - 1].label) ?? 'your stop', then = sayable(next);
      return Told('You have reached $here.${then == null ? '' : ' Next, $then.'}', Cue.arrived);
    }

    // A hazard goes before a turn: the turn is told again as it gets closer.
    if (alert != null && _isNews(alert.hazard)) return Told(_warn(alert), Cue.hazard);

    final turn = _turn(p, pace);
    if (_lost) {
      _lost = false;
      return Told(['New route.', ?turn?.words].join(' '), Cue.route);
    }
    if (!_started) {
      _started = true;
      final first = track.steps.firstOrNull;
      return Told([if (first != null) '${first.step.spoken}.', ?turn?.words].join(' '), Cue.route);
    }
    return turn;
  }

  /// Whether nothing was said of [hazard] yet. From now on something was.
  bool _isNews(Hazard hazard) {
    final ids = hazard.reportIds, news = !ids.any(_warned.contains);
    _warned.addAll(ids);
    return news;
  }

  /// [hazard] is in the way at [meters], and [cost] is what going round it
  /// takes. It isn't told of again further on.
  Told offer(Hazard hazard, double meters, String cost) {
    _warned.addAll(hazard.reportIds);
    return Told('${hazard.kindLabel} in ${spokenDistance(meters)}. $cost', Cue.hazard);
  }

  /// Guidance planned again. What was told about the old turns is void.
  void replan(RouteTrack next) {
    track = next;
    _stopsDone = 0;
    _lost = true;
    _turnAt = null;
    _told = 4;
  }

  /// A stop sign or a railway crossing ahead, each told once. Where there is
  /// a stop sign on every corner a knock is enough, and in a queue that crawls
  /// up to one nothing is. Traffic lights are never worth words, and in a
  /// street full of them not each is worth a sound.
  Told? _signAhead(NavProgress p, double pace, SignAhead? sign) {
    if (sign == null || sign.isSameAs(_sign)) return null;
    _sign = sign;
    if (pace < 3) return null;
    if (sign.sign == RoadSign.rail) return const Told('Railway crossing ahead.', Cue.railway, after: true);
    if (sign.sign == RoadSign.light) {
      if (_nudged case final last? when const Distance().distance(last, p.at) < 250) return null;
      _nudged = p.at;
      return const Told(null, Cue.light);
    }
    final last = _saidStop;
    if (last != null && const Distance().distance(last, p.at) < 600) return const Told(null, Cue.stopSign);
    _saidStop = p.at;
    return const Told('Stop sign ahead.', Cue.stopSign, after: true);
  }

  /// The sign that stands right before the turn at [along], in words: it then
  /// needs no sentence or sound of its own.
  String _atSign(NavProgress p, double along) {
    final sign = track.signs
        .where((s) => s.sign != RoadSign.rail && s.alongMeters > along - 40 && s.alongMeters < along + 15)
        .firstOrNull;
    if (sign == null || sign.alongMeters <= p.alongMeters) return '';
    _sign = SignAhead(sign.sign, sign.alongMeters - p.alongMeters, track.pointAt(sign.alongMeters));
    if (sign.sign == RoadSign.light) return 'at the traffic lights, ';
    _saidStop = p.at;
    return 'at the stop sign, ';
  }

  Told? _turn(NavProgress p, double pace) {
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
    final what = next.step.spoken;
    // In time to change over, and not once you are at the turn.
    final lanes = now == 1 ? null : laneWords(next.step.lanes);
    if (now == 1) {
      // The arrival speaks for itself.
      if (next.step.turn == Turn.arrive) return null;
      final then = p.then;
      return Told(
        then == null ? '$what.' : '$what, then ${_lower(then.step.spoken)}.',
        _cueOf(next.step.turn),
        atTurn: true,
      );
    }
    // Well ahead there is nothing to do yet, so no sound either.
    return Told(
      'In ${spokenDistance(away)}, ${now == 2 ? _atSign(p, next.alongMeters) : ''}${_lower(what)}.'
      '${lanes == null ? '' : ' Use $lanes.'}',
      now == 2 ? _cueOf(next.step.turn) : null,
    );
  }

  static Cue? _cueOf(Turn turn) => switch (turn) {
    Turn.left || Turn.slightLeft || Turn.sharpLeft => Cue.left,
    Turn.right || Turn.slightRight || Turn.sharpRight => Cue.right,
    Turn.straight || Turn.start => Cue.straight,
    Turn.uTurn => Cue.back,
    // It has a sound of its own, once you are there.
    Turn.arrive => null,
  };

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

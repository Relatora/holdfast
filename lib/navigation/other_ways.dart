/// The other ways there while you drive: where each leaves the road you are
/// on, and how much sooner or later it gets you there.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../routing/router.dart';
import '../traffic/traffic_stretch.dart';
import 'drive_controller.dart';
import 'route_track.dart';

/// A way that parts from the one being driven.
class OtherWay {
  OtherWay._(this._now, this.track, this._usualExtra, this.line, this.forkMeters, this._joinMeters, this._apart, this.labelAt);

  /// [plan], which sets off from [along] metres down [now], the way being
  /// driven. Null when it is the same road after all.
  ///
  /// Both come from the same streets, so where they run together they have the
  /// same points, to the last digit.
  static OtherWay? beside(RouteTrack now, RoutePlan plan, {required double along}) {
    final track = RouteTrack(plan), points = track.points;
    final shared = now.pointsFrom(along);
    // It begins and ends beside the road, at places that are nobody's corner.
    int? leaves, joins;
    var fork = along;
    for (var i = 1; i < points.length - 1; i++) {
      final at = shared[points[i]];
      if (at == null) {
        leaves ??= i - 1;
        joins = i + 1;
      } else if (leaves == null) {
        fork = at;
      }
    }
    if (leaves == null || joins == null) return null;
    final line = points.sublist(leaves, joins + 1),
        start = track.alongOf(leaves),
        length = track.alongOf(joins) - start;
    if (length < leastApart) return null;
    final rest = now.usualSecondsAt(now.length) - now.usualSecondsAt(along);
    return OtherWay._(
      now,
      track,
      plan.duration - Duration(milliseconds: (rest * 1000).round()),
      line,
      fork,
      shared[points[joins]] ?? now.length,
      (from: start, to: start + length),
      // Close to where they part, as that is where you look for it.
      track.pointAt(start + (length / 2).clamp(0.0, labelMeters(plan.mode))),
    );
  }

  static const leastApart = 200.0;

  /// The map is closer to the ground the slower you go.
  static double labelMeters(TravelMode mode) => switch (mode) {
    TravelMode.walk => 80,
    TravelMode.bike => 120,
    _ => 180,
  };

  /// The way being driven, and this one.
  final RouteTrack _now, track;
  RoutePlan get plan => track.plan;

  /// How much longer it takes than the way being driven, in the traffic there
  /// is where they are apart; negative is sooner.
  Duration get extra {
    double waits(RouteTrack on, double from, double to) => extraUntil(on.traffic, to) - extraUntil(on.traffic, from);
    final seconds = waits(track, _apart.from, _apart.to) - waits(_now, forkMeters, _joinMeters);
    return _usualExtra + Duration(milliseconds: (seconds * 1000).round());
  }

  final Duration _usualExtra;

  /// The part of it that is another road.
  final List<LatLng> line;

  /// How far along the way being driven they part.
  final double forkMeters;

  /// How far along that they meet again, and between where this one is another
  /// road, along itself.
  final double _joinMeters;
  final ({double from, double to}) _apart;
  final LatLng labelAt;

  String get label => extraLabel(extra);
}

/// "+4 min", "Same time" or "2 min faster".
String extraLabel(Duration extra) {
  final minutes = (extra.inSeconds / 60).round();
  return minutes == 0
      ? 'Same time'
      : minutes > 0
      ? '+$minutes min'
      : '${-minutes} min faster';
}

/// The same, for the end of a sentence.
String extraWords(Duration extra) {
  final minutes = (extra.inSeconds / 60).round();
  if (minutes == 0) return 'takes about as long';
  final many = '${minutes.abs()} minute${minutes.abs() == 1 ? '' : 's'}';
  return minutes > 0 ? 'takes $many longer' : 'is $many faster';
}

/// Looks for other ways when a trip starts, and again as you pass them by.
class OtherWays extends ChangeNotifier {
  OtherWays({required this.drive, required this.find}) {
    drive.addListener(_follow);
  }

  final DriveController drive;

  /// Finds ways from a place on the road, heading so many degrees.
  final Future<List<RoutePlan>> Function(LatLng from, double heading) find;

  /// Nearest first.
  List<OtherWay> get ways => _ways;
  List<OtherWay> _ways = const [];

  /// Those just passed: you are off the old way only some metres into another.
  final List<OtherWay> _passed = [];

  RouteTrack? _track;
  double _lookedAt = 0;
  Timer? _soon;
  bool _looking = false;

  /// The start of a trip is busy enough without this.
  static const patience = Duration(milliseconds: 1200);

  /// Looks again after so many metres, once those found are behind you. Twice
  /// as many each time there was nothing: some roads are the only one.
  static const againMeters = 800.0, seldomMeters = 12800.0;
  double _next = againMeters;

  /// Nobody changes roads for less than this.
  static const leastMeters = 1200.0;

  /// More than this, and it is a map of the town.
  static const most = 2;

  /// The road that turns off in the next few seconds is as good as missed.
  static double tooClose(double pace) => (pace * 5).clamp(25.0, 150.0);

  void _follow() {
    final track = drive.track, progress = drive.progress;
    if (track == null || progress?.state == NavState.arrived) return _clear(null);
    if (!identical(track, _track)) {
      _clear(track);
      _soon = Timer(patience, look);
      return;
    }
    if (progress == null) return;
    final along = progress.alongMeters;
    final left = [
      for (final way in _ways)
        if (way.forkMeters > along) way,
    ];
    _readTraffic(left);
    _passed.removeWhere((way) => along - way.forkMeters > 400);
    if (left.length != _ways.length) {
      _passed.addAll(_ways.where((way) => !left.contains(way)));
      _ways = left;
      notifyListeners();
    }
    if (_ways.isEmpty && _soon == null && !_looking && along - _lookedAt > _next) {
      _soon = Timer(patience, look);
    }
  }

  void _clear(RouteTrack? track) {
    _soon?.cancel();
    _soon = null;
    _track = track;
    _lookedAt = 0;
    _next = againMeters;
    _passed.clear();
    if (_ways.isEmpty) return;
    _ways = const [];
    notifyListeners();
  }

  @visibleForTesting
  Future<void> look() async {
    _soon = null;
    final track = _track, progress = drive.progress;
    if (track == null || progress == null || progress.state != NavState.guiding || _looking) return;
    final along = _lookedAt = progress.alongMeters;
    // To the next stop: from there on it is the same trip.
    final to = track.stops.elementAtOrNull(progress.stopsDone)?.alongMeters ?? track.length;
    if (to - along < leastMeters || track.kindAt(along) == LegKind.rail) return;
    _looking = true;
    try {
      final found = await find(progress.at, progress.heading);
      final now = drive.progress;
      if (!identical(track, _track) || now == null) return;
      final soonest = now.alongMeters + tooClose(drive.pace);
      _ways = [
        for (final plan in found)
          if (OtherWay.beside(track, plan, along: along) case final way? when way.forkMeters > soonest) way,
      ]..sort((a, b) => a.forkMeters.compareTo(b.forkMeters));
      if (_ways.length > most) _ways = _ways.sublist(0, most);
      _readTraffic(_ways);
      _next = _ways.isEmpty ? math.min(_next * 2, seldomMeters) : againMeters;
      notifyListeners();
    } finally {
      _looking = false;
    }
  }

  void _readTraffic(List<OtherWay> ways) {
    if (drive.preview) return;
    for (final way in ways) {
      drive.readTraffic?.call(way.track);
    }
  }

  /// One that [at] is on, though not the way being driven: somebody who turns
  /// into it has chosen it.
  OtherWay? under(LatLng at) => _passed.followedBy(_ways).where((way) => metersFromLine(way.line, at) < 30).firstOrNull;

  @override
  void dispose() {
    drive.removeListener(_follow);
    _soon?.cancel();
    super.dispose();
  }
}

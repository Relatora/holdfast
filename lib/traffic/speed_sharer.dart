/// Works out how fast each stretch of road goes while you drive it, for
/// others, if you agreed to that.
library;

import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../navigation/drive_controller.dart';
import '../navigation/route_track.dart';
import '../routing/road_signs.dart';
import '../routing/router.dart';
import 'road_cells.dart';

/// Follows a drive, position by position, and tells how each cell of its road
/// went.
class SpeedSharer {
  SpeedSharer({required this.drive, required this.agreed, required this.tell, this.clock = DateTime.now});

  final DriveController drive;

  /// Whether the driver has agreed, and it is the real world.
  final bool Function() agreed;
  final void Function(RoadCell cell, double pace) tell;
  final DateTime Function() clock;

  /// Nothing is told of the road this close to where a trip begins, calls and
  /// ends: that would be telling where somebody lives.
  static const quiet = 500.0;

  /// Standing in a jam it can take a long time to get to the end of a cell.
  static const patience = Duration(minutes: 2);

  /// A wait that is only a red light, or a stop sign.
  static const _atLights = 45.0, _atSign = 8.0;

  RouteTrack? _track;
  List<RoadCell> _cells = const [];

  // The cell you are in: where and when it was entered, and how long you have
  // stood in it.
  RoadCell? _in;
  double _from = 0, _stood = 0;
  DateTime? _since, _last, _told;

  void _leave() => _in = _since = _last = _told = null;

  /// To be called with every new position.
  void update() {
    final track = drive.track, progress = drive.progress;
    if (track == null ||
        progress == null ||
        drive.preview ||
        track.plan.mode != TravelMode.car ||
        progress.state != NavState.guiding ||
        // On the road beside it, for all we know.
        progress.offMeters > 25 ||
        drive.accuracyMeters > 30 ||
        !agreed()) {
      return _leave();
    }
    if (!identical(track, _track)) {
      _track = track;
      _cells = roadCells(track);
      _leave();
    }
    final along = progress.alongMeters, now = clock(), last = _last;
    // A tunnel, or the phone was busy: what happened in between isn't known.
    if (last != null && now.difference(last) > const Duration(seconds: 20)) _leave();
    final waited = _last == null ? 0.0 : now.difference(_last!).inMilliseconds / 1000;
    _last = now;

    final inside = _in;
    if (inside != null) {
      if ((drive.speedMps ?? 99) < 1.5) _stood += waited;
      if (along >= inside.to) {
        _tell(track, inside, inside.to, now);
        _in = null;
      } else if (now.difference(_told ?? _since!) >= patience) {
        _tell(track, inside, along, now);
        _told = now;
      }
    }
    if (_in != null) return;
    final cell = _cells.where((c) => along >= c.from && along < c.to).firstOrNull;
    // Joined halfway, it would be another road's time.
    if (cell == null || along - cell.from > 60 || !_mayTell(track, cell)) return;
    _in = cell;
    _from = along;
    _since = now;
    _told = null;
    _stood = 0;
  }

  void _tell(RouteTrack track, RoadCell cell, double to, DateTime now) {
    var seconds = now.difference(_since!).inMilliseconds / 1000;
    if (seconds <= 0) return;
    var waits = 0.0;
    for (final s in track.signs) {
      if (s.alongMeters < _from || s.alongMeters > to + 30) continue;
      waits += s.sign == RoadSign.light ? _atLights : _atSign;
    }
    seconds = math.max(1, seconds - math.min(waits, _stood));
    tell(cell, (track.usualSecondsAt(to) - track.usualSecondsAt(_from)) / seconds);
  }

  static bool _mayTell(RouteTrack track, RoadCell cell) {
    final places = [0.0, for (final stop in track.stops) stop.alongMeters, track.length];
    for (final place in places) {
      if (cell.to > place - quiet && cell.from < place + quiet) return false;
      // The road may also come by there again.
      final at = track.pointAt(place);
      for (final along in [cell.from, (cell.from + cell.to) / 2, cell.to]) {
        if (const Distance().distance(track.pointAt(along), at) < quiet) return false;
      }
    }
    return true;
  }
}

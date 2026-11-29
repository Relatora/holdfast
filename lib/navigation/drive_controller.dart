/// One guided trip: positions in, progress out, plus the few things the
/// drive view lets you change while moving (follow or look around, heading
/// up or north up, answer a hazard alert).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../hazards/hazard.dart';
import '../location/locator.dart';
import '../routing/router.dart';
import 'route_track.dart';

/// Where the positions come from.
enum DriveSource {
  /// The device's location, live.
  device,

  /// The route played back faster than real time: the preview.
  preview,
}

class DriveController extends ChangeNotifier {
  DriveController({required this.locator});

  final DeviceLocator locator;

  /// The hazards on the map now, asked for with every position.
  Iterable<Hazard> Function() hazards = () => const [];

  /// Plans again from where you are when you leave the route; returns the
  /// new plan, or null when there is none (guidance then waits for you to
  /// come back to the old one).
  RoutePlan? Function(LatLng from)? reroute;

  RouteTrack? _track;
  NavTracker? _tracker;
  DriveSource _source = DriveSource.device;
  StreamSubscription<Fix>? _follow;
  Timer? _playback;
  final _clock = Stopwatch();

  NavProgress? _progress;
  double? _speedMps;
  double _accuracy = 0;
  bool _following = true;
  bool _headingUp = true;
  LocateProblem? _problem;
  int _reroutes = 0;
  bool _rerouteFailed = false;

  /// Hazards answered or waved away this trip, so their alert isn't shown
  /// again.
  final Set<String> _answered = {};

  bool get active => _track != null;
  DriveSource get source => _source;
  bool get preview => _source == DriveSource.preview;
  RouteTrack? get track => _track;
  NavProgress? get progress => _progress;

  /// Ground speed when known: measured by GPS, or the preview's planned pace.
  double? get speedMps => _speedMps;

  /// How rough the last live position was, in metres.
  double get accuracyMeters => _accuracy;

  /// The camera follows you; false after you move the map yourself.
  bool get following => _following;

  /// The map turns so your direction of travel is up.
  bool get headingUp => _headingUp;

  /// Why live guidance can't follow the device, when it can't.
  LocateProblem? get problem => _problem;

  /// Times guidance has planned again this trip, so the view can say so.
  int get reroutes => _reroutes;

  /// Off the route and nothing found from here.
  bool get rerouteFailed => _rerouteFailed;

  /// Alerts show this far before a hazard: more warning at speed.
  double get alertMeters => switch (_track?.plan.mode) {
    TravelMode.car => 1500,
    TravelMode.bike => 700,
    TravelMode.train => 1500,
    _ => 400,
  };

  /// The hazard to warn about now: the nearest one ahead within
  /// [alertMeters] that hasn't been answered.
  HazardAhead? get alert {
    for (final h in _progress?.hazards ?? const <HazardAhead>[]) {
      if (h.aheadMeters > alertMeters) break;
      if (!_answered.contains(h.hazard.id)) return h;
    }
    return null;
  }

  /// Starts guidance along [plan], from the device or as a [preview].
  void start(RoutePlan plan, {DriveSource source = DriveSource.device, double speedUp = 4}) {
    _stopFeeds();
    _setTrack(plan);
    _source = source;
    _following = true;
    _problem = null;
    _reroutes = 0;
    _rerouteFailed = false;
    _answered.clear();
    _speedMps = null;
    switch (source) {
      case DriveSource.device:
        _follow = locator.follow().listen(
          (fix) {
            _speedMps = fix.speedMps;
            _accuracy = fix.accuracyMeters;
            _update(fix.at);
          },
          onError: (Object e) {
            _problem = e is LocateException ? e.problem : LocateProblem.noFix;
            notifyListeners();
          },
        );
      case DriveSource.preview:
        final sim = RouteSimulator(_track!, speedUp: speedUp);
        _clock
          ..reset()
          ..start();
        // Ten positions a second: smooth enough to watch without a
        // separate animation, and still cheap.
        _playback = Timer.periodic(const Duration(milliseconds: 100), (_) {
          final frame = sim.at(_clock.elapsed);
          // The planned pace, not the playback's: the bubble shows how
          // fast you'd really be going.
          _speedMps = frame.speedMps;
          _accuracy = 0;
          _update(frame.at);
          if (frame.done) {
            _playback?.cancel();
            _clock.stop();
          }
        });
        _update(_track!.pointAt(0));
    }
    notifyListeners();
  }

  void _setTrack(RoutePlan plan) {
    _track = RouteTrack(plan);
    _tracker = NavTracker(_track!);
  }

  void _update(LatLng at) {
    final tracker = _tracker;
    if (tracker == null) return;
    var progress = tracker.update(at, accuracyMeters: _accuracy, hazards: hazards());
    if (progress.state == NavState.offRoute && !preview) {
      final plan = reroute?.call(at);
      if (plan != null) {
        _setTrack(plan);
        _reroutes++;
        _rerouteFailed = false;
        progress = _tracker!.update(at, accuracyMeters: _accuracy, hazards: hazards());
      } else {
        _rerouteFailed = true;
      }
    } else if (progress.state == NavState.guiding) {
      _rerouteFailed = false;
    }
    _progress = progress;
    if (progress.state == NavState.arrived) _stopFeeds();
    notifyListeners();
  }

  /// You moved the map: stop following until [recenter].
  void lookAround() {
    if (!_following) return;
    _following = false;
    notifyListeners();
  }

  void recenter() {
    _following = true;
    notifyListeners();
  }

  void toggleHeadingUp() {
    _headingUp = !_headingUp;
    _following = true;
    notifyListeners();
  }

  /// The hazard alert was answered (a vote) or waved away.
  void answered(Hazard hazard) {
    _answered.add(hazard.id);
    notifyListeners();
  }

  /// Ends guidance.
  void stop() {
    _stopFeeds();
    _track = null;
    _tracker = null;
    _progress = null;
    notifyListeners();
  }

  void _stopFeeds() {
    _follow?.cancel();
    _follow = null;
    _playback?.cancel();
    _playback = null;
    _clock.stop();
  }

  @override
  void dispose() {
    _stopFeeds();
    super.dispose();
  }
}

/// One guided trip: positions in, progress out, plus the few things the
/// drive view lets you change while moving (follow or look around, heading
/// up or north up, answer a hazard alert).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../hazards/hazard.dart';
import '../location/locator.dart';
import '../routing/road_signs.dart';
import '../routing/router.dart';
import 'road_watch.dart';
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

  /// So many more of the route's stops have been reached, for real.
  void Function(int count)? onStops;

  RouteTrack? _track;
  NavTracker? _tracker;
  LatLng? _lastAt;
  int _stopsDone = 0;
  DriveSource _source = DriveSource.device;
  StreamSubscription<Fix>? _follow;
  Timer? _playback;
  RouteSimulator? _sim;

  /// How far into [_sim] the clock started.
  Duration _simFrom = Duration.zero;
  final _clock = Stopwatch();

  NavProgress? _progress;
  double? _speedMps;
  double _speedUp = 1;
  double _accuracy = 0;
  bool _following = true;
  bool _headingUp = true;
  LocateProblem? _problem;
  DateTime _startedAt = DateTime.now();

  /// When you would be there at the speeds of the plan.
  DateTime? _plannedArrival;

  /// How much sooner a preview gets there at the speeds chosen in it than as
  /// planned; less than nothing is later.
  Duration get sooner {
    final track = _track, planned = _plannedArrival;
    if (!preview || track == null || planned == null) return Duration.zero;
    return planned.difference(_startedAt.add(_seconds(track.totalSeconds)));
  }

  static Duration _seconds(double seconds) => Duration(milliseconds: (seconds * 1000).round());
  double? _peek;
  Timer? _peekHome;
  int _reroutes = 0;
  bool _rerouteFailed = false;

  /// Hazards answered or waved away this trip, so their alert isn't shown
  /// again.
  final Set<String> _answered = {};

  /// How many trips have been started: a new number is a new trip, also when
  /// one follows straight on another.
  int get trips => _trips;
  int _trips = 0;

  bool get active => _track != null;
  DriveSource get source => _source;
  bool get preview => _source == DriveSource.preview;
  RouteTrack? get track => _track;
  NavProgress? get progress => _progress;

  /// Ground speed when known: measured by GPS, or the preview's planned pace.
  double? get speedMps => _speedMps;

  /// The limit posted where you are, while you are on the route.
  SpeedLimit? get speedLimit =>
      _progress?.state == NavState.guiding ? _track?.limitAt(_progress!.alongMeters) : null;

  /// Brings the traffic on a road up to date, before the times along it are
  /// read. Not for a preview, which is of the road and not of today.
  void Function(RouteTrack track)? readTraffic;

  /// Puts the signs that people have added on a road, before they are read.
  void Function(RouteTrack track)? readSigns;

  /// Whether you want a nudge before traffic lights.
  bool Function() nudgeAtLights = () => true;

  /// The stop sign, railway crossing or traffic lights you are about to come
  /// to.
  SignAhead? get signAhead => _signAhead;
  SignAhead? _signAhead;
  SignWatch _signs = SignWatch();

  /// You have been going faster than [speedLimit] for some seconds.
  bool get overLimit => _overLimit;
  bool _overLimit = false;
  SpeedWatch _speeds = SpeedWatch();

  /// Whether the road here goes by miles an hour.
  bool get inMiles => _track?.milesAt(_progress?.alongMeters ?? 0) ?? false;

  /// How fast the road goes by on the screen, in metres a second: a preview
  /// plays faster than anybody drives. Before the first measured speed, the
  /// usual one for the way you travel.
  double get pace {
    final speed =
        _speedMps ??
        switch (_track?.plan.mode) {
          TravelMode.car => 12,
          TravelMode.train => 25,
          TravelMode.bike => 4.5,
          _ => 1.3,
        };
    return preview ? speed * _speedUp : speed;
  }

  /// How rough the last live position was, in metres.
  double get accuracyMeters => _accuracy;

  /// The time on this trip. The preview runs its own clock: ten minutes down
  /// the road it is ten minutes later, however fast it is played.
  DateTime get now {
    final track = _track;
    if (!preview || track == null) return DateTime.now();
    return _startedAt.add(Duration(milliseconds: (track.secondsAt(_progress?.alongMeters ?? 0) * 1000).round()));
  }

  /// How far along the route the camera is looking, while the dial is being
  /// used to look ahead.
  double? get peekMeters => _peek;

  /// The preview is standing still.
  bool get paused => preview && active && !_clock.isRunning && _progress?.state != NavState.arrived;

  /// The camera follows you; false after you move the map yourself.
  bool get following => _following;

  /// The map turns so your direction of travel is up.
  bool get headingUp => _headingUp;

  /// Why live guidance can't follow the device, when it can't.
  LocateProblem? get problem => _problem;

  /// Guidance has just planned again, so the view can say so: for the first
  /// stretch of the new route, not for the rest of the trip.
  bool get justRerouted => _reroutes > 0 && (_progress?.alongMeters ?? 0) < 250;

  /// Off the route and nothing found from here.
  bool get rerouteFailed => _rerouteFailed;

  /// Alerts show this far before a hazard: more warning at speed.
  double get alertMeters => switch (_track?.plan.mode) {
    TravelMode.car => 1500,
    TravelMode.bike => 700,
    TravelMode.train => 1500,
    _ => 400,
  };

  /// Whether to ask "still there?" about a hazard. Not about your own
  /// reports: that vote doesn't count. The panel warns of them all the same.
  bool Function(Hazard hazard) asksAbout = (_) => true;

  /// The hazard to ask about now: the nearest one ahead within
  /// [alertMeters] that hasn't been answered.
  HazardAhead? get alert {
    for (final h in _progress?.hazards ?? const <HazardAhead>[]) {
      if (h.aheadMeters > alertMeters) break;
      if (!h.hazard.reportIds.any(_answered.contains) && asksAbout(h.hazard)) return h;
    }
    return null;
  }

  /// Starts guidance along [plan], from the device or as a [preview].
  void start(RoutePlan plan, {DriveSource source = DriveSource.device, double speedUp = 4}) {
    _stopFeeds();
    _trips++;
    _setTrack(plan);
    _source = source;
    _speedUp = speedUp;
    _following = true;
    _peek = null;
    _startedAt = DateTime.now();
    _problem = null;
    _reroutes = 0;
    _rerouteFailed = false;
    _answered.clear();
    _speedMps = null;
    _signs = SignWatch();
    _signAhead = null;
    _speeds = SpeedWatch();
    _overLimit = false;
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
        _plannedArrival = _startedAt.add(_seconds(_track!.plannedSeconds));
        _sim = RouteSimulator(_track!, speedUp: speedUp);
        _simFrom = Duration.zero;
        _clock
          ..reset()
          ..start();
        // Ten positions a second: smooth enough to watch without a
        // separate animation, and still cheap.
        _playback = Timer.periodic(const Duration(milliseconds: 100), (_) {
          if (!_clock.isRunning) return;
          final frame = _sim!.at(_simFrom + _clock.elapsed);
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

  /// Somebody has changed where the trip goes: on along [plan] from here.
  void change(RoutePlan plan) {
    final at = _lastAt;
    if (!active) return;
    final before = now;
    _setTrack(plan);
    if (preview && at != null) {
      // The playback goes on from the same place, at the same time of day.
      final track = _track!, seconds = track.secondsAt(track.snap(at).alongMeters);
      _sim = RouteSimulator(track, speedUp: _speedUp);
      _simFrom = Duration(milliseconds: (seconds / _speedUp * 1000).round());
      _startedAt = before.subtract(_seconds(seconds));
      _plannedArrival = _startedAt.add(_seconds(track.plannedSeconds));
      _clock.reset();
    }
    _reroutes++;
    _rerouteFailed = false;
    if (at != null) return _update(at);
    notifyListeners();
  }

  /// Plays step [index] of the preview at [metersPerSecond], or with no index
  /// every step that has a speed to choose. When you arrive follows from it.
  void setSpeed(double metersPerSecond, {int? index}) {
    final track = _track;
    if (track == null) return;
    _retime({
      if (index != null) ...track.speeds,
      for (final i in index == null ? Iterable<int>.generate(track.steps.length) : [index])
        if (track.canChooseSpeed(i)) i: metersPerSecond,
    });
  }

  /// Back to the speeds of the plan.
  void clearSpeeds() => _retime(const {});

  void _retime(Map<int, double> speeds) {
    final track = _track, at = _lastAt, sim = _sim;
    if (!preview || track == null || at == null || sim == null || _playback == null) return;
    // From here on, at the same time of day: what is behind you has been.
    final before = now, along = _progress?.alongMeters ?? 0;
    track.speeds = speeds;
    final seconds = track.secondsAt(along);
    _simFrom = Duration(milliseconds: (seconds / _speedUp * 1000).round());
    _startedAt = before.subtract(_seconds(seconds));
    _clock.reset();
    if (_clock.isRunning) _speedMps = sim.at(_simFrom).speedMps;
    _update(at);
  }

  void _setTrack(RoutePlan plan) {
    _stopsDone = 0;
    _track = RouteTrack(plan);
    readSigns?.call(_track!);
    _tracker = NavTracker(_track!);
  }

  /// There are other signs to put on the road, or fewer.
  void signsChanged() {
    final track = _track;
    if (track == null) return;
    final before = track.signs;
    readSigns?.call(track);
    if (!identical(before, track.signs)) notifyListeners();
  }

  void _update(LatLng at) {
    final tracker = _tracker;
    if (tracker == null) return;
    _lastAt = at;
    if (!preview) readTraffic?.call(_track!);
    var progress = tracker.update(at, accuracyMeters: _accuracy, hazards: hazards(), now: now);
    if (progress.stopsDone > _stopsDone) {
      final more = progress.stopsDone - _stopsDone;
      _stopsDone = progress.stopsDone;
      if (!preview) onStops?.call(more);
    }
    if (progress.state == NavState.offRoute && !preview) {
      final plan = reroute?.call(at);
      if (plan != null) {
        _setTrack(plan);
        _reroutes++;
        _rerouteFailed = false;
        progress = _tracker!.update(at, accuracyMeters: _accuracy, hazards: hazards(), now: now);
      } else {
        _rerouteFailed = true;
      }
    } else if (progress.state == NavState.guiding) {
      _rerouteFailed = false;
    }
    _progress = progress;
    // What was answered stays answered, also under the names of the reports
    // that have joined it since.
    for (final HazardAhead(:hazard) in progress.hazards) {
      if (hazard.reportIds.any(_answered.contains)) _answered.addAll(hazard.reportIds);
    }
    _signAhead = _signs.update(_track!, progress, pace, lights: nudgeAtLights());
    final speed = _speedMps;
    _overLimit = _speeds.update(speed == null ? null : speed * 3.6, speedLimit, now);
    if (progress.state == NavState.arrived) _stopFeeds();
    notifyListeners();
  }

  /// You moved the map: stop following until [recenter].
  void lookAround() {
    _endPeek();
    if (!_following) return;
    _following = false;
    notifyListeners();
  }

  /// Looks at the road [along] metres from the start, and comes back to you
  /// a few seconds after the last call.
  void peek(double along) {
    final track = _track;
    if (track == null) return;
    _peek = along.clamp(0.0, track.length);
    _following = false;
    _peekHome?.cancel();
    _peekHome = Timer(const Duration(seconds: 4), recenter);
    notifyListeners();
  }

  void _endPeek() {
    _peekHome?.cancel();
    _peek = null;
  }

  /// Holds the preview where it is, or lets it run on.
  void togglePause() {
    if (!preview || _playback == null) return;
    _clock.isRunning ? _clock.stop() : _clock.start();
    if (!_clock.isRunning) _speedMps = 0;
    notifyListeners();
  }

  void recenter() {
    _endPeek();
    if (!active) return;
    _following = true;
    notifyListeners();
  }

  void toggleHeadingUp() {
    _endPeek();
    _headingUp = !_headingUp;
    _following = true;
    notifyListeners();
  }

  /// The hazard alert was answered (a vote) or waved away.
  void answered(Hazard hazard) {
    _answered.addAll(hazard.reportIds);
    notifyListeners();
  }

  /// Ends guidance.
  void stop() {
    _stopFeeds();
    _track = null;
    _tracker = null;
    _progress = null;
    _lastAt = null;
    notifyListeners();
  }

  void _stopFeeds() {
    _peekHome?.cancel();
    _peek = null;
    _follow?.cancel().ignore();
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

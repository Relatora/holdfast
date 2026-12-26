/// A place on the trip that will be closed when you get there: asked about
/// before you set off, or on the way when a delay makes it too late. The trip
/// goes on by itself unless somebody says no.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../pois/opening_hours.dart';
import '../routing/directions.dart';
import '../routing/router.dart';
import '../routing/trip_stops.dart';
import 'drive_controller.dart';
import 'route_track.dart';

/// The hours of a place, or why there is nothing to warn about.
typedef HoursOf = Future<OpeningHours?> Function(LatLng at, String name);

/// A place that is closed at the time you get there.
class ClosedPlace {
  const ClosedPlace({required this.place, required this.arrives, required this.opens, this.others = const []});

  final TripStop place;
  final DateTime arrives;

  /// Null when it doesn't within a week of that.
  final DateTime? opens;

  /// Other places on the trip that will be closed as well.
  final List<TripStop> others;

  String get title => '${place.label} will be closed';

  /// "You get there at 9:40 PM. It opens tomorrow at 8:00 AM."
  String detail({required DateTime now, required String Function(DateTime) clock}) => [
    'You get there at ${clock(arrives)}.',
    if (opens case final opens?) 'It opens ${openingTime(opens, now: now, clock: clock)}.',
    if (others.isNotEmpty) '${others.length == 1 ? others.single.label : '${others.length} other stops'} will be closed too.',
  ].join(' ');
}

/// The question that comes of it.
class ClosingQuestion {
  ClosingQuestion(this.closed, {required this.underWay}) : askedAt = DateTime.now();

  final ClosedPlace closed;

  /// Already on the road, and not about to set off.
  final bool underWay;
  final DateTime askedAt;

  static const thinkingTime = Duration(seconds: 10);

  Duration get left {
    final left = thinkingTime - DateTime.now().difference(askedAt);
    return left.isNegative ? Duration.zero : left;
  }
}

class ClosingWatch extends ChangeNotifier {
  ClosingWatch({
    required this.drive,
    required this.directions,
    required this.hoursOf,
    required this.trackOf,
    required this.end,
    this.canAsk,
    this.onAsk,
    this.now = DateTime.now,
  }) {
    directions.addListener(_onDirections);
    drive.addListener(_onDrive);
  }

  final DriveController drive;
  final Directions directions;
  final HoursOf hoursOf;

  /// The road of a route, with how slow it is by now.
  final RouteTrack Function(RoutePlan plan) trackOf;

  /// Ends the trip.
  final void Function() end;

  /// Whether this is a moment to ask anything on the road.
  final bool Function()? canAsk;

  /// It has just been asked: the moment to say so.
  final void Function(ClosingQuestion)? onAsk;
  final DateTime Function() now;

  /// Arriving this shortly before it opens is being on time.
  static const grace = Duration(minutes: 5);

  /// How often it is looked at again on the road.
  static const again = Duration(seconds: 30);

  /// Closer than this, everybody is in one time zone, or knows that they
  /// aren't.
  static const sameZoneMeters = 100000.0;

  ClosingQuestion? get question => _question;
  ClosingQuestion? _question;
  Timer? _byItself;
  void Function()? _go;
  List<TripStop> _asksAbout = const [];

  /// Said yes to while the way there was being worked out again.
  void Function()? _goWhenKnown;

  /// What is known of the places on this trip. Null is a place without hours.
  final _known = <TripStop, OpeningHours?>{};
  final _asking = <TripStop>{};

  /// Still looking up when a place is open.
  bool get isReading => _asking.isNotEmpty;

  /// Those the driver goes to all the same.
  final _settled = <TripStop>{};
  bool _wasActive = false, _gone = false;
  DateTime? _looked;

  /// Every place still ahead. The last is the door, wherever the car is left.
  List<TripStop> get _places => [
    ...directions.stops,
    if (directions.door case final door?) TripStop(door, directions.doorLabel),
  ];

  void _onDirections() {
    if (!directions.isOpen) {
      _settled.clear();
      _known.clear();
    }
    // Another place, or no way there: what was asked is no more. A new way
    // to the same place, around a report that just came in, changes nothing.
    final planned = directions.plan != null;
    final same = directions.isOpen && (planned || directions.busy) && listEquals(_places, _asksAbout);
    if (_question case final question? when !question.underWay && !same) _withdraw();
    if (_goWhenKnown case final go? when planned || !same) {
      _goWhenKnown = null;
      if (same) go();
    }
    for (final place in _places) {
      if (!_known.containsKey(place) && _asking.add(place)) unawaited(_read(place));
    }
  }

  Future<void> _read(TripStop place) async {
    OpeningHours? hours;
    try {
      hours = await hoursOf(place.at, place.label);
    } finally {
      _asking.remove(place);
    }
    if (_gone || !_places.contains(place)) return;
    _known[place] = hours;
    if (hours == null) return;
    notifyListeners();
    _look();
  }

  /// The first place that is closed when you get there on [plan], setting off
  /// at [start], for the panel.
  ClosedPlace? on(RoutePlan plan, {required DateTime start}) => _closedOn(trackOf(plan), 0, start);

  ClosedPlace? _closedOn(RouteTrack track, double along, DateTime from, {bool asked = true}) {
    final places = _places, stops = track.stops;
    if (places.isEmpty) return null;
    final here = track.pointAt(along), gone = track.secondsAt(along);
    final found = <ClosedPlace>[];
    for (final (i, place) in places.indexed) {
      final hours = _known[place];
      if (hours == null || !asked && _settled.contains(place)) continue;
      // The stops that are left are the last ones of the track.
      final nth = stops.length - (places.length - 1) + i;
      final last = i == places.length - 1;
      if (!last && (nth < 0 || nth >= stops.length)) continue;
      var seconds = (last ? track.totalSeconds : track.secondsAt(stops[nth].alongMeters)) - gone;
      if (last) {
        if (directions.parkedAt case final parked?) seconds += parked.walkMeters / _walkMetersPerSecond;
      }
      final arrives = from.add(Duration(seconds: seconds.round()));
      final state = hours.at(arrives);
      if (state.open || state.until != null && state.until!.difference(arrives) <= grace) continue;
      // Its clock may be ahead of this one, or behind. Which isn't known, so
      // it has to be closed either way.
      final apart = hoursApart(here, place.at);
      if ([for (var h = -apart; h <= apart; h++) h].any((h) => hours.at(arrives.add(Duration(hours: h))).open)) continue;
      found.add(ClosedPlace(place: place, arrives: arrives, opens: state.until));
    }
    if (found.isEmpty) return null;
    final first = found.first;
    return ClosedPlace(
      place: first.place,
      arrives: first.arrives,
      opens: first.opens,
      others: [for (final other in found.skip(1)) other.place],
    );
  }

  static const _walkMetersPerSecond = 1.3;

  /// By how many hours the clocks of two places may differ, at most.
  @visibleForTesting
  static int hoursApart(LatLng from, LatLng to) {
    if (const Distance().distance(from, to) < sameZoneMeters) return 0;
    final degrees = ((to.longitude - from.longitude + 540) % 360 - 180).abs();
    return math.max(1, (degrees / 15).ceil());
  }

  /// Sets off with [go]: now, or after asking whether to go at all.
  void setOff(void Function() go) {
    final plan = directions.plan;
    if (plan == null || _question != null) return;
    // The next trip is a new one, also when it is to the same place.
    _settled.clear();
    final closed = _closedOn(trackOf(plan), 0, now(), asked: false);
    if (closed == null) return go();
    _go = go;
    _asksAbout = _places;
    _ask(ClosingQuestion(closed, underWay: false));
  }

  void _onDrive() {
    if (drive.active != _wasActive) {
      _wasActive = drive.active;
      _looked = null;
      // Over, or set off some other way, such as a preview.
      _goWhenKnown = null;
      _withdraw();
    }
    if (!drive.active) return;
    if (drive.progress?.state == NavState.arrived) return _withdraw();
    final looked = _looked;
    if (looked == null || now().difference(looked) >= again) _look();
  }

  /// On the road, whether it still gets there in time.
  void _look() {
    final track = drive.track, progress = drive.progress;
    if (track == null || drive.preview || progress == null || progress.state != NavState.guiding) return;
    if (_question != null || !(canAsk?.call() ?? true)) return;
    _looked = now();
    final closed = _closedOn(track, progress.alongMeters, now(), asked: false);
    if (closed != null) _ask(ClosingQuestion(closed, underWay: true));
  }

  void _ask(ClosingQuestion question) {
    _question = question;
    _byItself = Timer(ClosingQuestion.thinkingTime, accept);
    onAsk?.call(question);
    notifyListeners();
  }

  /// Goes there, closed or not: because somebody said so, or nobody did.
  void accept() {
    final question = _question, go = _go;
    if (question == null) return;
    _settled.addAll([question.closed.place, ...question.closed.others]);
    _withdraw();
    if (question.underWay || go == null) return;
    if (directions.plan != null) return go();
    _goWhenKnown = go;
  }

  /// Doesn't set off, or ends the trip.
  void decline() {
    final question = _question;
    if (question == null) return;
    _withdraw();
    if (question.underWay) end();
  }

  void _withdraw() {
    _byItself?.cancel();
    _byItself = null;
    _go = null;
    if (_question == null) return;
    _question = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    _byItself?.cancel();
    directions.removeListener(_onDirections);
    drive.removeListener(_onDrive);
    super.dispose();
  }
}

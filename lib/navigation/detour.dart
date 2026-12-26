/// Something confirmed is in the way: a way round it, taken by itself unless
/// the driver says no. Nobody should have to press anything to be kept out of
/// a flood.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../hazards/hazard.dart';
import '../hazards/same_event.dart' show metersToNearest;
import '../routing/router.dart';
import 'drive_controller.dart';
import 'other_ways.dart';
import 'route_track.dart';

/// A way round something, as it is offered.
class Detour {
  Detour({
    required this.hazard,
    required this.aheadMeters,
    required this.atMeters,
    required this.way,
    required this.thinking,
    this.past,
  }) : offeredAt = DateTime.now();

  final Hazard hazard;

  /// How far away it was when this was offered.
  final double aheadMeters;

  /// How far along the road being driven it is.
  final double atMeters;
  final OtherWay way;

  /// Something else that is on the way round and not on this road.
  final String? past;

  /// It is taken by itself after so long. Null for one that somebody has to
  /// want: it is very much longer, or goes [past] something.
  final Duration? thinking;
  final DateTime offeredAt;

  /// How long is left of [thinking].
  Duration? get left {
    final thinking = this.thinking;
    if (thinking == null) return null;
    final left = thinking - DateTime.now().difference(offeredAt);
    return left.isNegative ? Duration.zero : left;
  }

  /// The thing in the way, as a headline.
  String get title => '${hazard.kindLabel} ahead';

  /// "Going around takes 3 minutes longer."
  String get cost => 'Going around ${extraWords(way.extra)}${past == null ? '' : ', past another hazard: $past'}.';
}

class DetourWatch extends ChangeNotifier {
  DetourWatch({
    required this.drive,
    required this.hazards,
    required this.everyHazard,
    required this.areasOf,
    required this.around,
    required this.take,
    this.onOffer,
  }) {
    drive.addListener(_follow);
  }

  final DriveController drive;

  /// The hazards somebody has confirmed.
  final Iterable<Hazard> Function() hazards;

  /// Those, and the ones nobody has: a way round may lead into one.
  final Iterable<Hazard> Function() everyHazard;

  /// The ground a route keeps out of because of a hazard: the same as the
  /// router is given, or it would be asked for a way round nothing.
  final List<Avoid> Function(Hazard) areasOf;

  /// A trip from a place, heading so many degrees, that keeps out of a hazard
  /// and everything else that is known by now. Null when there is none.
  final Future<RoutePlan?> Function(LatLng from, double heading, Hazard hazard) around;
  final void Function(RoutePlan plan) take;

  /// One has just been offered: the moment to say so.
  final void Function(Detour)? onOffer;

  /// Long enough to hear what it is and say no.
  static const thinkingTime = Duration(seconds: 10);

  /// Looked for this far down the road. What is further off than that may
  /// well be over by the time you are there.
  static const reachMeters = 30000.0;

  /// Closer than this, you see it yourself, and are past the last turning.
  static const leastMeters = 60.0;

  /// The road is looked over again after so far or so long: clouds drift.
  static const againMeters = 500.0, again = Duration(seconds: 30);

  Detour? get offer => _offer;
  Detour? _offer;
  Timer? _byItself;

  /// What a way round is being looked for now.
  Hazard? _considering;
  bool _again = false, _taking = false;

  /// Those the driver would rather drive up to, or that have no way round.
  final Set<String> _settled = {};
  int _trip = -1;
  RouteTrack? _track;
  double _lookedAt = 0;
  DateTime? _lookedWhen;

  /// This tells the driver of [hazard], so nothing else needs to.
  bool speaksFor(Hazard hazard) =>
      (_offer?.hazard.isSameEventAs(hazard) ?? false) || (_considering?.isSameEventAs(hazard) ?? false);

  void _follow() {
    if (drive.trips != _trip) {
      _trip = drive.trips;
      _settled.clear();
    }
    final track = drive.track, progress = drive.progress;
    if (!identical(track, _track)) {
      _track = track;
      _withdraw();
      // The new road may have something on it as well.
      if (track != null) look();
      return;
    }
    if (progress == null || progress.state == NavState.arrived) return _withdraw();
    final last = _lookedWhen;
    if ((progress.alongMeters - _lookedAt).abs() > againMeters ||
        last == null ||
        DateTime.now().difference(last) > again) {
      look();
    }
  }

  /// The nearest hazard whose ground the road ahead goes through, and how far
  /// it is to there. Not the police: people drive past them.
  ({Hazard hazard, double meters})? _inTheWay(RouteTrack track, double along) {
    ({Hazard hazard, double meters})? nearest;
    const distance = Distance();
    final here = track.pointAt(along);
    for (final hazard in hazards()) {
      if (hazard.reportIds.any(_settled.contains)) {
        // Also by the names of the reports that have joined it since.
        _settled.addAll(hazard.reportIds);
        continue;
      }
      if (hazard.type == HazardType.police) continue;
      // Nothing that far away has ground here, whatever the wind.
      if (metersToNearest(hazard, here.latitude, here.longitude) > 10 * reachMeters) continue;
      for (final area in areasOf(hazard)) {
        if (distance(here, area.center) > reachMeters + area.radiusMeters) continue;
        final enters = track.entersAt(area.center, area.radiusMeters, from: along, to: along + reachMeters);
        if (enters == null) continue;
        final meters = math.max(0.0, enters - along);
        if (nearest == null || meters < nearest.meters) nearest = (hazard: hazard, meters: meters);
      }
    }
    return nearest;
  }

  /// Checks the road ahead: also to be called when what is known about it has
  /// changed.
  Future<void> look() async {
    final track = drive.track, progress = drive.progress;
    if (track == null || drive.preview || progress == null || progress.state != NavState.guiding) return _withdraw();
    if (_considering != null || _taking) {
      _again = true;
      return;
    }
    final along = _lookedAt = progress.alongMeters;
    _lookedWhen = DateTime.now();
    final found = _inTheWay(track, along);
    if (_offer case final offer?) {
      if (found != null && found.hazard.isSameEventAs(offer.hazard)) return;
      // Gone, or something nearer has come up.
      _withdraw();
    }
    // In it already: getting out is what the way out is for.
    if (found == null || found.meters < leastMeters) return;
    final hazard = _considering = found.hazard;
    final RoutePlan? plan;
    try {
      plan = await around(progress.at, progress.heading, hazard);
    } finally {
      _considering = null;
    }
    if (_again) {
      _again = false;
      return look();
    }
    if (!identical(track, drive.track)) return;
    final way = plan == null || !_leadsRound(hazard, plan, track) ? null : OtherWay.beside(track, plan, along: along);
    if (way != null) drive.readTraffic?.call(way.track);
    if (way == null) {
      _settled.addAll(hazard.reportIds);
      return;
    }
    final past = _pastOn(way.plan, hazard, track, along);
    final offer = _offer = Detour(
      hazard: hazard,
      past: past,
      aheadMeters: found.meters,
      atMeters: along + found.meters,
      way: way,
      thinking: past == null ? _thinking(track, along, way, found.meters) : null,
    );
    if (offer.thinking case final thinking?) _byItself = Timer(thinking, accept);
    onOffer?.call(offer);
    notifyListeners();
  }

  /// Not when it goes through the hazard after all, or over a border the trip
  /// doesn't cross: the router does either when there is no other way.
  static bool _leadsRound(Hazard hazard, RoutePlan plan, RouteTrack track) =>
      !plan.through.contains(hazard.id) && (!plan.crossesBorder || track.plan.crossesBorder);

  /// What [plan] goes through that the rest of this road doesn't. The router
  /// goes through something when every way does, and out of one hazard into
  /// another is nothing to do to somebody unasked.
  String? _pastOn(RoutePlan plan, Hazard hazard, RouteTrack track, double along) {
    if (plan.through.isEmpty) return null;
    final known = {for (final h in everyHazard()) h.id: h};
    for (final source in plan.through) {
      final other = known[source];
      if (other == null) return 'dangerous ground';
      if (other.type == HazardType.police) continue;
      final here = areasOf(other).any(
        (area) => track.entersAt(area.center, area.radiusMeters, from: along, to: track.length) != null,
      );
      if (!here) return other.kindLabel.toLowerCase();
    }
    return null;
  }

  /// Shorter when the turning comes sooner. Nobody is sent on a long journey
  /// without having asked for it.
  Duration? _thinking(RouteTrack track, double along, OtherWay way, double meters) {
    final rest = track.usualSecondsAt(track.length) - track.usualSecondsAt(along);
    if (way.extra.inSeconds > math.max(20 * 60, rest)) return null;
    final seconds = math.min(meters, way.forkMeters - along) / math.max(1, drive.pace) - 5;
    return Duration(seconds: seconds.clamp(4, thinkingTime.inSeconds).round());
  }

  /// Goes round it, now or because nobody said no.
  Future<void> accept() async {
    final offer = _offer, progress = drive.progress;
    if (offer == null || progress == null || _taking) return;
    _byItself?.cancel();
    _taking = true;
    // You are further on than when it was offered, and may have passed the
    // turning.
    final RoutePlan? plan;
    try {
      plan = await around(progress.at, progress.heading, offer.hazard);
    } finally {
      _taking = false;
    }
    final track = drive.track, along = drive.progress?.alongMeters;
    if (!identical(offer, _offer) || track == null || along == null) return;
    _withdraw();
    if (plan == null || !_leadsRound(offer.hazard, plan, track)) {
      // Too late: it is an alert like any other from here.
      _settled.addAll(offer.hazard.reportIds);
      return;
    }
    final past = _pastOn(plan, offer.hazard, track, along);
    if (past == null || past == offer.past) return take(plan);
    // Something came up on the way round since. That isn't what was agreed
    // to, and the way that was offered may lead into it: asked anew.
    return look();
  }

  /// Stays on this road. Too late once it is being left.
  void decline() {
    if (_taking) return;
    if (_offer case final offer?) _settled.addAll(offer.hazard.reportIds);
    _withdraw();
  }

  void _withdraw() {
    _byItself?.cancel();
    _byItself = null;
    if (_offer == null) return;
    _offer = null;
    notifyListeners();
  }

  @override
  void dispose() {
    drive.removeListener(_follow);
    _byItself?.cancel();
    super.dispose();
  }
}

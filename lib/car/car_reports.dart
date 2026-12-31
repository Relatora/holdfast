/// Reporting from the car: two taps, and it is on the map where you were
/// when you saw it. And taking one back, at once or later.
library;

import 'package:latlong2/latlong.dart';

import '../hazards/hazard.dart';
import '../home/home_deck.dart' show compassTo;
import '../navigation/route_track.dart' show RouteTrack;
import '../placement/place_flow.dart';
import '../pois/poi.dart' show distanceMeters, formatDistance;
import '../routing/road_signs.dart';
import '../signs/added_sign.dart';
import '../signs/sign_reports.dart';
import 'car_places.dart';

/// The road of a trip, and how far along it.
typedef CarRoad = ({RouteTrack track, double along});

class CarReports {
  CarReports({required this.file, required this.takeBack, this.mine = _none, this.order = _usual, this.signs, this.road = _noRoad});

  /// Puts a report on the map; null when it could not.
  final Future<Hazard?> Function(HazardType type, LatLng at) file;

  /// Takes one back, and with [doubles] what else was reported of the same
  /// thing on that spot.
  final Future<void> Function(String id, {bool doubles}) takeBack;

  /// What this phone has on the map and can still take back, the latest first.
  final Iterable<Hazard> Function() mine;
  static Iterable<Hazard> _none() => const [];

  /// The driver's own order, from Settings.
  final List<String> Function() order;
  static List<String> _usual() => const [];

  /// Adds the traffic lights and stop signs that the map lacks.
  final SignReports? signs;

  /// The road of the trip and how far along it you are, or null when you
  /// aren't on one.
  final CarRoad? Function() road;
  static CarRoad? _noRoad() => null;

  ({LatLng at, DateTime when, CarRoad? road})? _seen;
  String? _last;
  List<String> _lastSigns = const [];

  /// How long the page of kinds may be open before its place is too far back.
  static const _fresh = Duration(minutes: 1);

  /// The kinds for the car's page, for something seen at [at]. By the time one
  /// is picked, you have driven on. What must be placed on a map with care, as
  /// a detonation, is left to the phone.
  List<CarPlace> kinds(LatLng at, {DateTime? now}) {
    _seen = (at: at, when: now ?? DateTime.now(), road: road());
    return [
      for (final (:type, :short, hint: _) in reportKinds(driving: true, order: order()))
        if (!needsPin(type)) (id: type.name, title: short, detail: '', icon: type.name),
    ];
  }

  /// The junctions the car was last asked to choose from, and what for.
  ({RoadSign sign, List<SignChoice> which})? _asked;

  /// The signs that can be added, on a trip or off it.
  List<CarPlace> missingSigns() => signs == null
      ? const []
      : [for (final sign in AddedSign.kinds) (id: sign.name, title: sign.label, detail: '', icon: sign.name)];

  /// Adds [kind] at the junction just passed. Says what came of it, or which
  /// junctions to choose from: [addSignAt] takes the answer. You are [here].
  Future<SignAnswer> addSign(String kind, {LatLng? here, DateTime? now}) async {
    final sign = AddedSign.kinds.where((s) => s.name == kind).firstOrNull;
    final seen = _seen, reports = signs;
    _seen = null;
    final fresh = seen != null && (now ?? DateTime.now()).difference(seen.when) < _fresh;
    final on = fresh ? seen.road : road();
    final at = (fresh ? seen.at : here) ?? on?.track.pointAt(on.along);
    if (sign == null || reports == null || at == null) return const SignAnswer('That could not be added.');
    final answer = await reports.addNear(sign, at, track: on?.track, along: on?.along ?? 0);
    _asked = answer.which.isEmpty ? null : (sign: sign, which: answer.which);
    return _added(answer);
  }

  /// Adds it at the junction that was picked: [which] of those that [addSign]
  /// asked about.
  Future<SignAnswer> addSignAt(int which) async {
    final asked = _asked, reports = signs;
    _asked = null;
    final choice = asked?.which.elementAtOrNull(which);
    if (reports == null || choice == null) return const SignAnswer('That could not be added.');
    return _added(await reports.add(asked!.sign, choice.junction, ways: [?choice.way]));
  }

  SignAnswer _added(SignAnswer answer) {
    if (answer.done) {
      _last = null;
      _lastSigns = answer.added;
    }
    return answer;
  }

  /// Reports [kind], where the page was opened or else at [here]. False when
  /// it isn't on the map now.
  Future<bool> report(String kind, {required LatLng here, DateTime? now}) async {
    final type = HazardType.values.asNameMap()[kind];
    if (type == null || needsPin(type)) return false;
    final seen = _seen;
    _seen = null;
    final fresh = seen != null && (now ?? DateTime.now()).difference(seen.when) < _fresh;
    final hazard = await file(type, fresh ? seen.at : here);
    _last = hazard?.id;
    _lastSigns = const [];
    return hazard != null;
  }

  /// Takes back the last one.
  Future<void> undo() async {
    final id = _last, signs = _lastSigns;
    _last = null;
    _lastSigns = const [];
    if (id != null) await takeBack(id);
    if (signs.isNotEmpty) await this.signs?.undo(signs);
  }

  /// This phone's reports, for the car's page to take one back: by then you
  /// have driven on, so each says when it was, and how far from [here] if
  /// that is known.
  List<CarPlace> yours(LatLng? here, {required DateTime now}) {
    CarPlace one(String id, String title, DateTime when, LatLng at, String icon) =>
        (id: id, title: title, detail: [_ago(now.difference(when)), if (here != null) _where(here, at)].join(', '), icon: icon);
    return [
      // They stay for good, and a list of all would hide the rest.
      for (final s in _mySigns(now)) one(s.id, s.sign.label, s.first.when, s.at, s.sign.name),
      for (final h in mine()) one(h.id, h.kindLabel, h.reportedAt, LatLng(h.latitude, h.longitude), h.type.name),
    ];
  }

  /// The signs that you added today and that nobody else has.
  Iterable<SignSpot> _mySigns(DateTime now) =>
      (signs?.repo.signs ?? const <SignSpot>[]).where(
        (s) => s.people == 1 && s.isFrom(signs!.repo.deviceId) && now.difference(s.first.when) < const Duration(days: 1),
      ).toList().reversed;

  /// Takes back [id], long after it was made too. False when it is off the
  /// map already, or somebody else has seen it since.
  Future<bool> takeBackLater(String id) async {
    if (_mySigns(DateTime.now()).any((s) => s.id == id)) {
      await signs!.undo([id]);
      return true;
    }
    if (!mine().any((h) => h.id == id)) return false;
    if (_last == id) _last = null;
    await takeBack(id, doubles: true);
    return true;
  }

  static String _where(LatLng at, LatLng to) {
    final meters = distanceMeters(at.latitude, at.longitude, to.latitude, to.longitude);
    return meters < 50 ? 'where you are' : '${formatDistance(meters)} ${compassTo(at, to)}';
  }

  static String _ago(Duration since) => switch (since) {
    _ when since.inMinutes < 1 => 'Just now',
    _ when since.inHours < 1 => '${since.inMinutes} min ago',
    _ when since.inDays < 1 => '${since.inHours} h ago',
    _ => '${since.inDays} d ago',
  };
}

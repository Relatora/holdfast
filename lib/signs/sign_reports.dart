/// Adding a traffic light or a stop sign that the map lacks: from the road
/// with one tap, or by pressing on the map. The phone and the car both do it
/// through here, and say the same.
///
/// Plain Dart.
library;

import 'package:latlong2/latlong.dart';

import '../hazards/hazard_repository.dart';
import '../navigation/route_track.dart' show RouteTrack;
import '../pois/poi.dart' show distanceMeters, formatDistance;
import '../routing/road_signs.dart';
import '../routing/routing_graph.dart';
import 'junction.dart';

/// What came of it: what to tell, and what can be undone.
class SignAnswer {
  const SignAnswer(this.what, {this.whoSees, this.added = const [], this.which = const []});

  /// It could be more than one junction: ask which of these.
  const SignAnswer.ask(List<SignChoice> which) : this('Which junction?', which: which);

  /// What was put where, or why nothing was.
  final String what;

  /// Who else has it now, for what was added.
  final String? whoSees;

  String get says => whoSees == null ? what : '$what. $whoSees';

  /// The ids of what was put on the map; none when nothing was.
  final List<String> added;
  bool get done => added.isNotEmpty;

  /// The junctions to choose from, the likeliest first.
  final List<SignChoice> which;
}

/// A junction that may be the one that is meant.
class SignChoice {
  const SignChoice(this.junction, {required this.where, this.way});
  final Junction junction;

  /// For a stop sign: which way you are going when you come to it.
  final int? way;

  /// How far it is and whereabouts; and for a stop sign, for whom.
  final String where;
}

class SignReports {
  SignReports({required this.repo, required this.streets});
  final HazardRepository repo;

  /// The streets around a place, or null where no map with streets is saved.
  final Future<RoutingGraph?> Function(LatLng at) streets;

  static const noStreets = SignAnswer('There are no streets on your phone for here. Get the map of this area first.');

  /// Adds [sign] at the junction that was just passed, or that you stand
  /// before, [along] metres down [track].
  Future<SignAnswer> addOnTheWay(RoadSign sign, RouteTrack track, double along) async {
    final graph = await streets(track.pointAt(along));
    if (graph == null) return noStreets;
    final meant = junctionOnTheWay(graph, track, along);
    return meant == null
        ? const SignAnswer('No junction close enough to be sure. Later, press on it on the map to add it.')
        : add(sign, meant.junction, ways: [meant.way]);
  }

  /// As [addOnTheWay], and where that can't be sure, or without a road to
  /// follow, it asks: with the junctions around [here] that the map has no
  /// [sign] at.
  Future<SignAnswer> addNear(RoadSign sign, LatLng here, {RouteTrack? track, double along = 0}) async {
    final graph = await streets(here);
    if (graph == null) return noStreets;
    if (track != null && junctionOnTheWay(graph, track, along) != null) return addOnTheWay(sign, track, along);
    final (:choices, :any) = _around(graph, sign, here, track, along);
    if (choices.isNotEmpty) return SignAnswer.ask(choices);
    return SignAnswer(any ? 'The map has one at every junction near here.' : 'There is no junction near here.');
  }

  /// So far around you a junction is still one that you can see, or have just
  /// come from.
  static const _nearMeters = 400.0;

  /// More than these nobody reads in a car.
  static const _most = 6;

  ({List<SignChoice> choices, bool any}) _around(
    RoutingGraph graph,
    RoadSign sign,
    LatLng here,
    RouteTrack? track,
    double along,
  ) {
    final all = junctionsNear(graph, here, _nearMeters);
    final real = all.where((j) => !j.minor).toList();
    final onTheRoad = <SignChoice>[], others = <SignChoice>[];
    final corners = <LatLng>{};
    // With only entrances around, one of them is meant.
    for (final junction in real.isEmpty ? all : real) {
      // A wide junction is several points, and is still one.
      if (corners.contains(junction.at)) continue;
      corners.addAll([junction.at, ...junction.also]);
      final passes = [
        for (final there in track?.passes(junction.at, 12) ?? const <double>[])
          if ((there - along).abs() <= _nearMeters) there,
      ]..sort((a, b) => (a - along).abs().compareTo((b - along).abs()));
      if (passes.firstOrNull case final there?) {
        final way = track!.bearingAt((there - 8).clamp(0, double.infinity)).round() % 360;
        if (_lacks(sign, junction, way)) {
          final far = formatDistance((there - along).abs());
          onTheRoad.add(SignChoice(junction, way: way, where: there >= along ? '$far ahead' : '$far back'));
        }
        continue;
      }
      final meters = distanceMeters(here.latitude, here.longitude, junction.at.latitude, junction.at.longitude);
      final to = const Distance().bearing(here, junction.at).round() % 360;
      final where = '${formatDistance(meters)} ${Approach(to, null).direction}';
      if (sign != RoadSign.stop) {
        if (_lacks(sign, junction, null)) others.add(SignChoice(junction, where: where));
        continue;
      }
      // A stop sign is for one road only, so that has to be said as well: and
      // first, as a car's list may cut off the end.
      for (final from in junction.approaches) {
        if (!_lacks(sign, junction, from.way)) continue;
        final road = from.road == null ? '' : ' on ${from.road}';
        others.add(SignChoice(junction, way: from.way, where: 'Going ${from.direction}$road, $where'));
      }
    }
    return (choices: [...onTheRoad, ...others].take(_most).toList(), any: all.isNotEmpty);
  }

  bool _lacks(RoadSign sign, Junction junction, int? way) {
    final to = sign == RoadSign.stop ? way : null;
    return !junction.has(sign, way: to) && !isYours(sign, junction, way: to);
  }

  /// Adds [sign] at [junction]; a stop sign for those who come to it going
  /// each of [ways].
  Future<SignAnswer> add(RoadSign sign, Junction junction, {List<int> ways = const []}) async {
    final where = junction.name, stop = sign == RoadSign.stop;
    final missing = <int?>[
      for (final way in stop ? ways : const [null])
        if (!junction.has(sign, way: way) && !isYours(sign, junction, way: way)) way,
    ];
    if (missing.isEmpty) return SignAnswer('${sign.label} at $where: the map has it already.');
    final added = [
      for (final way in missing) (await repo.addSign(sign, junction.at, way: way, also: junction.also)).id,
    ];
    final others = added.every((id) => repo.signById(id)?.isShared ?? false);
    return SignAnswer(
      '${missing.length == 1 ? sign.label : '${missing.length} ${sign.label.toLowerCase()}s'} added at $where',
      whoSees: others ? 'Someone else added it too, so now everybody has it.' : 'Others get it once a second person adds it.',
      added: added,
    );
  }

  /// Whether you have added it there yourself.
  bool isYours(RoadSign sign, Junction junction, {int? way}) =>
      repo.signs.any((s) => s.sign == sign && s.isFrom(repo.deviceId) && s.first.isAt(junction.at, way));

  Future<void> undo(Iterable<String> ids) => Future.wait([for (final id in ids) repo.voteSign(id, there: false)]);
}

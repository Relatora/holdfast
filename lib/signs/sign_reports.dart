/// Adding a traffic light or a stop sign that the map lacks: from the road
/// with one tap, or by pressing on the map. The phone and the car both do it
/// through here, and say the same.
///
/// Plain Dart.
library;

import 'package:latlong2/latlong.dart';

import '../hazards/hazard_repository.dart';
import '../navigation/route_track.dart' show RouteTrack;
import '../routing/road_signs.dart';
import '../routing/routing_graph.dart';
import 'junction.dart';

/// What came of it: what to tell, and what can be undone.
class SignAnswer {
  const SignAnswer(this.what, {this.whoSees, this.added = const []});

  /// What was put where, or why nothing was.
  final String what;

  /// Who else has it now, for what was added.
  final String? whoSees;

  String get says => whoSees == null ? what : '$what. $whoSees';

  /// The ids of what was put on the map; none when nothing was.
  final List<String> added;
  bool get done => added.isNotEmpty;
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

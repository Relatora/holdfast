/// What to say about a route before setting off: can it still be driven,
/// walked or ridden ahead of what is coming, and until when.
///
/// Plain Dart, on the same sums as the outlook (lib/outlook/outlook.dart),
/// so the panel, the cloud on the map and this always agree.
library;

import '../hazards/hazard.dart';
import '../navigation/route_track.dart';
import '../outlook/outlook.dart';
import '../outlook/outlook_text.dart';
import '../pois/poi.dart' show formatDistance;
import '../traffic/road_traffic.dart';
import 'router.dart';

/// How many places along a route are checked against each hazard. Enough
/// that no cloud slips between two of them on a trip across a city.
const _checks = 160;

/// The last moment to set out on [plan]; [LeaveBy.never] when nothing
/// reaches it within the outlook's horizon.
LeaveBy leaveByFor(RoutePlan plan, List<Hazard> hazards, {required DateTime now, RouteTrack? track}) {
  final dangers = hazards.firm.toList();
  if (dangers.isEmpty) return LeaveBy.never;
  track ??= RouteTrack(plan);
  final leave = leaveBy(
    [
      for (var i = 0; i <= _checks; i++)
        () {
          final along = track!.length * i / _checks;
          return (at: track.pointAt(along), after: Duration(seconds: track.secondsAt(along).round()));
        }(),
    ],
    dangers,
    now: now,
  );
  return leave.at?.isAfter(now.add(outlookHorizon)) ?? false ? LeaveBy.never : leave;
}

String byMode(TravelMode mode) => switch (mode) {
  TravelMode.walk => 'on foot',
  TravelMode.bike => 'by bike',
  TravelMode.car => 'by car',
  TravelMode.train => 'by train',
};

/// "< 1 min", "12 min", "1 h 5 min".
String tripLength(Duration d) {
  if (d.inMinutes < 1) return '< 1 min';
  if (d.inMinutes < 60) return '${d.inMinutes} min';
  return '${d.inHours} h ${d.inMinutes % 60} min';
}

/// The panel's words for [plan] to [label], setting out at [start] (the
/// time on the dial). [setBack] is how far the place is from where the route
/// ends, in metres, and [traffic] where the route is slow.
Statement describeRoute(
  RoutePlan plan,
  String label,
  LeaveBy leave, {
  required DateTime now,
  required DateTime start,
  required String Function(DateTime) clock,
  double setBack = 0,
  List<TrafficStretch> traffic = const [],
}) {
  final ahead = start.difference(now) >= const Duration(minutes: 1);
  final by = leave.at;
  final what = leave.because == null ? '' : driftInSentence(leave.because!.type);

  if (leave.tooLate(start)) {
    return Statement(
      ahead ? 'Too late to leave at ${clock(start)}' : 'It is too late for this route',
      by!.isBefore(now)
          ? 'By the time you got there, $what would be on the road. Try another way to travel, or get indoors.'
          : 'The last safe start is about ${clock(by)}. After that $what is on the road.',
      OutlookState.now,
    );
  }
  final takes = plan.duration + Duration(seconds: extraUntil(traffic, double.infinity).round());
  final slow = trafficOnTheWay(traffic);
  final facts =
      '${formatDistance(plan.meters)}, arrive ${clock(start.add(takes))}'
      '${ahead ? ' if you leave at ${clock(start)}' : ''}.'
      '${plan.stops.isEmpty ? '' : ' Time at the stops isn\'t counted.'}'
      '${setBack > Router.setBackMeters ? ' The road ends about ${formatDistance(setBack)} from it.' : ''}'
      '${slow == null ? '' : ' $slow'}';
  final headline = '$label, ${tripLength(takes)} ${byMode(plan.mode)}';
  final from = leave.startsIn;
  if (from != null && !leave.leadsOut) {
    return Statement(
      headline,
      '$facts It stays in ${driftInSentence(from.type)} all the way. Get indoors if you can.',
      OutlookState.now,
    );
  }
  // Areas with no hazard behind them, such as poisoned ground, have no hour
  // to be ahead of. A cloud has, and that is said below: being where it will
  // be in three hours is no reason to stay.
  if (plan.throughHazard && (plan.through.isEmpty || plan.through.any((s) => s is Avoid))) {
    return Statement(headline, '$facts No route avoids every hazard. Take care on the way.', OutlookState.now);
  }
  final avoiding = plan.avoided == 0 ? '' : ' Keeps clear of ${plan.avoided} hazard${plan.avoided == 1 ? '' : 's'}.';
  if (by != null) {
    return Statement(
      headline,
      '$facts$avoiding Leave by ${clock(by)} and you stay ahead of $what all the way.',
      OutlookState.soon,
    );
  }
  if (from != null) {
    return Statement(headline, '$facts It takes you out of ${driftInSentence(from.type)}.$avoiding', OutlookState.soon);
  }
  return Statement(headline, '$facts$avoiding', OutlookState.clear);
}

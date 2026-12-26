/// The answer while under way: are you ahead of what is coming, all the way
/// to the end of the road.
///
/// Plain Dart, on the outlook's sums (lib/outlook/outlook.dart).
library;

import '../deck/time_dial.dart' show DialSegment, DialTone;
import '../hazards/hazard.dart';
import '../outlook/outlook.dart';
import '../outlook/outlook_text.dart';
import 'route_track.dart';

/// One place on the road, and the first hazard to get to it.
typedef RoadPoint = ({double along, DateTime? arrives, Hazard? by});

/// A route checked against the hazards on the map. Checking takes a moment,
/// so it is done when the route, the hazards or the minute change, and read
/// on every step of the way.
class RoadCheck {
  RoadCheck._(this.track, this.points);

  factory RoadCheck(RouteTrack track, Iterable<Hazard> hazards, {required DateTime now}) {
    // Telling a driver to turn round takes more than an estimated wind.
    final known = [for (final h in hazards) h.withoutEstimates];
    const pieces = 160;
    final horizon = now.add(outlookHorizon);
    return RoadCheck._(track, [
      for (var i = 0; i <= pieces; i++)
        () {
          final along = track.length * i / pieces;
          DateTime? arrives;
          Hazard? by;
          for (final hazard in known) {
            final at = arrivalAt(hazard, track.pointAt(along));
            if (at != null && !at.isAfter(horizon) && (arrives == null || at.isBefore(arrives))) {
              arrives = at;
              by = hazard;
            }
          }
          return (along: along, arrives: arrives, by: by);
        }(),
    ]);
  }

  final RouteTrack track;
  final List<RoadPoint> points;

  RoadPoint at(double along) =>
      points[track.length <= 0 ? 0 : (along / track.length * (points.length - 1)).round().clamp(0, points.length - 1)];

  /// The rim of the dial, for a trip begun at [start]: red where a hazard
  /// is on the road by the time you get there, amber where it comes later,
  /// clear beyond.
  List<DialSegment> rim(DateTime start) {
    DialTone tone(RoadPoint p) {
      if (p.arrives == null) return DialTone.clear;
      final you = start.add(Duration(milliseconds: (track.secondsAt(p.along) * 1000).round()));
      return p.arrives!.isAfter(you) ? DialTone.soon : DialTone.now;
    }

    final segments = <DialSegment>[];
    for (final (i, p) in points.indexed) {
      final u = i / (points.length - 1), t = tone(p);
      if (segments.isNotEmpty && segments.last.tone == t) {
        segments.last = DialSegment(segments.last.from, u, t);
      } else {
        segments.add(DialSegment(segments.isEmpty ? 0 : segments.last.to, u, t));
      }
    }
    return segments;
  }
}

/// The first hazard on [road], if its end is out of that hazard's reach.
HazardType? clearAtTheEnd(RoadCheck road) =>
    road.points.last.arrives == null ? road.points.where((p) => p.by != null).firstOrNull?.by?.type : null;

/// What the panel says [along] the road at [now]. [traffic] is a sentence about
/// what is slow on it.
Statement describeDrive(
  RoadCheck road, {
  required double along,
  required DateTime now,
  required String destination,
  required bool arrived,
  required String Function(DateTime) clock,
  required String Function(double) distance,
  String? traffic,
}) {
  final track = road.track;
  final gone = track.secondsAt(along);
  Duration to(double there) => Duration(milliseconds: ((track.secondsAt(there) - gone) * 1000).round());
  final threat = road.points.where((p) => p.by != null).firstOrNull?.by;
  final left = to(track.length), metersLeft = track.length - along;

  if (arrived) {
    final clearOf = clearAtTheEnd(road);
    return Statement(
      clearOf != null ? 'You\'ve arrived, clear of ${driftInSentence(clearOf)}' : 'You\'ve arrived',
      destination,
      road.points.last.arrives == null ? OutlookState.clear : OutlookState.soon,
    );
  }

  final togo = '${formatAhead(left)} and ${distance(metersLeft)} to go';
  final arrival = clock(now.add(left));
  final slow = traffic == null ? '' : ' $traffic';
  final facts = 'Arrive $arrival, $togo.$slow';
  final ahead = [
    for (final p in road.points)
      if (p.along > along) p,
  ];

  String demo(Hazard hazard) => hazard.isDemo ? 'Only a demo. ' : '';
  final here = road.at(along);
  if (here.arrives != null && !here.arrives!.isAfter(now)) {
    final out = ahead.where((p) => p.arrives == null || p.arrives!.isAfter(now.add(to(p.along)))).firstOrNull;
    final type = here.by!.type;
    return Statement(
      travels(type) ? 'You are in ${driftInSentence(type)}' : '${type.label} where you are',
      out == null
          ? '${demo(here.by!)}This road stays in it. Turn round, or get indoors. $facts'
          : '${demo(here.by!)}Keep going: you are clear of it in ${distance(out.along - along)}. $facts',
      OutlookState.now,
    );
  }

  final caught = ahead.where((p) => p.arrives != null && !p.arrives!.isAfter(now.add(to(p.along)))).firstOrNull;
  if (caught != null) {
    final type = caught.by!.type;
    // Already lying across it: a wire, a flood, or smoke that got there
    // first. Nothing is on its way.
    final there = !caught.arrives!.isAfter(now);
    return Statement(
      there ? '${driftName(type)} on this road' : '${driftName(type)} gets to this road before you',
      '${demo(caught.by!)}${distance(caught.along - along)} ahead${there ? '' : ', from about ${clock(caught.arrives!)}'}. '
      'Take another way, or get indoors. $facts',
      OutlookState.now,
    );
  }

  RoadPoint? next;
  for (final p in ahead) {
    if (p.arrives != null && (next == null || p.arrives!.isBefore(next.arrives!))) next = p;
  }
  if (next != null) {
    return Statement(
      'You\'re ahead of ${driftInSentence(next.by!.type)}',
      'It reaches this road at about ${clock(next.arrives!)}. $facts',
      OutlookState.soon,
    );
  }
  return threat != null
      ? Statement('You\'re out of its path', facts, OutlookState.clear)
      : Statement('Arrive $arrival', '$togo.$slow', OutlookState.clear);
}

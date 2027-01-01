import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../deck/answer_deck.dart';
import '../deck/time_dial.dart';
import '../hazards/hazard.dart';
import '../hazards/hazard_details.dart';
import '../outlook/outlook.dart';
import '../outlook/outlook_text.dart';
import '../pois/poi.dart' show formatDistance;
import '../routing/directions_panel.dart' show turnIcon;
import '../routing/router.dart' show Turn;
import '../routing/stop_list.dart';
import '../routing/trip_stops.dart';
import '../traffic/road_traffic.dart';
import '../weather/weather_alert.dart';
import 'closing.dart';
import 'closing_view.dart';
import 'detour.dart';
import 'drive_answer.dart';
import 'drive_controller.dart';
import 'drive_view.dart' show formatClock;
import 'route_track.dart';

/// The panel while driving. The dial has become the trip: you are the arrow
/// on it, the dots are the turns, and dragging it looks ahead down the road.
///
/// It says whether you stay ahead of what is coming, and turns into the
/// question when a reported hazard is near: "Flood ahead. Still there?"
class DriveDeck extends StatefulWidget {
  const DriveDeck({
    super.key,
    required this.drive,
    required this.destination,
    required this.hazards,
    required this.onEnd,
    required this.onAnswer,
    required this.onReport,
    this.weather = const [],
    this.onWalkOn,
    this.onParked,
    this.onAddStop,
    this.onSkipStop,
    this.places = const [],
    this.onPlaces,
    this.onBestOrder,
    this.sooner,
    this.working = false,
    this.detours,
    this.closings,
  });

  final DriveController drive;

  /// Offers a way round what is on the road.
  final DetourWatch? detours;

  /// Asks whether to go on to a place that will be closed.
  final ClosingWatch? closings;

  /// The weather alerts where you are. Only one that says to take shelter
  /// is worth taking the road's place for.
  final List<WeatherAlert> weather;
  final String destination;
  final List<Hazard> hazards;
  final VoidCallback onEnd;

  /// A vote on the hazard ahead, or null to wave the question away.
  final void Function(HazardAhead alert, VoteKind? kind) onAnswer;

  /// Report a hazard where you are.
  final VoidCallback onReport;

  /// Goes on foot from the parking to the place itself, when that is what
  /// the drive was for.
  final VoidCallback? onWalkOn;

  /// Remembers where the car is, at the end of a drive.
  final VoidCallback? onParked;

  /// Looks for somewhere to call at, and leaves out the next stop.
  final VoidCallback? onAddStop, onSkipStop;

  /// Everywhere the trip still goes, the end last, and what to do with them in
  /// another order.
  final List<TripStop> places;
  final ValueChanged<List<TripStop>>? onPlaces;

  /// Finds the quickest order, and how much [sooner] that one is there.
  final VoidCallback? onBestOrder;
  final Duration? sooner;

  /// Another way is being looked for.
  final bool working;

  @override
  State<DriveDeck> createState() => _DriveDeckState();
}

class _DriveDeckState extends State<DriveDeck> {
  bool _steps = false, _order = false;
  RoadCheck? _road;
  Object? _roadKey;

  RoadCheck _check(RouteTrack track, DateTime now) {
    final key = (track, Object.hashAll(widget.hazards), now.millisecondsSinceEpoch ~/ 60000);
    if (key != _roadKey) {
      _roadKey = key;
      _road = RoadCheck(track, widget.hazards, now: now);
    }
    return _road!;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.drive, widget.detours, widget.closings]),
    builder: (context, _) {
      final drive = widget.drive;
      final track = drive.track;
      if (track == null) return const SizedBox.shrink();
      // With one place left there is nothing to put in order.
      if (widget.places.length < 2) _order = false;
      final now = drive.now;
      final road = _check(track, now);
      final progress = drive.progress;
      final along = progress?.alongMeters ?? 0;
      final arrived = progress?.state == NavState.arrived;
      final looking = drive.peekMeters;
      final detour = arrived ? null : widget.detours?.offer;
      final closing = arrived || detour != null ? null : widget.closings?.question;
      final alert = arrived || looking != null || detour != null || closing != null ? null : drive.alert;
      // Whatever the road asks comes first; the list is there again after it.
      final ordering =
          _order && !drive.preview && !arrived && alert == null && detour == null && closing == null && looking == null;
      String clock(DateTime t) => formatClock(context, t);

      var says = describeDrive(
        road,
        along: along,
        now: now,
        destination: widget.destination,
        arrived: arrived,
        clock: clock,
        distance: formatDistance,
        traffic: trafficAhead(track.traffic, along),
      );
      if (!arrived && !drive.preview) {
        says = withWeather(says, shelterNow(widget.weather, now), now, now: now, here: true, clock: clock);
      }
      if (looking != null) says = _lookingAt(track, looking, says.state, clock);
      if (alert != null) says = _asking(alert, says, preview: drive.preview);
      if (detour != null) {
        final away = formatTurnDistance(math.max(0, detour.atMeters - along));
        says = Statement(detour.title, 'On your road in $away. ${detour.cost}', OutlookState.soon);
      }
      if (closing != null) says = closingStatement(context, closing);
      final arrival = now.add(Duration(milliseconds: ((track.totalSeconds - track.secondsAt(along)) * 1000).round()));
      final length = track.length <= 0 ? 1.0 : track.length;

      return AnswerDeck(
        state: says.state,
        asks:
            detour?.hazard.id ??
            (closing == null ? null : 'closed') ??
            alert?.hazard.id ??
            (arrived ? 'arrived' : null),
        dial: (field) => TimeDial(
          value: ((looking ?? along) / length).clamp(0.0, 1.0),
          onChanged: arrived ? null : (v) => drive.peek(v * length),
          segments: road.rim(arrival.subtract(Duration(milliseconds: (track.totalSeconds * 1000).round()))),
          ticks: [(0, 'Start'), (1, clock(arrival))],
          dots: _turns(track, length),
          field: field,
          knob: DialKnob.arrow,
          label: 'Look along the route',
          valueText: (v) => '${formatDistance((1 - v) * length)} from the end',
        ),
        children: [
          DeckSentence(says.headline, detail: _detail(says.detail, drive), small: true),
          if (ordering) ...[
            SizedBox(
              height: 12,
              child: widget.working
                  ? const Center(
                      child: LinearProgressIndicator(minHeight: 6, borderRadius: BorderRadius.all(Radius.circular(3))),
                    )
                  : null,
            ),
            StopList(points: widget.places, hasStart: false, onPoints: widget.onPlaces!, saved: widget.sooner),
          ] else if (_steps && !arrived && alert == null && detour == null && closing == null)
            _StepsLeft(
              track: track,
              along: along,
              onTap: (s) => drive.peek(s.alongMeters),
              nextStop: _nextStop(drive)?.label,
              onAddStop: drive.preview ? null : widget.onAddStop,
              onSkipStop: drive.preview ? null : widget.onSkipStop,
              onOrder: drive.preview || widget.onPlaces == null || widget.places.length < 2
                  ? null
                  : () => setState(() => _order = true),
            ),
          if (detour != null)
            DeckActions([
              DeckButton(
                key: ValueKey(detour),
                label: 'Go around',
                main: true,
                countdown: detour.thinking == null ? null : (total: detour.thinking!, left: detour.left!),
                onPressed: widget.detours!.accept,
              ),
              DeckButton(label: 'Stay on', tooltip: 'Stay on this road', onPressed: widget.detours!.decline),
            ])
          else if (closing != null)
            ClosingAnswers(watch: widget.closings!, question: closing)
          else if (alert != null)
            DeckActions([
              if (drive.preview || !alert.asks)
                DeckButton(label: 'Carry on', main: true, onPressed: () => widget.onAnswer(alert, null))
              else ...[
                DeckButton(label: 'Still there', main: true, onPressed: () => widget.onAnswer(alert, VoteKind.confirm)),
                DeckButton(label: 'Gone', onPressed: () => widget.onAnswer(alert, VoteKind.clear)),
                DeckButton(
                  icon: Icons.close_rounded,
                  tooltip: 'Dismiss',
                  onPressed: () => widget.onAnswer(alert, null),
                ),
              ],
            ])
          else if (arrived)
            DeckActions([
              DeckButton(
                label: 'Done',
                icon: Icons.check_rounded,
                main: widget.onWalkOn == null,
                onPressed: widget.onEnd,
              ),
              if (widget.onWalkOn case final onWalkOn?)
                DeckButton(
                  label: 'Walk on',
                  tooltip: 'Directions on foot from the car to the door',
                  icon: Icons.directions_walk_rounded,
                  main: true,
                  onPressed: onWalkOn,
                )
              else if (widget.onParked case final onParked?)
                DeckButton(
                  label: 'Save spot',
                  tooltip: 'Remember where the car is parked',
                  icon: Icons.local_parking_rounded,
                  onPressed: onParked,
                ),
              _report(),
            ])
          else if (ordering)
            DeckActions([
              if (widget.onBestOrder case final best?)
                DeckButton(
                  label: 'Best order',
                  tooltip: 'Find the quickest order',
                  onPressed: widget.working ? null : best,
                ),
              DeckButton(label: 'Done', main: true, onPressed: () => setState(() => _order = false)),
            ])
          else
            DeckActions([
              DeckButton(label: 'End', tooltip: 'End guidance', onPressed: widget.onEnd),
              DeckButton(
                label: _steps ? 'Hide' : 'Steps',
                tooltip: _steps ? 'Hide steps' : 'Show steps',
                onPressed: () => setState(() => _steps = !_steps),
              ),
              if (drive.preview) DeckButton(label: drive.paused ? 'Drive on' : 'Pause', onPressed: drive.togglePause),
              _report(),
            ]),
        ],
      );
    },
  );

  /// In words on a real trip. A preview needs the room for its Pause.
  DeckButton _report() => DeckButton(
    label: widget.drive.preview ? null : 'Report',
    icon: widget.drive.preview ? Icons.add_alert_rounded : null,
    tooltip: 'Report a hazard where you are',
    onPressed: widget.onReport,
  );

  static String _detail(String detail, DriveController drive) => [
    if (drive.preview) 'Preview.',
    if (drive.justRerouted) 'New route.',
    if (_nextStop(drive) case final stop?)
      'Stop at ${stop.label} in ${formatDistance(math.max(0, stop.alongMeters - (drive.progress?.alongMeters ?? 0)))}.',
    detail,
  ].join(' ');

  /// The stop the trip calls at next, if there is one before the end.
  static TrackStop? _nextStop(DriveController drive) =>
      drive.track?.stops.elementAtOrNull(drive.progress?.stopsDone ?? 0);

  /// Looking down the road with the dial.
  static Statement _lookingAt(RouteTrack track, double along, OutlookState state, String Function(DateTime) clock) {
    TrackStep? road;
    for (final s in track.steps) {
      if (s.alongMeters <= along + 3) road = s;
    }
    return Statement(
      road == null ? 'Looking ahead' : signWords(road.step.instruction).$2,
      '${formatDistance(track.length - along)} before the end. Let go to come back.',
      state,
    );
  }

  static Statement _asking(HazardAhead alert, Statement drive, {required bool preview}) {
    final where = alert.inside
        ? 'You are in it.'
        : alert.aheadMeters < 15
        ? 'You are passing it.'
        : alert.clearanceMeters <= 0
        ? 'On the route in ${formatTurnDistance(alert.aheadMeters)}.'
        : 'Beside the route in ${formatTurnDistance(alert.aheadMeters)}.';
    final ago = DateTime.now().difference(alert.hazard.reportedAt);
    final reported = alert.hazard.startsAt != null || ago.isNegative
        ? ''
        : ' Reported ${ago.inMinutes < 1 ? 'just now' : '${formatAhead(Duration(minutes: ago.inMinutes))} ago'}.';
    return Statement(
      // In the preview you aren't really there, so there is nothing to vote on.
      preview || !alert.asks ? alert.title : '${alert.title}. Still there?',
      '$where${alert.asks ? reported : _official(alert.hazard)}${preview && alert.asks ? ' Drive past for real, and you can say whether it is still there.' : ''}',
      alert.inside || drive.state == OutlookState.now ? OutlookState.now : OutlookState.soon,
    );
  }

  /// Which fire or volcano, for one that isn't asked about: " The Greene Mountain fire,
  /// about 12 ha."
  static String _official(Hazard hazard) => switch (hazard) {
    Hazard(:final wildfire?) => ' ${sentenceCase(describeFire(wildfire))}.',
    Hazard(:final eruption?) => ' ${describeEruption(eruption)}.',
    _ => '',
  };

  /// The turns, as marks on the dial; a street full of them is thinned out.
  static List<double> _turns(RouteTrack track, double length) {
    final marks = <double>[];
    for (final s in track.steps) {
      if (s.step.turn == Turn.start || s.step.turn == Turn.arrive) continue;
      final at = s.alongMeters / length;
      if (at > 0.03 && at < 0.97 && (marks.isEmpty || at - marks.last > 0.03)) marks.add(at);
    }
    return marks;
  }
}

/// The turns still to come; tapping one looks at it on the map.
class _StepsLeft extends StatelessWidget {
  const _StepsLeft({
    required this.track,
    required this.along,
    required this.onTap,
    this.nextStop,
    this.onAddStop,
    this.onSkipStop,
    this.onOrder,
  });

  final String? nextStop;
  final VoidCallback? onAddStop, onSkipStop, onOrder;

  final RouteTrack track;
  final double along;
  final ValueChanged<TrackStep> onTap;

  @override
  Widget build(BuildContext context) {
    final upcoming = [
      for (final s in track.steps)
        if (s.alongMeters > along + 3 && s.step.turn != Turn.start) s,
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.25),
        child: ListView(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          children: [
            if (onAddStop case final add?)
              DeckRow(icon: Icons.add_location_alt_rounded, title: 'Add a stop', onTap: add),
            if ((nextStop, onSkipStop) case (final stop?, final skip?))
              DeckRow(icon: Icons.wrong_location_rounded, title: 'Skip $stop', onTap: skip),
            if (onOrder case final order?)
              DeckRow(icon: Icons.swap_vert_rounded, title: 'Change the order', onTap: order),
            for (final s in upcoming)
              DeckRow(
                icon: turnIcon(s.step.turn, s.kind),
                title: s.step.instruction,
                figure: formatTurnDistance(s.alongMeters - along),
                onTap: () => onTap(s),
              ),
          ],
        ),
      ),
    );
  }
}

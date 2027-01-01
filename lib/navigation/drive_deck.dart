import 'dart:async';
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
import '../routing/road_signs.dart' show SpeedLimit, speedNumber;
import '../routing/router.dart' show TravelMode, Turn;
import '../routing/stop_list.dart';
import '../routing/trip_stops.dart';
import '../theme/app_theme.dart';
import '../theme/holdfast_colors.dart';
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

  /// The step whose speed is being set, by its number: null for the one under way.
  int? _speedStep;
  RoadCheck? _road;
  Object? _roadKey;

  RoadCheck _check(RouteTrack track, DateTime now) {
    final key = (track, track.speeds, Object.hashAll(widget.hazards), now.millisecondsSinceEpoch ~/ 60000);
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
      final under = track.stepAt(along);
      // Once it is being driven, it's about where you are again.
      if (_speedStep case final set? when set <= under || set >= track.steps.length) _speedStep = null;
      final speedStep = _speedStep ?? under;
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
          if (drive.preview && !arrived && alert == null && track.canChooseSpeed(speedStep))
            SpeedRow(
              road: signWords(track.steps[speedStep].step.instruction).$2,
              limit: track.limitAt(speedStep == under ? along : track.steps[speedStep].alongMeters + 1),
              ahead: speedStep != under,
              metersPerSecond: track.speedOf(speedStep),
              mode: track.plan.mode,
              miles: track.milesAt(track.steps[speedStep].alongMeters),
              onChanged: (speed) => drive.setSpeed(speed, index: speedStep),
            ),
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
              onTap: (s) {
                if (drive.preview) _speedStep = track.steps.indexOf(s);
                drive.peek(s.alongMeters);
              },
              showSpeeds: drive.preview,
              speed: track.steps.isEmpty
                  ? ''
                  : formatSpeed(track.speedOf(speedStep), miles: track.milesAt(track.steps[speedStep].alongMeters)),
              onSameSpeed: drive.preview && track.canChooseSpeed(speedStep)
                  ? () => drive.setSpeed(track.speedOf(speedStep))
                  : null,
              onPlannedSpeeds: track.speeds.isEmpty ? null : drive.clearSpeeds,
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
    ?_gain(drive.sooner),
    if (drive.justRerouted) 'New route.',
    if (_nextStop(drive) case final stop?)
      'Stop at ${stop.label} in ${formatDistance(math.max(0, stop.alongMeters - (drive.progress?.alongMeters ?? 0)))}.',
    detail,
  ].join(' ');

  /// What the speeds chosen in a preview make of the trip.
  static String? _gain(Duration sooner) {
    final seconds = sooner.inSeconds.abs();
    if (seconds < 5) return null;
    final much = seconds < 60 ? '$seconds s' : formatAhead(Duration(minutes: (seconds / 60).round()));
    return '$much ${sooner.isNegative ? 'later' : 'sooner'} than planned.';
  }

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
    this.showSpeeds = false,
    this.speed = '',
    this.onSameSpeed,
    this.onPlannedSpeeds,
  });

  /// Only in a preview: on a real drive it is up to the road.
  final bool showSpeeds;

  /// The one being set, in words.
  final String speed;

  /// That one for every step, and back to the plan's.
  final VoidCallback? onSameSpeed, onPlannedSpeeds;

  final String? nextStop;
  final VoidCallback? onAddStop, onSkipStop, onOrder;

  final RouteTrack track;
  final double along;
  final ValueChanged<TrackStep> onTap;

  String? _speedOn(TrackStep s) {
    final index = track.steps.indexOf(s);
    if (!showSpeeds || !track.canChooseSpeed(index)) return null;
    return formatSpeed(track.speedOf(index), miles: track.milesAt(s.alongMeters));
  }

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
            if (onPlannedSpeeds case final planned?)
              DeckRow(icon: Icons.restart_alt_rounded, title: 'Speeds as planned', onTap: planned),
            if (onSameSpeed case final same?)
              DeckRow(icon: Icons.speed_rounded, title: '$speed on every step', onTap: same),
            for (final s in upcoming)
              DeckRow(
                icon: turnIcon(s.step.turn, s.kind),
                title: s.step.instruction,
                subtitle: _speedOn(s),
                figure: formatTurnDistance(s.alongMeters - along),
                onTap: () => onTap(s),
              ),
          ],
        ),
      ),
    );
  }
}

/// "80 km/h", or in miles where the road goes by those.
String formatSpeed(double metersPerSecond, {required bool miles}) =>
    '${speedNumber(metersPerSecond * 3.6, miles: miles)} ${miles ? 'mph' : 'km/h'}';

/// Sets how fast a preview goes on one step: a press for a little, holding on
/// for a lot.
class SpeedRow extends StatefulWidget {
  const SpeedRow({
    super.key,
    required this.road,
    this.limit,
    required this.ahead,
    required this.metersPerSecond,
    required this.mode,
    required this.miles,
    required this.onChanged,
  });

  /// The road of the step, and whether that is still to come.
  final String road;
  final bool ahead;

  /// What is posted there. A tall panel leaves no room for the sign itself.
  final SpeedLimit? limit;
  final double metersPerSecond;
  final TravelMode mode;
  final bool miles;
  final ValueChanged<double> onChanged;

  /// The slowest and fastest there is to choose, and how much a press adds, in
  /// what the road goes by.
  static (int, int, int) rangeOf(TravelMode mode, {required bool miles}) => switch (mode) {
    TravelMode.car => miles ? (5, 120, 5) : (5, 200, 5),
    TravelMode.bike => miles ? (3, 30, 1) : (5, 50, 1),
    _ => miles ? (1, 9, 1) : (1, 15, 1),
  };

  @override
  State<SpeedRow> createState() => _SpeedRowState();
}

class _SpeedRowState extends State<SpeedRow> {
  Timer? _held;

  void _change(int way) {
    final (least, most, step) = SpeedRow.rangeOf(widget.mode, miles: widget.miles);
    final shown = speedNumber(widget.metersPerSecond * 3.6, miles: widget.miles);
    // To the next round number: 47 becomes 50, and then 55.
    final next = way > 0 ? (shown ~/ step + 1) * step : ((shown - 1) ~/ step) * step;
    final chosen = next.clamp(least, most);
    if (chosen == shown) return;
    final kmh = chosen * (widget.miles ? 1.609 : 1.0);
    widget.onChanged(kmh / 3.6);
  }

  void _hold(int way) {
    _let();
    _held = Timer.periodic(const Duration(milliseconds: 110), (_) => _change(way));
  }

  void _let() {
    _held?.cancel();
    _held = null;
  }

  @override
  void dispose() {
    _let();
    super.dispose();
  }

  // With a word for who can't see it. A tooltip would take the long press.
  Widget _button(IconData icon, String word, int way) => GestureDetector(
    onLongPressStart: (_) => _hold(way),
    onLongPressEnd: (_) => _let(),
    onLongPressCancel: _let,
    child: IconButton(
      icon: Icon(icon, semanticLabel: word),
      iconSize: 26,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      color: HoldfastColors.of(context).onField,
      onPressed: () => _change(way),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final on = HoldfastColors.of(context).onField;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.4,
      child: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: LayoutBuilder(
          builder: (context, room) {
            final road = Text(
              '${widget.ahead ? 'Later: ' : ''}${widget.road}${widget.limit == null ? '' : ', limit ${widget.limit!.number}'}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: on, fontSize: 16, height: 1.2, fontWeight: FontWeight.w600),
            );
            final speed = [
              _button(Icons.remove_rounded, 'Slower', -1),
              Text(
                formatSpeed(widget.metersPerSecond, miles: widget.miles),
                style: TextStyle(
                  color: on,
                  fontFamily: AppTheme.displayFamily,
                  fontSize: 24,
                  height: 1,
                  fontWeight: FontWeight.w600,
                ),
              ),
              _button(Icons.add_rounded, 'Faster', 1),
            ];
            // With large letters the name of the road needs a line of its own.
            if (room.maxWidth < MediaQuery.textScalerOf(context).scale(290)) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [road, Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: speed)],
              );
            }
            return Row(children: [Expanded(child: road), ...speed]);
          },
        ),
      ),
    );
  }
}

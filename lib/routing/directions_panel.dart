import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../deck/answer_deck.dart';
import '../terrain/climb_note.dart';
import '../coach/coach_target.dart';
import '../deck/outlook_dial.dart';
import '../deck/time_dial.dart';
import '../hazards/hazard.dart';
import '../map/map_palette.dart';
import '../navigation/closing.dart';
import '../navigation/closing_view.dart';
import '../navigation/drive_view.dart' show formatClock, trafficLayer;
import '../navigation/route_track.dart' show RouteTrack;
import '../outlook/outlook.dart';
import '../outlook/outlook_text.dart';
import '../parking/parking_choice.dart';
import '../pois/opening_hours.dart' show openingTime;
import '../pois/poi.dart' show distanceMeters, formatDistance;
import 'directions.dart';
import 'old_map.dart';
import 'road_kinds.dart';
import 'route_answer.dart';
import 'router.dart';
import 'stop_list.dart';

/// The arrow for a step, as on a road sign.
IconData turnIcon(Turn turn, LegKind kind) {
  if (kind == LegKind.rail && turn != Turn.arrive) return Icons.train_rounded;
  return switch (turn) {
    Turn.start => Icons.navigation_rounded,
    Turn.straight => Icons.straight_rounded,
    Turn.slightLeft => Icons.turn_slight_left_rounded,
    Turn.left => Icons.turn_left_rounded,
    Turn.sharpLeft => Icons.turn_sharp_left_rounded,
    Turn.slightRight => Icons.turn_slight_right_rounded,
    Turn.right => Icons.turn_right_rounded,
    Turn.sharpRight => Icons.turn_sharp_right_rounded,
    Turn.uTurn => Icons.u_turn_left_rounded,
    Turn.arrive => Icons.flag_rounded,
  };
}

/// The panel while a route is shown, before setting off: whether you can
/// still get there ahead of what is coming, how, from where, and **Go**.
///
/// The dial is when you set out. Its rim turns red where it is too late.
/// The step list opens in place of the choices, so the panel never grows
/// over the route; Go starts turn-by-turn guidance, which reads the steps
/// out one at a time instead.
class DirectionsPanel extends StatefulWidget {
  const DirectionsPanel({
    super.key,
    required this.directions,
    required this.onStepTap,
    this.onPark,
    this.oldMap,
    this.onUpdateMap,
    this.onGo,
    this.onPreview,
    this.hazards = const [],
    this.outlook,
    this.place,
    this.here,
    this.canSwap = true,
    this.dial = 0,
    this.onDial,
    this.note,
    this.onAddStop,
    this.track,
    this.onShareSpeed,
    this.closings,
  });

  /// The route's road with the traffic on it, where that is known.
  final RouteTrack? track;

  /// Knows whether the place will be open, and asks before setting off when it
  /// won't be.
  final ClosingWatch? closings;

  /// Asks whether to share how fast the road is; null once that is answered.
  final VoidCallback? onShareSpeed;

  /// More about where it goes, under the answer.
  final Widget? note;

  final Directions directions;

  /// Looks for somewhere to call at on the way.
  final VoidCallback? onAddStop;

  /// Ends the drive at that parking, or with null at the door. Without it the
  /// directions do, and the map stays where it is.
  final ValueChanged<ParkingOption?>? onPark;

  /// What the map is too old to know, which is not the same as none.
  final OldMap? oldMap;

  /// Shows the maps on this device, to update them.
  final VoidCallback? onUpdateMap;

  /// Moves the map to a step.
  final ValueChanged<RouteStep> onStepTap;

  /// Starts live guidance from the device's position.
  final VoidCallback? onGo;

  /// Plays the trip back along the route.
  final VoidCallback? onPreview;

  /// What the trip has to stay ahead of.
  final List<Hazard> hazards;

  /// Where you stand, at [place], for the dial; without them there is none.
  final Outlook? outlook;
  final LatLng? place;

  /// Where the device is, as far as is known: Go needs you to be at the start.
  final LatLng? here;

  /// Whether the start and the destination can be swapped. Not in a drill,
  /// which is about the way there.
  final bool canSwap;
  final double dial;
  final ValueChanged<double>? onDial;

  static IconData iconFor(TravelMode mode) => switch (mode) {
    TravelMode.walk => Icons.directions_walk_rounded,
    TravelMode.bike => Icons.directions_bike_rounded,
    TravelMode.car => Icons.directions_car_rounded,
    TravelMode.train => Icons.train_rounded,
  };

  @override
  State<DirectionsPanel> createState() => _DirectionsPanelState();
}

class _DirectionsPanelState extends State<DirectionsPanel> {
  bool _steps = false, _stops = false;

  /// The quickest order still ends where the trip does.
  bool _keepLast = true;

  /// When to leave by, worked out once per route, set of hazards and
  /// minute: dragging the dial only reads it.
  LeaveBy _leave = LeaveBy.never;
  Object? _leaveKey;

  LeaveBy _leaveBy(RoutePlan plan, DateTime now) {
    final key = (plan, Object.hashAll([...widget.hazards, ...?widget.track?.traffic]), now.millisecondsSinceEpoch ~/ 60000);
    if (key != _leaveKey) {
      _leaveKey = key;
      _leave = leaveByFor(plan, widget.hazards, now: now, track: widget.track);
    }
    return _leave;
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.directions;
    final plan = d.plan;
    final now = widget.outlook?.now ?? DateTime.now();
    final start = now.add(dialTime(widget.dial));
    final leave = plan == null ? LeaveBy.never : _leaveBy(plan, now);
    final says = plan == null
        ? Statement(
            d.busy ? 'Finding a way to ${d.destinationLabel}' : 'No route to ${d.destinationLabel}',
            d.error ?? '',
            // Nothing to say about the way: the colour stays the answer to
            // where you stand.
            widget.outlook?.stateAt(start) ?? OutlookState.clear,
          )
        : describeRoute(
            plan,
            d.destinationLabel,
            leave,
            now: now,
            start: start,
            clock: (t) => formatClock(context, t),
            setBack: switch ((plan.points.lastOrNull, d.destination)) {
              (final end?, final to?) => distanceMeters(end.latitude, end.longitude, to.latitude, to.longitude),
              _ => 0,
            },
            traffic: widget.track?.traffic ?? const [],
          );
    final closings = widget.closings;
    if (closings?.question case final question? when plan != null && !question.underWay) {
      final asks = closingStatement(context, question);
      return AnswerDeck(
        state: asks.state,
        asks: 'closed',
        children: [
          DeckSentence(asks.headline, detail: asks.detail, small: true),
          ClosingAnswers(watch: closings!, question: question),
        ],
      );
    }
    final closed = plan == null ? null : closings?.on(plan, start: start);
    final outlook = widget.outlook, place = widget.place;
    final tooLate = leave.tooLate(start), atStart = d.startsAt(widget.here);
    final sentence = CoachTarget(
      d.busy ? 'route.busy' : 'route',
      child: DeckSentence(says.headline, detail: says.detail, small: true),
    );
    // Busy or not, the panel keeps its height: a list that jumps away from
    // under your finger is hard to put in order.
    if (_stops && d.places.length > 1) {
      return AnswerDeck(
        state: says.state,
        children: [
          sentence,
          SizedBox(
            height: 20,
            child: d.busy
                ? const Center(
                    child: LinearProgressIndicator(minHeight: 6, borderRadius: BorderRadius.all(Radius.circular(3))),
                  )
                : null,
          ),
          StopList(
            points: d.points,
            live: d.fromMyLocation,
            saved: d.saved,
            onPoints: d.setPoints,
            keepLast: _keepLast,
            onKeepLast: d.parkedAt != null ? null : (keep) => setState(() => _keepLast = keep),
          ),
          // Last in the panel, where they stay in sight below a long list.
          DeckActions([
            DeckButton(
              icon: Icons.add_location_alt_rounded,
              tooltip: 'Add a stop',
              onPressed: d.busy || d.isFull ? null : widget.onAddStop,
            ),
            if (d.parkedAt == null)
              DeckButton(
                label: 'Best order',
                tooltip: 'Find the quickest order',
                // Between two places there is only one that ends at the last.
                onPressed: d.busy ? null : () => d.findQuickestOrder(keepLast: _keepLast && d.places.length > 2),
              ),
            DeckButton(label: 'Done', main: true, onPressed: () => setState(() => _stops = false)),
          ]),
        ],
      );
    }
    return AnswerDeck(
      state: says.state,
      dial: outlook == null || place == null
          ? null
          : (field) => OutlookDial(
              outlook: outlook,
              place: place,
              value: widget.dial,
              onChanged: widget.onDial,
              field: field,
              segments: plan == null ? null : _rim(says.state, leave, now),
              label: 'Time to leave',
            ),
      children: [
        sentence,
        if (d.busy)
          const Padding(
            padding: EdgeInsets.only(top: 14),
            child: LinearProgressIndicator(minHeight: 6, borderRadius: BorderRadius.all(Radius.circular(3))),
          ),
        if (d.stops.isNotEmpty)
          DeckNote(
            icon: Icons.route_rounded,
            text: d.stops.length == 1 ? 'By way of ${d.stops.single.label}' : '${d.stops.length} stops on the way',
            action: 'Change',
            onAction: () => setState(() {
              _stops = true;
              _steps = false;
            }),
          )
        else if (widget.onAddStop != null && (plan != null || d.error != null))
          DeckNote(
            icon: Icons.add_location_alt_rounded,
            text: 'Somewhere else on the way?',
            action: 'Add a stop',
            onAction: widget.onAddStop,
          ),
        if (d.why case final why?) DeckNote(icon: Icons.wifi_off_rounded, text: why),
        if (d.notice case final notice?) DeckNote(icon: Icons.location_off_outlined, text: notice),
        if (widget.note case final note?)
          note
        else if (plan?.crossesBorder ?? false)
          const DeckNote(icon: Icons.flag_rounded, text: 'This route crosses a border. Check that you can.'),
        if (!_steps) ..._roadNotes(d, plan),
        if (closed != null)
          DeckNote(
            icon: Icons.schedule_rounded,
            text: switch (closed.opens) {
              final opens? =>
                '${closed.title} when you arrive. It opens '
                    '${openingTime(opens, now: now, clock: (t) => formatClock(context, t))}.',
              null => '${closed.title} when you arrive.',
            },
          ),
        // Go is no longer what to do, so something else has to be.
        if (tooLate && !leave.tooLate(now))
          DeckNote(
            icon: Icons.schedule_rounded,
            text: 'Leaving now still gets you there.',
            action: 'Leave now',
            onAction: widget.onDial == null ? null : () => widget.onDial!(0),
          )
        else if (tooLate && (plan!.mode == TravelMode.walk || plan.mode == TravelMode.bike))
          DeckNote(
            icon: DirectionsPanel.iconFor(TravelMode.car),
            text: 'A car may still make it.',
            action: 'Try by car',
            onAction: () => d.setMode(TravelMode.car),
          ),
        if (plan != null && (plan.mode == TravelMode.walk || plan.mode == TravelMode.bike))
          ClimbNote(plan: plan),
        // Before anything else about the drive: it changes where it goes.
        if (!_steps && (plan != null || d.parkedAt != null) && d.parking.isNotEmpty)
          ParkingStrip(directions: d, onPick: widget.onPark ?? d.park),
        if (!_steps && plan != null && d.mode == TravelMode.car)
          if (widget.oldMap?.says(parking: d.parking.isEmpty) case final says?)
            OldMapNote(says, onUpdate: widget.oldMap!.newer == NewerMap.waiting ? widget.onUpdateMap : null),
        if (_steps && plan != null)
          _StepList(plan: plan, onTap: widget.onStepTap)
        else ...[
          const SizedBox(height: 10),
          Row(
            children: [
              for (final mode in TravelMode.values)
                Expanded(
                  child: DeckChoice(
                    icon: DirectionsPanel.iconFor(mode),
                    label: mode.label,
                    selected: d.mode == mode,
                    onTap: () => d.setMode(mode),
                  ),
                ),
            ],
          ),
          Row(
            children: [
              // Live guidance follows the device, so it needs the route to
              // start where the device is: say so where you'd look.
              Expanded(
                child: switch (d.start) {
                  final start? => DeckNote(
                    icon: Icons.trip_origin_rounded,
                    text: 'From ${start.label}',
                    // While you are in the trip yourself, that is moved instead.
                    action: d.goesHome ? null : 'Use my location',
                    onAction: d.goesHome ? null : () => d.useMyLocation(true),
                  ),
                  null => DeckNote(
                    icon: d.fromMyLocation ? Icons.my_location_rounded : Icons.center_focus_strong_rounded,
                    text: d.fromMyLocation ? 'From my location' : 'From the map centre',
                    action: d.fromMyLocation ? 'Use map centre' : 'Use my location',
                    onAction: () => d.useMyLocation(!d.fromMyLocation),
                  ),
                },
              ),
              if (widget.canSwap && d.origin != null) ...[
                const SizedBox(width: 10),
                DeckButton(
                  icon: Icons.swap_vert_rounded,
                  tooltip: d.swapsBack ? 'Swap them back' : 'Swap start and destination',
                  onPressed: d.busy ? null : d.swapEnds,
                ),
              ],
            ],
          ),
          // Last, as it is not about this trip.
          if (plan?.mode == TravelMode.car && widget.onShareSpeed != null)
            DeckNote(
              icon: Icons.speed_rounded,
              text: 'Warn others of slow roads as you drive?',
              action: 'See how',
              onAction: widget.onShareSpeed,
            ),
        ],
        DeckActions([
          DeckButton(icon: Icons.close_rounded, tooltip: 'Close directions', onPressed: d.close),
          if (plan != null) ...[
            DeckButton(
              label: _steps ? 'Hide' : 'Steps',
              tooltip: _steps ? 'Hide steps' : 'Every turn on the way',
              onPressed: () => setState(() {
                _steps = !_steps;
                _stops = false;
              }),
            ),
            if (widget.onPreview != null)
              DeckButton(
                label: 'Preview',
                // From anywhere else it is this that works.
                main: !atStart,
                tooltip: 'Play the trip along the route, faster than real time',
                onPressed: widget.onPreview,
              ),
            DeckButton(
              label: tooLate ? 'Go anyway' : 'Go',
              icon: tooLate ? null : Icons.navigation_rounded,
              main: !tooLate && atStart,
              tooltip: atStart
                  ? 'Start turn-by-turn guidance'
                  : d.start == null
                  ? 'Start from My location to go live'
                  : 'Works once you are at the start',
              onPressed: atStart ? widget.onGo : () => _sayWhyNot(context),
            ),
          ],
        ]),
      ],
    );
  }

  /// Go was pressed for a trip that starts somewhere else.
  void _sayWhyNot(BuildContext context) {
    final here = widget.here, from = widget.directions.origin;
    final away = here == null || from == null ? null : const Distance().distance(here, from);
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          away == null
              ? 'Go guides you from where you are, and this trip starts somewhere else.'
              : 'Go guides you from where you are. This trip starts ${formatDistance(away)} away.',
        ),
        duration: const Duration(seconds: 8),
        persist: false,
        action: widget.onPreview == null ? null : SnackBarAction(label: 'Preview', onPressed: widget.onPreview!),
      ),
    );
  }

  /// What is on the way that somebody might rather not take, and the word to
  /// go without it.
  static Iterable<Widget> _roadNotes(Directions d, RoutePlan? plan) sync* {
    IconData icon(RoadKind kind) => switch (kind) {
      RoadKind.toll => Icons.toll_rounded,
      RoadKind.highway => Icons.add_road_rounded,
      RoadKind.ferry => Icons.directions_boat_rounded,
    };
    final off = d.without, on = plan?.kinds ?? const <RoadKind>{};
    for (final kind in RoadKind.values) {
      final undo = d.offOnThisTrip.contains(kind);
      if (off.contains(kind) && on.contains(kind)) {
        yield DeckNote(
          icon: icon(kind),
          text: 'There is no good way around ${kind.the}.',
          action: undo ? 'All right' : null,
          onAction: undo ? () => d.keepOff(kind, false) : null,
        );
      } else if (undo) {
        yield DeckNote(
          icon: icon(kind),
          text: 'Without ${kind.label.toLowerCase()} on this trip.',
          action: 'Undo',
          onAction: () => d.keepOff(kind, false),
        );
      } else if (on.contains(kind) && kind != RoadKind.highway) {
        yield DeckNote(
          icon: icon(kind),
          // Some only sail in summer, or not at night, and the map can't tell.
          text: 'This way takes ${kind.one}.${kind == RoadKind.ferry ? ' Check that it runs.' : ''}',
          action: 'Go without',
          onAction: () => d.keepOff(kind, true),
        );
      }
    }
  }

  /// When it is safe to set out, along the rim. With no hour to leave by,
  /// one time is as good as another: the whole rim is the panel's colour.
  static List<DialSegment> _rim(OutlookState state, LeaveBy leave, DateTime now) {
    final by = leave.at;
    if (by == null) {
      return [
        DialSegment(0, 1, switch (state) {
          OutlookState.now => DialTone.now,
          OutlookState.soon => DialTone.soon,
          OutlookState.clear => DialTone.clear,
        }),
      ];
    }
    final turn = by.isAfter(now) ? dialTurn(by.difference(now)) : 0.0;
    return [DialSegment(turn, 1, DialTone.now), DialSegment(0, turn, DialTone.soon)];
  }
}

/// Every turn, in order; tapping one shows it on the map.
class _StepList extends StatelessWidget {
  const _StepList({required this.plan, required this.onTap});
  final RoutePlan plan;
  final ValueChanged<RouteStep> onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.27),
      child: ListView(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        children: [
          for (final leg in plan.legs)
            for (final step in leg.steps)
              DeckRow(
                icon: turnIcon(step.turn, leg.kind),
                title: step.instruction,
                figure: step.meters > 0 ? formatDistance(step.meters) : null,
                onTap: () => onTap(step),
              ),
        ],
      ),
    ),
  );
}

/// The route on the map: one line per leg (walking legs dotted, the train
/// leg thicker), where it is slow, and start and destination markers.
List<Widget> routeLayers(
  RoutePlan plan,
  MapPalette map, {
  RouteTrack? track,
}) {
  return [
    PolylineLayer(
      polylines: [
        for (final leg in plan.legs)
          Polyline(
            points: leg.points,
            strokeWidth: leg.kind == LegKind.rail ? 7 : 6,
            color: map.route,
            borderStrokeWidth: 2.5,
            borderColor: map.routeCasing,
            pattern: leg.kind == LegKind.walk && plan.mode == TravelMode.train
                ? StrokePattern.dotted(spacingFactor: 1.6)
                : const StrokePattern.solid(),
          ),
      ],
    ),
    if (track != null && track.traffic.isNotEmpty) trafficLayer(track, map, width: 6),
    MarkerLayer(
      markers: [
        _endpoint(plan.legs.first.points.first, Icons.trip_origin_rounded, map.route, map.routeCasing),
        for (final (i, stop) in plan.stops.indexed) _stop(plan.placeOf(stop), i + 1, map.route, map.routeCasing),
        _endpoint(plan.legs.last.points.last, Icons.flag_rounded, map.route, map.routeCasing),
      ],
    ),
  ];
}

/// A stop on the way, under the number it has in the list.
Marker _stop(LatLng at, int number, Color color, Color background) => Marker(
  point: at,
  width: 30,
  height: 30,
  child: DecoratedBox(
    decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: background, width: 3)),
    child: Center(
      child: Text(
        '$number',
        textScaler: TextScaler.noScaling,
        style: TextStyle(color: background, fontSize: 15, height: 1, fontWeight: FontWeight.w700),
      ),
    ),
  ),
);

Marker _endpoint(LatLng at, IconData icon, Color color, Color background) => Marker(
  point: at,
  width: 32,
  height: 32,
  child: DecoratedBox(
    decoration: BoxDecoration(color: background, shape: BoxShape.circle),
    child: Icon(icon, color: color, size: 24),
  ),
);

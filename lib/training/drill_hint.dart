import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../coach/coach_overlay.dart';
import '../coach/coach_step.dart';
import '../coach/coach_target.dart';
import 'scenario.dart';
import 'training_controller.dart';

/// "Show me", during a drill: points at the next thing to touch for the
/// current task, and moves on as you do it. It never does it for you.
class DrillHint extends StatefulWidget {
  const DrillHint({super.key, required this.objective, required this.controller, required this.navigator});

  final Objective objective;
  final TrainingController controller;

  /// The map's own, to tell whether a page is open over it.
  final GlobalKey<NavigatorState> navigator;

  @override
  State<DrillHint> createState() => _DrillHintState();
}

class _DrillHintState extends State<DrillHint> {
  Timer? _timer;
  ({CoachSpot? spot, CoachStep step})? _now;

  /// Scrolled to once. After that, scrolling away is your own choice.
  final _brought = <String>{};

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) => _look());
  }

  @override
  void didUpdateWidget(DrillHint old) {
    super.didUpdateWidget(old);
    if (old.objective != widget.objective) {
      _brought.clear();
      _now = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _look() {
    if (!mounted) return;
    final next = _next();
    if (next.spot != _now?.spot || next.step.says != _now?.step.says) setState(() => _now = next);
  }

  /// The furthest step that can be done from here: whatever has been opened
  /// so far decides that, whichever way you got there.
  ({CoachSpot? spot, CoachStep step}) _next() {
    final steps = widget.objective.steps;
    String target(CoachStep step) => widget.controller.resolve(step.target);
    for (final step in steps.reversed) {
      if (step.unless case final other? when findCoachSpot(other) != null) continue;
      final id = target(step);
      if (findCoachSpot(id) case final spot?) return (spot: spot, step: step);
      if (!_brought.contains(id) && bringCoachSpot(id)) _brought.add(id);
    }
    // Nothing for this task is on the screen: say how to get back to it.
    for (final (id, says) in [
      ('unfold', '$tapWord here to open the panel again.'),
      ('place.cancel', '$tapWord Cancel to get back to the map.'),
      ('back', 'Go back to the map first.'),
    ]) {
      if (findCoachSpot(id) case final spot?) return (spot: spot, step: CoachStep(id, says));
    }
    if (widget.navigator.currentState?.canPop() ?? false) {
      return (
        spot: null,
        step: const CoachStep('', 'Close this page first, to get back to the map.', act: CoachAct.look),
      );
    }
    final first = steps.first;
    if (first.target.startsWith('hazard.')) {
      final there = widget.controller.isOnMap(first.target);
      return (
        spot: null,
        step: CoachStep(
          '',
          there
              ? 'The report is off the screen. Drag the map, or zoom out, until you see it.'
              : 'That report hasn\'t come in yet. Give it a few seconds.',
          act: CoachAct.look,
        ),
      );
    }
    if (first.target == 'sample') {
      return (
        spot: null,
        step: const CoachStep(
          '',
          'The readings come in during the drill. If they are in already, zoom in to see them.',
          act: CoachAct.look,
        ),
      );
    }
    return (spot: null, step: CoachStep('', first.says, act: CoachAct.look));
  }

  @override
  Widget build(BuildContext context) {
    final now = _now;
    return now == null ? const SizedBox.shrink() : CoachOverlay(says: now.step.says, spot: now.spot, act: now.step.act);
  }
}

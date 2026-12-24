import 'dart:async';

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../coach/coach_overlay.dart';
import '../coach/coach_step.dart';
import '../coach/coach_target.dart';
import '../deck/answer_deck.dart';
import '../hazards/hazard.dart';
import '../outlook/outlook.dart';
import '../platform/pointer.dart';
import '../settings/app_settings.dart';
import '../theme/holdfast_colors.dart';
import '../theme/motion.dart';
import 'drill_look.dart';
import 'drill_map.dart';
import 'scenario.dart';
import 'training_controller.dart';

/// The tasks a demo of [scenario] shows: one of each kind, leaving out the
/// kinds in [seen] unless that would leave nothing.
List<Objective> demoTasks(Scenario scenario, {Set<String> seen = const {}}) {
  final kinds = <TaskKind>{};
  final all = [
    for (final o in scenario.objectives)
      if (kinds.add(o.kind)) o,
  ];
  final fresh = [
    for (final o in all)
      if (!seen.contains(o.kind.name)) o,
  ];
  return fresh.isEmpty ? all : fresh;
}

/// Plays a drill's tasks on the real map while you watch: a finger touches
/// the real buttons, and a few words say what each is for. It has a sandbox
/// of its own, so nothing it does is real, timed or scored.
class DrillDemo extends StatefulWidget {
  const DrillDemo({
    super.key,
    required this.scenario,
    required this.tasks,
    required this.center,
    required this.closestZoom,
    required this.onStart,
    required this.onClose,
  });

  final Scenario scenario;
  final List<Objective> tasks;
  final LatLng center;
  final double closestZoom;

  /// To the drill itself.
  final VoidCallback onStart;

  /// Back to the briefing.
  final VoidCallback onClose;

  @override
  State<DrillDemo> createState() => _DrillDemoState();
}

/// Waits for what [step] points at, marked [id], to be on the screen. Null
/// when it isn't coming, isn't needed, or the demo is [gone].
@visibleForTesting
Future<CoachSpot?> findStep(CoachStep step, String id, {required bool Function() gone}) async {
  const look = Duration(milliseconds: 100);
  // One of the two will come: the border's question, say, or a place on
  // this side of it.
  final either = step.optional && step.unless != null;
  // Long enough for a sheet to slide in, a route to be worked out, and the
  // big warning at the start to have gone by.
  final patience = Duration(milliseconds: step.optional && !either ? 900 : 9000);
  var otherFor = Duration.zero;
  var brought = false;
  for (var waited = Duration.zero; waited <= patience; waited += look) {
    if (step.unless case final other? when onCoachPage(other)) {
      // A list can show it for a moment, until it is known to be across the
      // border and left out.
      if (!either || otherFor >= const Duration(milliseconds: 700)) return null;
      otherFor += look;
    } else {
      otherFor = Duration.zero;
      if (findCoachSpot(id) case final spot?) return spot;
      if (!brought && waited > const Duration(milliseconds: 500)) brought = bringCoachSpot(id);
    }
    await Future<void>.delayed(look);
    if (gone()) return null;
  }
  return null;
}

class _DrillDemoState extends State<DrillDemo> {
  late final AppSettings _settings = context.read<AppSettings>();

  // The demo presses real switches, and these two are real preferences: they
  // go back to how they were.
  late final Set<HazardCategory> _filterBefore = _settings.hazardCategories;
  late final NuclearView _ringsBefore = _settings.nuclearView;

  late TrainingController _controller;
  late GlobalKey<NavigatorState> _navigator;

  /// Goes up when the demo starts over, so that what was still waiting for
  /// its turn gives up.
  int _run = 0;

  int _task = 0;
  CoachStep? _step;
  CoachSpot? _spot;
  bool _pressed = false, _paused = false, _over = false;
  Completer<void>? _pause;
  Timer? _reading;

  @override
  void initState() {
    super.initState();
    _filterBefore;
    _ringsBefore;
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_play()));
  }

  void _load() {
    _controller = TrainingController(
      scenario: widget.scenario,
      center: widget.center,
      playerId: _settings.deviceId,
      demo: true,
    );
    _navigator = GlobalKey<NavigatorState>();
    unawaited(_controller.start());
  }

  @override
  void dispose() {
    _run++;
    _reading?.cancel();
    _controller.dispose();
    final settings = _settings, filter = _filterBefore, rings = _ringsBefore;
    // Not while the tree is being torn down: it tells its listeners.
    WidgetsBinding.instance.addPostFrameCallback((_) => _putBack(settings, filter, rings));
    super.dispose();
  }

  static void _putBack(AppSettings settings, Set<HazardCategory> filter, NuclearView rings) {
    settings
      ..hazardCategories = filter
      ..nuclearView = rings;
  }

  /// Turned by the reader, not by a clock: with animations off, or with a
  /// screen reader that has to finish first.
  bool get _byHand => !Motion.enabledNow(context) || MediaQuery.accessibleNavigationOf(context);

  Future<void> _play() async {
    final run = ++_run;
    bool gone() => !mounted || run != _run;
    for (var i = 0; i < widget.tasks.length; i++) {
      final task = widget.tasks[i];
      setState(() {
        _task = i;
        _step = null;
        _spot = null;
      });
      for (final step in task.steps) {
        await _show(step, gone);
        if (gone()) return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (gone()) return;
      _settings.markTaskShown(task.kind.name);
      setState(() {
        _step = null;
        _spot = null;
      });
      await _backToMap(gone);
      if (gone()) return;
      _putBack(_settings, _filterBefore, _ringsBefore);
      // The map may have moved off the reports: a new one is where the drill
      // will start as well.
      if (i + 1 < widget.tasks.length) {
        final first = widget.tasks[i + 1].steps.first.target;
        if (first.startsWith('hazard.') && findCoachSpot(_controller.resolve(first)) == null) {
          setState(() => _navigator = GlobalKey<NavigatorState>());
        }
      }
    }
    setState(() => _over = true);
  }

  Future<void> _touch(CoachAct act, Offset at) => switch (act) {
    // Held until Flutter calls it a long press, or let go at once.
    CoachAct.press when !isDesktop => coachTouch(context, at, hold: const Duration(milliseconds: 750)),
    CoachAct.press => coachTouch(context, at, secondary: true),
    CoachAct.drag => coachTouch(context, at, hold: const Duration(milliseconds: 900), by: const Offset(-96, 70)),
    _ => coachTouch(context, at),
  };

  Future<void> _show(CoachStep step, bool Function() gone) async {
    final id = _controller.resolve(step.target);
    final spot = await findStep(step, id, gone: gone);
    if (gone()) return;
    // Nothing to point at: the next step may still make sense, this one won't.
    if (spot == null) return;
    // Let whatever is sliding in come to rest.
    for (var before = spot.rect; ; before = spot.rect) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (gone()) return;
      if (spot.rect == before) break;
    }
    setState(() {
      _step = step;
      _spot = spot;
    });
    await _read(step.says);
    if (gone() || step.act == CoachAct.look) return;

    // It may have moved, or done itself, while that was being read.
    final at = findCoachSpot(id)?.rect?.center;
    if (at == null) return;
    setState(() => _pressed = true);
    await Future<void>.delayed(const Duration(milliseconds: 160));
    if (gone()) return;
    await _touch(step.act, at);
    if (gone()) return;
    // Its words are done with; what comes next may take a moment to show up.
    setState(() {
      _pressed = false;
      _step = null;
      _spot = null;
    });
    await Future<void>.delayed(const Duration(milliseconds: 450));
  }

  /// Until it has had time to be read, or Next is pressed.
  Future<void> _read(String says) {
    final done = _pause = Completer<void>();
    if (!_byHand && !_paused) _reading = Timer(readingTime(says), _next);
    return done.future;
  }

  void _next() {
    _reading?.cancel();
    if (_pause case final pause? when !pause.isCompleted) pause.complete();
  }

  void _togglePause() {
    setState(() => _paused = !_paused);
    _reading?.cancel();
    if (!_paused && _step != null) _reading = Timer(readingTime(_step!.says) ~/ 2, _next);
  }

  /// Closes what the last task opened, the way Back does.
  Future<void> _backToMap(bool Function() gone) async {
    for (var i = 0; i < 8; i++) {
      if (!(await _navigator.currentState?.maybePop() ?? false) || gone()) return;
      await Future<void>.delayed(const Duration(milliseconds: 280));
      if (gone()) return;
    }
  }

  void _again() {
    _reading?.cancel();
    final old = _controller;
    setState(() {
      _over = false;
      _paused = false;
      _load();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      old.dispose();
      if (mounted) unawaited(_play());
    });
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final wide = isWideLayout(context);
    final step = _step;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) widget.onClose();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            // To a screen reader the map is out of reach: it hears the words.
            ExcludeSemantics(
              child: ExcludeFocus(
                child: DrillMap(
                  key: ObjectKey(_navigator),
                  controller: _controller,
                  navigator: _navigator,
                  center: widget.center,
                  closestZoom: widget.closestZoom,
                ),
              ),
            ),
            const Positioned.fill(child: CoachBarrier()),
            if (!_over)
              Positioned.fill(
                child: MediaQuery(
                  data: media.copyWith(
                    padding: media.padding.copyWith(top: media.padding.top + drillBarTop + DrillBar.height),
                  ),
                  child: CoachOverlay(
                    says: step?.says,
                    spot: _spot,
                    act: step?.act ?? CoachAct.look,
                    pressed: _pressed,
                    dim: true,
                  ),
                ),
              ),
            if (_over) ...[
              // Dark enough that the panel underneath doesn't look like part of
              // this one.
              const Positioned.fill(child: ColoredBox(color: Color(0xD9000000))),
              Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: EdgeInsets.only(bottom: wide ? 24 : 0),
                  child: SizedBox(
                    width: wide ? deckWideWidth + 60 : null,
                    child: AnswerDeck(
                      state: OutlookState.clear,
                      footer: DeckActions([
                        DeckButton(label: 'Watch again', icon: Icons.replay_rounded, onPressed: _again),
                        DeckButton(
                          label: 'Start',
                          icon: Icons.play_arrow_rounded,
                          main: true,
                          onPressed: widget.onStart,
                        ),
                      ]),
                      children: const [
                        DeckSentence(
                          'Your turn',
                          detail: 'If you get stuck in the drill, press Show me beside the task.',
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ] else
              Positioned(
                top: media.padding.top + drillBarTop,
                left: wide ? 16 : 14,
                right: wide ? null : 14,
                child: SizedBox(
                  width: wide ? deckWideWidth : null,
                  child: _DemoBar(
                    title: widget.tasks[_task].kind.label,
                    at: _task + 1,
                    of: widget.tasks.length,
                    paused: _paused,
                    onPause: _byHand ? null : _togglePause,
                    onNext: _next,
                    onClose: widget.onClose,
                  ),
                ),
              ),
            const Positioned.fill(child: HazardTape()),
          ],
        ),
      ),
    );
  }
}

/// Where the demo is, and the way to hold it, hurry it or leave it.
class _DemoBar extends StatelessWidget {
  const _DemoBar({
    required this.title,
    required this.at,
    required this.of,
    required this.paused,
    required this.onPause,
    required this.onNext,
    required this.onClose,
  });

  final String title;
  final int at, of;
  final bool paused;
  final VoidCallback? onPause;
  final VoidCallback onNext, onClose;

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    final ink = colors.onChrome;
    return Material(
      color: colors.chrome,
      elevation: 4,
      borderRadius: BorderRadius.circular(20),
      child: SizedBox(
        height: DrillBar.height,
        child: Row(
          children: [
            const SizedBox(width: 16),
            Expanded(
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.2,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: ink, fontSize: 15, height: 1.15, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      'Demo, $at of $of. Just watch.',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: ink.withValues(alpha: 0.8), fontSize: 13, height: 1.2),
                    ),
                  ],
                ),
              ),
            ),
            if (onPause case final onPause?)
              IconButton(
                tooltip: paused ? 'Play' : 'Pause',
                onPressed: onPause,
                icon: Icon(paused ? Icons.play_arrow_rounded : Icons.pause_rounded, color: ink),
              ),
            IconButton(
              tooltip: 'Next',
              onPressed: onNext,
              icon: Icon(Icons.skip_next_rounded, color: ink),
            ),
            IconButton(
              tooltip: 'Close the demo',
              onPressed: onClose,
              icon: Icon(Icons.close_rounded, color: ink),
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}

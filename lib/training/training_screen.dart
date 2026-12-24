import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../deck/answer_deck.dart';
import '../hazards/hazard.dart';
import '../hazards/hazard_repository.dart';
import '../location/locator.dart';
import '../outlook/outlook.dart';
import '../regions/region.dart';
import '../regions/region_store.dart';
import '../settings/app_settings.dart';
import '../theme/app_theme.dart';
import '../theme/holdfast_colors.dart';
import '../theme/motion.dart';
import 'blast_lab.dart';
import 'drill_demo.dart';
import 'drill_hint.dart';
import 'drill_look.dart';
import 'drill_map.dart';
import 'scenario.dart';
import 'scenarios.dart';
import 'training_controller.dart';

/// Asks before throwing away what somebody earned. True to go ahead.
Future<bool> _confirmReset(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ),
    ) ??
    false;

/// Where a drill on [region] is set: around you, so that what happens in it
/// happens to you, or in the middle of the map when you aren't on it.
LatLng drillCenter(Region region, LatLng? you) =>
    you != null && region.contains(you.latitude, you.longitude) ? you : region.center;

/// The training hub: every scenario, the player's best stars, and a start
/// button. Practice before you need it.
class TrainingScreen extends StatelessWidget {
  const TrainingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final regions = context.watch<RegionStore>();
    final theme = Theme.of(context);
    final stars = settings.trainingStars;
    final finished = stars.values.where((s) => s > 0).length;
    final region = regions.activeRegion;

    return Scaffold(
      appBar: AppBar(title: const Text('Training')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            children: [
              Text('Practise before you need it', style: theme.textTheme.headlineMedium),
              const SizedBox(height: 8),
              Text(
                'Each drill plays out around you on your own map, with pretend reports from pretend neighbours. '
                'Nothing you do in one is real, and nothing is sent anywhere.',
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: 16),
              StepBar(done: finished, total: scenarios.length, color: theme.colorScheme.primary, height: 9),
              const SizedBox(height: 8),
              Text(
                '$finished of ${scenarios.length} done. Finishing them all earns "Trained responder" '
                'and gives your reports a small head start.',
                style: theme.textTheme.bodyMedium,
              ),
              if (region == null)
                const Card(
                  margin: EdgeInsets.only(top: 16),
                  child: ListTile(
                    leading: Icon(Icons.map_outlined),
                    title: Text('Download a map first'),
                    subtitle: Text('Drills are set on your own map.'),
                  ),
                ),
              const SizedBox(height: 16),
              Card(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: Icon(Icons.brightness_7_rounded, color: theme.colorScheme.primary),
                  title: const Text('Would you survive a nuclear bomb?'),
                  subtitle: const Text('Pick a bomb and where it goes off, and see your chances.'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => openBlastLab(context),
                ),
              ),
              const SizedBox(height: 12),
              for (final scenario in scenarios)
                _ScenarioRow(
                  scenario: scenario,
                  stars: stars[scenario.id] ?? 0,
                  onTap: region == null
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => TrainingRunScreen(
                              scenario: scenario,
                              center: drillCenter(region, context.read<DeviceLocator?>()?.last?.at),
                              // Close enough to tell reports a few streets
                              // apart, however big the map is.
                              closestZoom: math.max(region.fitZoom + 1.5, 12.5),
                            ),
                          ),
                        ),
                ),
              if (stars.isNotEmpty || settings.tasksShown.isNotEmpty) ...[
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: () => _resetAll(context, settings),
                    icon: const Icon(Icons.restart_alt_rounded),
                    label: const Text('Reset all drills'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _resetAll(BuildContext context, AppSettings settings) async {
  final sure = await _confirmReset(
    context,
    title: 'Reset all drills?',
    text:
        'This clears your stars in every drill and offers the demos first again. It can\'t be undone. '
        'If you have earned "Trained responder", you keep it.',
    action: 'Reset all',
  );
  if (sure) settings.resetAllTraining();
}

/// A drill in the list: what it is about, and your best stars.
class _ScenarioRow extends StatelessWidget {
  const _ScenarioRow({required this.scenario, required this.stars, required this.onTap});
  final Scenario scenario;
  final int stars;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: theme.colorScheme.outlineVariant, width: 2)),
        ),
        child: Opacity(
          opacity: onTap == null ? 0.5 : 1,
          child: Row(
            children: [
              SizedBox(width: 48, child: Icon(scenario.icon, size: 30, color: theme.colorScheme.primary)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(scenario.title, style: theme.textTheme.titleLarge),
                    const SizedBox(height: 2),
                    Text(
                      scenario.briefing,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              DrillStars(stars, size: 22, color: theme.colorScheme.primary),
            ],
          ),
        ),
      ),
    );
  }
}

/// Up to three stars. With [pop] they land one after another.
class DrillStars extends StatelessWidget {
  const DrillStars(this.count, {super.key, required this.size, required this.color, this.pop = false});
  final int count;
  final double size;
  final Color color;
  final bool pop;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$count of 3 stars',
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 3; i++)
          () {
            final star = Icon(
              i < count ? Icons.star_rounded : Icons.star_outline_rounded,
              size: size,
              color: color.withValues(alpha: i < count ? 1 : 0.5),
            );
            return pop && i < count && Motion.enabled(context)
                ? star
                      .animate(delay: (200 + 180 * i).ms)
                      .scale(begin: const Offset(0.2, 0.2), duration: 500.ms, curve: Curves.elasticOut)
                : star;
          }(),
      ],
    ),
  );
}

/// One scenario in progress: the normal map, running on a sandbox, inside
/// tape that never lets you forget it's practice.
class TrainingRunScreen extends StatefulWidget {
  const TrainingRunScreen({
    super.key,
    required this.scenario,
    required this.center,
    required this.closestZoom,
    this.startNow = false,
  });

  final Scenario scenario;
  final LatLng center;

  /// The map's usual opening zoom; a scenario may start further out.
  final double closestZoom;

  /// Straight into the drill: you have just read the briefing.
  final bool startNow;

  @override
  State<TrainingRunScreen> createState() => _TrainingRunScreenState();
}

class _TrainingRunScreenState extends State<TrainingRunScreen> {
  late final TrainingController _controller;
  late final Set<HazardCategory> _filterBefore;

  /// Kept, because [dispose] can no longer look it up.
  late final AppSettings _settings;
  bool _started = false;

  /// The tasks being shown before the drill; null when no demo is playing.
  List<Objective>? _demo;

  /// "Show me" is on for the task with this number.
  int? _helping;
  bool _reportedResult = false;

  /// The list of every task is open over the map. The current one is always
  /// on the panel, so this only opens when asked for, and goes away by
  /// itself when the map moves on to something else: it would cover it.
  bool _listOpen = false;
  late final _overlays = _OverlayObserver(_closeList);
  final _mapNavigator = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    final settings = _settings = context.read<AppSettings>();
    // The hazard filter is a real preference; put it back afterwards.
    _filterBefore = settings.hazardCategories;
    _controller = TrainingController(scenario: widget.scenario, center: widget.center, playerId: settings.deviceId);
    _controller.addListener(_onProgress);
    if (widget.startNow) unawaited(_start());
  }

  @override
  void dispose() {
    // Restore after this frame: changing a setting notifies listeners, which
    // isn't allowed while the tree is being torn down.
    final settings = _settings;
    final before = _filterBefore;
    WidgetsBinding.instance.addPostFrameCallback((_) => settings.hazardCategories = before);
    _controller.removeListener(_onProgress);
    _controller.dispose();
    super.dispose();
  }

  void _closeList() {
    if (mounted && _listOpen) setState(() => _listOpen = false);
  }

  void _toggleList() => setState(() => _listOpen = !_listOpen);

  void _onProgress() {
    if (!mounted) return;
    setState(() {});
    if (_controller.finished && !_reportedResult) {
      _reportedResult = true;
      _recordResult();
      _showResult();
    }
  }

  Future<void> _recordResult() async {
    final settings = context.read<AppSettings>();
    final realRepo = context.read<HazardRepository>();
    if (_controller.stars > 0) settings.recordTraining(widget.scenario.id, _controller.stars);
    final all = settings.trainingStars;
    final complete = scenarios.every((s) => (all[s.id] ?? 0) > 0);
    if (complete) await realRepo.publishTrainingCredential([for (final s in scenarios) s.id]);
  }

  Future<void> _start() async {
    _started = true;
    await _controller.start();
    if (mounted) setState(() => _demo = null);
  }

  void _watch() => setState(() => _demo = demoTasks(widget.scenario, seen: _settings.tasksShown));

  void _run({required bool startNow}) => Navigator.of(context).pushReplacement(
    MaterialPageRoute(
      builder: (_) => TrainingRunScreen(
        scenario: widget.scenario,
        center: widget.center,
        closestZoom: widget.closestZoom,
        startNow: startNow,
      ),
    ),
  );

  Future<void> _startOver() async {
    _closeList();
    final sure = await _confirmReset(
      context,
      title: 'Start this drill over?',
      text: 'The clock goes back to zero, and what you have done in this run is lost. Your best stars stay.',
      action: 'Start over',
    );
    // It may have been finished while that was asked.
    if (sure && mounted && !_controller.finished) _run(startNow: true);
  }

  Future<void> _resetStars() async {
    final sure = await _confirmReset(
      context,
      title: 'Reset this drill?',
      text: 'This clears your stars for "${widget.scenario.title}". It can\'t be undone, but you can earn them again.',
      action: 'Reset',
    );
    if (sure) _settings.resetTraining(widget.scenario.id);
  }

  Future<void> _showResult() async {
    HapticFeedback.mediumImpact();
    final again = await showModalBottomSheet<bool>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      constraints: BoxConstraints(maxWidth: isWideLayout(context) ? deckWideWidth + 60 : double.infinity),
      builder: (context) => PopScope(canPop: false, child: DrillResult(controller: _controller)),
    );
    if (!mounted) return;
    if (again == true) {
      _run(startNow: false);
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    if (_demo case final tasks?) {
      return DrillDemo(
        scenario: widget.scenario,
        tasks: tasks,
        center: widget.center,
        closestZoom: widget.closestZoom,
        onStart: _start,
        onClose: () => setState(() => _demo = null),
      );
    }
    if (!_started) {
      final settings = context.watch<AppSettings>();
      final seen = settings.tasksShown;
      return _Briefing(
        scenario: widget.scenario,
        stars: settings.trainingStars[widget.scenario.id] ?? 0,
        showFirst: widget.scenario.objectives.any((o) => !seen.contains(o.kind.name)),
        onWatch: _watch,
        onStart: _start,
        onReset: _resetStars,
      );
    }

    final objectives = widget.scenario.objectives;
    final done = _controller.done;
    final next = [
      for (var i = 0; i < objectives.length; i++)
        if (!done.contains(i)) i,
    ].firstOrNull;
    final helping = next != null && _helping == next && !_controller.finished;
    final wide = isWideLayout(context);
    // Everything over the map lines up with its search bar.
    Widget onTop({required double top, required Widget child}) => Positioned(
      top: media.padding.top + top,
      left: wide ? 16 : 14,
      right: wide ? null : 14,
      child: SizedBox(width: wide ? deckWideWidth : null, child: child),
    );

    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          DrillScope(
            task: next == null ? null : objectives[next].text,
            done: done.length,
            total: objectives.length,
            onTap: _toggleList,
            onShow: () => setState(() => _helping = helping ? null : next),
            showing: helping,
            child: BackInside(
              navigator: _mapNavigator,
              child: DrillMap(
                controller: _controller,
                navigator: _mapNavigator,
                observers: [_overlays],
                center: widget.center,
                closestZoom: widget.closestZoom,
                onFocusMode: (_) => _closeList(),
              ),
            ),
          ),
          if (helping && !_listOpen)
            Positioned.fill(
              child: MediaQuery(
                data: media.copyWith(
                  padding: media.padding.copyWith(top: media.padding.top + drillBarTop + DrillBar.height),
                ),
                child: DrillHint(objective: objectives[next], controller: _controller, navigator: _mapNavigator),
              ),
            ),
          if (_listOpen)
            onTop(
              top: drillBarTop + DrillBar.height + 8,
              child: _TaskList(
                objectives: objectives,
                done: done,
                said: _controller.notices.value,
                maxHeight: media.size.height * 0.6,
                onStartOver: _startOver,
              ),
            ),
          onTop(
            top: drillBarTop,
            child: DrillBar(
              title: widget.scenario.title,
              elapsed: _controller.elapsed,
              done: done.length,
              total: objectives.length,
              notices: _controller.notices,
              listOpen: _listOpen,
              onList: _toggleList,
              onFinish: _controller.finish,
            ),
          ),
          const Positioned.fill(child: HazardTape()),
        ],
      ),
    );
  }
}

/// Sends the system Back button to [navigator] first. A nested Navigator
/// doesn't hear it by itself, so Back with a sheet open, or with the placing
/// pin out, used to end the whole drill. Once nothing inside wants it, Back
/// leaves the drill as usual.
class BackInside extends StatelessWidget {
  const BackInside({super.key, required this.navigator, required this.child});

  final GlobalKey<NavigatorState> navigator;
  final Widget child;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) async {
      if (didPop) return;
      final handled = await navigator.currentState?.maybePop() ?? false;
      if (!handled && context.mounted) Navigator.of(context).pop();
    },
    child: child,
  );
}

/// Says when something opens or closes over the training map: a sheet, a
/// dialog, the search view or a page. The map itself is the first route, and
/// doesn't count.
class _OverlayObserver extends NavigatorObserver {
  _OverlayObserver(this.onChanged);

  final VoidCallback onChanged;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) onChanged();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) onChanged();
  }
}

/// Every task of the drill, in order, and the last thing a neighbour said.
class _TaskList extends StatelessWidget {
  const _TaskList({
    required this.objectives,
    required this.done,
    required this.said,
    required this.maxHeight,
    required this.onStartOver,
  });
  final List<Objective> objectives;
  final Set<int> done;
  final String? said;
  final double maxHeight;
  final VoidCallback onStartOver;

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    final ink = colors.onChrome;
    return Material(
      color: colors.chrome,
      elevation: 6,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, objective) in objectives.indexed)
                _ObjectiveRow(text: objective.text, done: done.contains(i), ink: ink),
              if (said case final said?) ...[
                Divider(color: ink.withValues(alpha: 0.25), height: 24),
                Text('Last heard: $said', style: TextStyle(color: ink, fontSize: 15, height: 1.3)),
              ],
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: onStartOver,
                style: OutlinedButton.styleFrom(
                  foregroundColor: ink,
                  side: BorderSide(color: ink, width: 2),
                  minimumSize: const Size(0, 48),
                ),
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('Start this drill over'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ObjectiveRow extends StatelessWidget {
  const _ObjectiveRow({required this.text, required this.done, required this.ink});
  final String text;
  final bool done;
  final Color ink;

  @override
  Widget build(BuildContext context) => Semantics(
    checked: done,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, size: 22, color: ink),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: ink.withValues(alpha: done ? 0.7 : 1),
                fontSize: 16,
                height: 1.3,
                decoration: done ? TextDecoration.lineThrough : null,
                decorationColor: ink,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// The situation and what will be asked, before the clock starts.
class _Briefing extends StatelessWidget {
  const _Briefing({
    required this.scenario,
    required this.stars,
    required this.showFirst,
    required this.onWatch,
    required this.onStart,
    required this.onReset,
  });
  final Scenario scenario;

  /// Your best so far.
  final int stars;

  /// One of its tasks is of a kind you haven't been shown: watching is then
  /// the first thing offered.
  final bool showFirst;
  final VoidCallback onWatch, onStart, onReset;

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    final wide = isWideLayout(context);
    final seconds = scenario.par.inSeconds % 60;
    return Scaffold(
      backgroundColor: colors.map.land,
      appBar: AppBar(
        title: const Text('Drill'),
        backgroundColor: Colors.transparent,
        actions: [
          if (stars > 0)
            Padding(
              // Clear of the tape.
              padding: const EdgeInsets.only(right: 12),
              child: TextButton.icon(
                onPressed: onReset,
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('Reset drill'),
              ),
            ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              Expanded(
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Icon(scenario.icon, size: 132, color: colors.map.ink),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.only(bottom: wide ? 24 : 0),
                child: SizedBox(
                  width: wide ? deckWideWidth + 60 : null,
                  child: AnswerDeck(
                    state: OutlookState.soon,
                    footer: DeckActions([
                      DeckButton(
                        label: 'Watch how',
                        icon: Icons.touch_app_rounded,
                        main: showFirst,
                        onPressed: onWatch,
                      ),
                      DeckButton(label: 'Start', icon: Icons.play_arrow_rounded, main: !showFirst, onPressed: onStart),
                    ]),
                    children: [
                      DeckSentence(scenario.title, detail: scenario.briefing),
                      const SizedBox(height: 14),
                      for (final (i, o) in scenario.objectives.indexed) _BriefTask(number: i + 1, text: o.text),
                      const SizedBox(height: 10),
                      DeckNote(
                        icon: Icons.star_rounded,
                        text:
                            'Three stars for finishing everything within ${scenario.par.inMinutes} min'
                            '${seconds == 0 ? '' : ' $seconds s'}. Pretend reports show in the bar at the top as you play.',
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const Positioned.fill(child: HazardTape()),
        ],
      ),
    );
  }
}

/// A task in the briefing. Numbered: they are easiest done in this order.
class _BriefTask extends StatelessWidget {
  const _BriefTask({required this.number, required this.text});
  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final on = HoldfastColors.of(context).onField;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 9),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: on.withValues(alpha: 0.22), width: 2)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 28,
            child: Text(
              '$number',
              style: TextStyle(
                color: on,
                fontFamily: AppTheme.displayFamily,
                fontSize: 20,
                height: 1.05,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            child: Text(text, style: TextStyle(color: on, fontSize: 16, height: 1.3)),
          ),
        ],
      ),
    );
  }
}

/// How it went, and what to prepare for real.
class DrillResult extends StatelessWidget {
  const DrillResult({super.key, required this.controller});
  final TrainingController controller;

  @override
  Widget build(BuildContext context) {
    final scenario = controller.scenario;
    final took = controller.elapsed;
    return AnswerDeck(
      state: controller.stars > 0 ? OutlookState.clear : OutlookState.soon,
      footer: DeckActions([
        DeckButton(label: 'Try again', icon: Icons.replay_rounded, onPressed: () => Navigator.pop(context, true)),
        DeckButton(label: 'Done', main: true, onPressed: () => Navigator.pop(context, false)),
      ]),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: DrillStars(controller.stars, size: 46, color: HoldfastColors.of(context).onField, pop: true),
        ),
        const SizedBox(height: 8),
        DeckSentence(
          controller.stars > 0 ? 'Drill complete' : 'Not quite',
          detail:
              '${controller.done.length} of ${scenario.objectives.length} tasks in '
              '${took.inMinutes} min ${took.inSeconds % 60} s, for ${controller.score} points.',
        ),
        const SizedBox(height: 14),
        DeckSentence('Prepare before it happens', detail: scenario.lesson, small: true),
      ],
    );
  }
}

/// What makes a drill look like a drill: hazard tape round the screen, the
/// bar that says it isn't real, and the current task on the panel.
///
/// The map underneath is the real map screen, so what you practise is what
/// you would do. These pieces go around it, never instead of it.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../deck/answer_deck.dart';
import '../theme/holdfast_colors.dart';
import '../theme/motion.dart';

/// Diagonal tape along every edge of the screen. It takes no touches.
class HazardTape extends StatelessWidget {
  const HazardTape({super.key});

  static const width = 9.0;

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    final night = colors.onField == HoldfastColors.night.onField;
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _TapePainter(
            light: night ? colors.onField : HoldfastColors.dusk.soon,
            dark: night ? Colors.black : HoldfastColors.dusk.onField,
          ),
        ),
      ),
    );
  }
}

class _TapePainter extends CustomPainter {
  const _TapePainter({required this.light, required this.dark});
  final Color light, dark;

  /// Each stripe, measured across it.
  static const _stripe = 14.0;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    // One light and one dark stripe, repeated along the diagonal.
    final side = 2 * _stripe / math.sqrt2;
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(all)
        ..addRect(all.deflate(HazardTape.width)),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [light, light, dark, dark],
          stops: const [0, 0.5, 0.5, 1],
          tileMode: TileMode.repeated,
        ).createShader(Rect.fromLTWH(0, 0, side, side)),
    );
  }

  @override
  bool shouldRepaint(_TapePainter old) => old.light != light || old.dark != dark;
}

/// The bar along the top of a drill: that it is one, how long it has run,
/// every task, and a way to finish. What a pretend neighbour reports takes
/// its place for a few seconds: a notice of its own would cover the search
/// bar or the panel, and the clock is running.
class DrillBar extends StatefulWidget {
  const DrillBar({
    super.key,
    required this.title,
    required this.elapsed,
    required this.done,
    required this.total,
    required this.notices,
    required this.listOpen,
    required this.onList,
    required this.onFinish,
  });

  static const height = 52.0;

  /// How long a notice stays, unless it is tapped away.
  static const noticeStays = Duration(seconds: 7);

  final String title;
  final Duration elapsed;
  final int done, total;

  /// What was last reported, in words.
  final ValueListenable<String?> notices;
  final bool listOpen;
  final VoidCallback onList, onFinish;

  @override
  State<DrillBar> createState() => _DrillBarState();
}

class _DrillBarState extends State<DrillBar> {
  String? _notice;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    widget.notices.addListener(_onNotice);
  }

  void _onNotice() {
    final notice = widget.notices.value;
    if (notice == null) return;
    _timer?.cancel();
    _timer = Timer(DrillBar.noticeStays, _clear);
    setState(() => _notice = notice);
  }

  void _clear() {
    _timer?.cancel();
    if (mounted) setState(() => _notice = null);
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.notices.removeListener(_onNotice);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    final ink = colors.onChrome;
    final elapsed = widget.elapsed;
    final time = '${elapsed.inMinutes}:${(elapsed.inSeconds % 60).toString().padLeft(2, '0')}';
    final notice = _notice;
    return Material(
      color: colors.chrome,
      elevation: 4,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: _Grow(
        child: ConstrainedBox(
          // Taller only for a long notice in a large text size.
          constraints: const BoxConstraints(minHeight: DrillBar.height),
          child: Row(
            children: [
              const SizedBox(width: 16),
              Expanded(
                child: AnimatedSwitcher(
                  duration: Motion.enabled(context) ? const Duration(milliseconds: 280) : Duration.zero,
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      // Going away: it must not hold the bar open.
                      for (final p in previous) Positioned.fill(child: p),
                      ?current,
                    ],
                  ),
                  child: notice == null
                      ? _about(ink, '${widget.title}, $time')
                      : Semantics(
                          key: ValueKey(notice),
                          liveRegion: true,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _clear,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                children: [
                                  Icon(Icons.campaign_rounded, color: ink),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: MediaQuery.withClampedTextScaling(
                                      maxScaleFactor: 1.6,
                                      child: Text(
                                        notice,
                                        style: TextStyle(
                                          color: ink,
                                          fontSize: 14.5,
                                          height: 1.2,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                ),
              ),
              IconButton(
                tooltip: widget.listOpen ? 'Hide the tasks' : 'Show all tasks, ${widget.done} of ${widget.total} done',
                onPressed: widget.onList,
                icon: Icon(widget.listOpen ? Icons.expand_less_rounded : Icons.checklist_rounded, color: ink),
              ),
              IconButton(
                tooltip: 'Finish now',
                onPressed: widget.onFinish,
                icon: Icon(Icons.flag_rounded, color: ink),
              ),
              const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );
  }

  Widget _about(Color ink, String line) => Row(
    key: const ValueKey('about'),
    children: [
      Icon(Icons.school_rounded, color: ink),
      const SizedBox(width: 10),
      Expanded(
        // The bar has a fixed height, so its text can only grow so far.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.2,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Drill, not real',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: ink, fontSize: 15, height: 1.15, fontWeight: FontWeight.w700),
              ),
              Text(
                line,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ink.withValues(alpha: 0.8),
                  fontSize: 13,
                  height: 1.2,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    ],
  );
}

/// Eases to its child's size, or takes it at once when motion is off: a
/// resize that lasts no time at all is an error in [AnimatedSize].
class _Grow extends StatelessWidget {
  const _Grow({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Motion.enabled(context)
      ? AnimatedSize(duration: const Duration(milliseconds: 220), alignment: Alignment.topCenter, child: child)
      : child;
}

/// Puts the current task on every panel under it. [AnswerDeck] looks for
/// this, so no panel has to know about drills.
class DrillScope extends InheritedWidget {
  const DrillScope({
    super.key,
    required this.task,
    required this.done,
    required this.total,
    required this.onTap,
    this.onShow,
    this.showing = false,
    required super.child,
  });

  /// What to do next; null once everything is done.
  final String? task;
  final int done, total;
  final VoidCallback onTap;

  /// Points at what to touch for [task], or stops pointing. Null where there
  /// is nothing to show.
  final VoidCallback? onShow;
  final bool showing;

  static DrillScope? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<DrillScope>();

  @override
  bool updateShouldNotify(DrillScope old) =>
      old.task != task || old.done != done || old.total != total || old.showing != showing;
}

/// The current task, over a bar with a piece for each.
class DrillTask extends StatelessWidget {
  const DrillTask(this.scope, {super.key});
  final DrillScope scope;

  @override
  Widget build(BuildContext context) {
    final on = HoldfastColors.of(context).onField;
    return Semantics(
      button: true,
      liveRegion: true,
      hint: 'Shows all tasks',
      child: InkWell(
        onTap: scope.onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              StepBar(done: scope.done, total: scope.total, color: on),
              const SizedBox(height: 8),
              if (scope.task case final task?)
                MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.4,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          task,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: on, fontSize: 16, height: 1.25, fontWeight: FontWeight.w700),
                        ),
                      ),
                      if (scope.onShow case final show?) ...[
                        const SizedBox(width: 10),
                        OutlinedButton(
                          onPressed: show,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: on,
                            side: BorderSide(color: on, width: 2),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            minimumSize: const Size(0, 44),
                          ),
                          child: Text(scope.showing ? 'Hide help' : 'Show me'),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// [total] pieces side by side, the first [done] of them filled.
class StepBar extends StatelessWidget {
  const StepBar({super.key, required this.done, required this.total, required this.color, this.height = 7});

  final int done, total;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$done of $total done',
    child: Row(
      children: [
        for (var i = 0; i < total; i++) ...[
          if (i > 0) const SizedBox(width: 5),
          Expanded(
            child: AnimatedContainer(
              duration: Motion.enabled(context) ? const Duration(milliseconds: 400) : Duration.zero,
              height: height,
              decoration: BoxDecoration(
                color: color.withValues(alpha: i < done ? 1 : 0.25),
                borderRadius: BorderRadius.circular(height / 2),
              ),
            ),
          ),
        ],
      ],
    ),
  );
}

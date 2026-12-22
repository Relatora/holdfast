/// What makes a drill look like a drill: hazard tape round the screen, the
/// bar that says it isn't real, and the current task on the panel.
///
/// The map underneath is the real map screen, so what you practise is what
/// you would do. These pieces go around it, never instead of it.
library;

import 'dart:async';
import 'dart:math' as math;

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
/// every task, and a way to finish. What a pretend neighbour reports drops
/// down under it like a notification.
class DrillBar extends StatelessWidget {
  const DrillBar({
    super.key,
    required this.title,
    required this.elapsed,
    required this.done,
    required this.total,
    required this.listOpen,
    required this.onList,
    required this.onFinish,
  });

  static const height = 52.0;

  final String title;
  final Duration elapsed;
  final int done, total;
  final bool listOpen;
  final VoidCallback onList, onFinish;

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    final ink = colors.onChrome;
    final time = '${elapsed.inMinutes}:${(elapsed.inSeconds % 60).toString().padLeft(2, '0')}';
    return Material(
      color: colors.chrome,
      elevation: 4,
      borderRadius: BorderRadius.circular(20),
      child: SizedBox(
        height: height,
        child: Row(
          children: [
            const SizedBox(width: 16),
            Icon(Icons.school_rounded, color: ink),
            const SizedBox(width: 10),
            Expanded(
              // The bar has a fixed height, so its text can only grow so far.
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.2,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Drill, not real',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: ink, fontSize: 15, height: 1.15, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '$title, $time',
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
            IconButton(
              tooltip: listOpen ? 'Hide the tasks' : 'Show all tasks, $done of $total done',
              onPressed: onList,
              icon: Icon(listOpen ? Icons.expand_less_rounded : Icons.checklist_rounded, color: ink),
            ),
            IconButton(
              tooltip: 'Finish now',
              onPressed: onFinish,
              icon: Icon(Icons.flag_rounded, color: ink),
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}

/// Shows the latest of [notices] for a while, then puts it away. A tap puts
/// it away sooner; the task list keeps it.
class DrillNotice extends StatefulWidget {
  const DrillNotice({super.key, required this.notices});

  final ValueNotifier<String?> notices;

  static const stay = Duration(seconds: 7);

  @override
  State<DrillNotice> createState() => _DrillNoticeState();
}

class _DrillNoticeState extends State<DrillNotice> {
  String? _shown;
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
    _timer = Timer(DrillNotice.stay, _hide);
    setState(() => _shown = notice);
  }

  void _hide() {
    _timer?.cancel();
    if (mounted) setState(() => _shown = null);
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
    final shown = _shown;
    return AnimatedSwitcher(
      duration: Motion.enabled(context) ? const Duration(milliseconds: 280) : Duration.zero,
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, -0.35), end: Offset.zero).animate(animation),
          child: child,
        ),
      ),
      child: shown == null
          ? const SizedBox.shrink()
          : Semantics(
              key: ValueKey(shown),
              liveRegion: true,
              child: Material(
                color: colors.chrome,
                elevation: 6,
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _hide,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.campaign_rounded, color: colors.onChrome),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(shown, style: TextStyle(color: colors.onChrome, fontSize: 16, height: 1.3)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }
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
    required super.child,
  });

  /// What to do next; null once everything is done.
  final String? task;
  final int done, total;
  final VoidCallback onTap;

  static DrillScope? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<DrillScope>();

  @override
  bool updateShouldNotify(DrillScope old) => old.task != task || old.done != done || old.total != total;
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
                  child: Text(
                    task,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: on, fontSize: 16, height: 1.25, fontWeight: FontWeight.w700),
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

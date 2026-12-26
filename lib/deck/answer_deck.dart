/// The panel at the bottom of the map. Whatever you are doing, it answers
/// in one sentence, in the colour of the answer, with what you can do about
/// it as buttons underneath.
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../outlook/outlook.dart';
import '../coach/coach_target.dart';
import '../theme/app_theme.dart';
import '../theme/holdfast_colors.dart';
import '../theme/motion.dart';
import '../training/drill_look.dart';
import '../warning/warning_view.dart';
import 'deck_fold.dart';

/// From this width the panel is a card at the lower left, and the map keeps
/// the rest of the window. Below it the panel spans the screen.
const deckWideLayout = 700.0;
const deckWideWidth = 420.0;

bool isWideLayout(BuildContext context) => MediaQuery.sizeOf(context).width >= deckWideLayout;

/// The panel's shell: the colour field, with the horizon dial rising out of
/// it when there is a [dial].
class AnswerDeck extends StatelessWidget {
  const AnswerDeck({
    super.key,
    required this.state,
    required this.children,
    this.dial,
    this.footer,
    this.share = 0.72,
    this.asks,
    bool? folds,
  }) : folds = folds ?? dial != null;

  /// Whether it can be folded away under a [DeckFold]. Usually only with a
  /// dial: without one the panel is a form or a first step, and there is
  /// nothing to go back to the map for.
  final bool folds;

  /// What the panel is asking, if anything. A new question opens a folded
  /// panel (see [DeckFold]).
  final Object? asks;

  /// Stays in place under [children] when those have to scroll. Without one,
  /// the buttons do that [children] end with: what somebody can do must not
  /// slide out of sight because there is a lot to say.
  final Widget? footer;

  /// How much of the screen's height the panel may take.
  final double share;

  final OutlookState state;

  /// Builds the dial on the field's current colour, which fades between
  /// states.
  final Widget Function(Color field)? dial;

  /// Top to bottom. Usually a [DeckSentence] and a [DeckActions].
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    final wide = isWideLayout(context);
    final bottom = wide ? 0.0 : MediaQuery.paddingOf(context).bottom;
    final screen = MediaQuery.sizeOf(context).height;
    final (lines, fixed) = switch (children.lastOrNull) {
      // Next to nothing would be left of the lines in a very low window, or
      // above a keyboard: there it all scrolls.
      final DeckActions actions when footer == null && screen - MediaQuery.viewInsetsOf(context).bottom >= 330 => (
        children.sublist(0, children.length - 1),
        actions,
      ),
      _ => (children, footer),
    };
    final fold = folds ? DeckFold.maybeOf(context) : null;
    final handle = fold != null && dial == null;
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: colors.field(state)),
      duration: Motion.enabled(context) ? const Duration(milliseconds: 350) : Duration.zero,
      builder: (context, animated, _) {
        final field = animated ?? colors.field(state);
        // In the dark the fields are nearly black: a thin line keeps the
        // panel's edge findable without lighting it up.
        final night = colors.onField == HoldfastColors.night.onField;
        final panel = ConstrainedBox(
          // Never the whole map, however large the text. A phone on its side
          // has little of it to begin with, and the panel only covers a part.
          constraints: BoxConstraints(maxHeight: screen * (screen < 480 ? math.max(share, 0.86) : share)),
          child: DeckScope(
            field: field,
            onAction: colors.onAction(state),
            child: DefaultTextStyle.merge(
              style: TextStyle(color: colors.onField),
              child: IconTheme.merge(
                data: IconThemeData(color: colors.onField),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (dial case final dial?) dial(field),
                    Flexible(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: field,
                          border: night && dial == null ? Border.all(color: const Color(0xFF5E0E00)) : null,
                          borderRadius: BorderRadius.vertical(
                            top: dial == null ? const Radius.circular(deckCorner) : Radius.zero,
                            bottom: wide ? const Radius.circular(deckCorner) : Radius.zero,
                          ),
                        ),
                        child: Material(
                          type: MaterialType.transparency,
                          // Its own would be the theme's, which is light on
                          // a light field when the app is dark.
                          textStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(color: colors.onField),
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              20,
                              handle
                                  ? deckHandleRoom
                                  : dial == null
                                  ? 20
                                  : 4,
                              20,
                              20 + bottom,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (DrillScope.maybeOf(context) case final drill?) DrillTask(drill),
                                // Scrolls for a form, or when a large text
                                // size needs it to.
                                Flexible(
                                  child: _MoreBelow(
                                    field: field,
                                    child: SingleChildScrollView(
                                      child: switch (Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: lines,
                                      )) {
                                        final list when handle => FoldPull(child: list),
                                        final list => list,
                                      },
                                    ),
                                  ),
                                ),
                                ?fixed,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        if (fold == null) return panel;
        return FoldingDeck(
          progress: fold.progress,
          icon: fold.icon,
          state: state,
          field: field,
          says: children.whereType<DeckSentence>().firstOrNull?.headline ?? '',
          atRight: !wide,
          asks: asks,
          dial: dial != null,
          stays: fold.stays,
          child: panel,
        );
      },
    );
  }
}

/// Fades the last line out while there is more to scroll to.
class _MoreBelow extends StatefulWidget {
  const _MoreBelow({required this.field, required this.child});
  final Color field;
  final Widget child;

  @override
  State<_MoreBelow> createState() => _MoreBelowState();
}

class _MoreBelowState extends State<_MoreBelow> {
  bool _more = false;

  bool _look(ScrollMetrics metrics, int depth) {
    // A list within the panel is its own matter.
    final more = metrics.extentAfter > 4;
    if (depth == 0 && metrics.axis == Axis.vertical && more != _more) setState(() => _more = more);
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollMetricsNotification>(
    onNotification: (n) => _look(n.metrics, n.depth),
    child: NotificationListener<ScrollUpdateNotification>(
      onNotification: (n) => _look(n.metrics, n.depth),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          widget.child,
          if (_more)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 28,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [widget.field.withValues(alpha: 0), widget.field],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// The panel's colours at this moment, for what is on it.
class DeckScope extends InheritedWidget {
  const DeckScope({super.key, required this.field, required this.onAction, required super.child});

  final Color field;

  /// Text on a filled button.
  final Color onAction;

  static DeckScope of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<DeckScope>()!;

  @override
  bool updateShouldNotify(DeckScope old) => old.field != field || old.onAction != onAction;
}

/// The sentence, and the line under it. Screen readers are told when it
/// changes.
class DeckSentence extends StatelessWidget {
  /// "in 12 min" breaks before the number or not at all.
  static String _unbroken(String words) =>
      words.replaceAllMapped(RegExp(r'(\d) (min|h|m|km|AM|PM)\b'), (m) => '${m[1]}\u00a0${m[2]}');

  const DeckSentence(
    this.headline, {
    super.key,
    this.detail,
    this.small = false,
    this.onTap,
    this.tapHint,
    this.coach,
    this.warned = false,
  });

  /// Its name when a drill points at it.
  final String? coach;

  /// The warning on the screen is about this (see lib/warning/).
  final bool warned;

  final String headline;
  final String? detail;

  /// The smaller size, for panels with more to fit in.
  final bool small;

  /// Opens what is behind the sentence, with [tapHint] saying what that is.
  final VoidCallback? onTap;
  final String? tapHint;

  @override
  Widget build(BuildContext context) {
    final color = HoldfastColors.of(context).onField;
    final text = Theme.of(context).textTheme;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Already large: it grows with the text size setting, but only so
        // far that a sentence still fits in a few lines.
        MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: Text(
            _unbroken(headline),
            semanticsLabel: headline,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: (small ? text.headlineMedium : text.headlineLarge)?.copyWith(color: color),
          ),
        ),
        if (detail case final detail? when detail.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.6,
              child: Text(
                detail,
                style: TextStyle(color: color, fontSize: 17, height: 1.35, fontWeight: FontWeight.w500),
              ),
            ),
          ),
      ],
    );
    final line = WarnedLine(
      on: warned,
      child: Semantics(
        liveRegion: true,
        button: onTap != null,
        hint: onTap == null ? null : tapHint,
        child: onTap == null ? words : InkWell(onTap: onTap, borderRadius: BorderRadius.circular(12), child: words),
      ),
    );
    return coach == null ? line : CoachTarget(coach!, child: line);
  }
}

/// The row of buttons at the bottom of the panel. Of three with words on
/// them, the main one gets the most room.
class DeckActions extends StatelessWidget {
  const DeckActions(this.buttons, {super.key});
  final List<DeckButton> buttons;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 14),
    // In a row of their own height, so a label that wraps at a large text
    // size grows them all together.
    child: IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, b) in buttons.indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            if (b.label == null) b else Expanded(flex: b.main && buttons.length > 2 ? 3 : 2, child: b),
          ],
        ],
      ),
    ),
  );
}

/// A button on the panel: 54 high, for gloves and a moving car. One [main]
/// button is filled; the rest are outlined. Without a [label] it is square,
/// with [tooltip] saying what it does.
class DeckButton extends StatelessWidget {
  const DeckButton({
    super.key,
    this.label,
    this.icon,
    this.tooltip,
    required this.onPressed,
    this.main = false,
    this.coach,
    this.countdown,
  }) : assert(label != null || tooltip != null, 'an icon alone needs a tooltip');

  final String? label;
  final IconData? icon;
  final String? tooltip;
  final VoidCallback? onPressed;
  final bool main;

  /// It presses itself: the button fills up, over so long in all, of which so
  /// much is left.
  final ({Duration total, Duration left})? countdown;

  /// What a drill's demo knows it by.
  final String? coach;

  @override
  Widget build(BuildContext context) {
    final on = HoldfastColors.of(context).onField;
    final scope = DeckScope.of(context);
    final fill = main ? on.withValues(alpha: onPressed == null ? 0.4 : 1) : Colors.transparent;
    final ink = main ? scope.onAction : on.withValues(alpha: onPressed == null ? 0.45 : 1);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: main ? BorderSide.none : BorderSide(color: on.withValues(alpha: 0.45), width: 2),
    );
    final button = Semantics(
      button: true,
      enabled: onPressed != null,
      child: Material(
        color: fill,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: _FillingUp(
          countdown: countdown,
          color: ink,
          child: InkWell(
            onTap: onPressed,
            focusColor: ink.withValues(alpha: 0.2),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: 54, minWidth: label == null ? 54 : 0),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: label == null ? 0 : 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (icon != null) Icon(icon, size: 24, color: ink),
                    if (icon != null && label != null) const SizedBox(width: 7),
                    if (label case final label?)
                      Flexible(
                        child: MediaQuery.withClampedTextScaling(
                          maxScaleFactor: 1.4,
                          child: () {
                            final text = Text(
                              label,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              style: TextStyle(color: ink, fontSize: 17, height: 1.1, fontWeight: FontWeight.w600),
                            );
                            // One word can't wrap, so in a narrow button it
                            // shrinks to fit instead of breaking.
                            return label.contains(' ') ? text : FittedBox(fit: BoxFit.scaleDown, child: text);
                          }(),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final marked = coach == null ? button : CoachTarget(coach!, child: button);
    return tooltip == null ? marked : Tooltip(message: tooltip, child: marked);
  }
}

/// How far a button that presses itself has got, behind its words.
class _FillingUp extends StatelessWidget {
  const _FillingUp({required this.countdown, required this.color, required this.child});

  final ({Duration total, Duration left})? countdown;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final countdown = this.countdown;
    if (countdown == null) return child;
    final (:total, :left) = countdown;
    return Stack(
      // The button is as wide as it is without this.
      fit: StackFit.passthrough,
      children: [
        // Shown with animations off as well: it says how long there is.
        Positioned.fill(
          child: ExcludeSemantics(
            child: RepaintBoundary(
              child: TweenAnimationBuilder(
                tween: Tween(begin: 1 - left.inMilliseconds / total.inMilliseconds, end: 1.0),
                duration: left,
                builder: (_, full, _) => FractionallySizedBox(
                  alignment: AlignmentDirectional.centerStart,
                  widthFactor: full.clamp(0.0, 1.0),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.16),
                      border: Border(bottom: BorderSide(color: color, width: 5)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// One of a few choices on the panel, an icon over a word: kinds of
/// incident, ways to travel. The chosen one is filled.
class DeckChoice extends StatelessWidget {
  const DeckChoice({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.width,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final on = HoldfastColors.of(context).onField;
    final ink = selected ? DeckScope.of(context).onAction : on;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? on : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            width: width,
            constraints: const BoxConstraints(minHeight: 58, minWidth: 58),
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 24, color: ink),
                const SizedBox(height: 2),
                MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.3,
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: ink, fontSize: 14, height: 1.15, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A line in a list on the panel, divided from the one above by a rule,
/// with a figure at the end in the display face.
class DeckRow extends StatelessWidget {
  const DeckRow({super.key, required this.icon, required this.title, this.subtitle, this.figure, required this.onTap});

  final IconData icon;
  final String title;
  final String? subtitle, figure;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final on = HoldfastColors.of(context).onField;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.6,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 54),
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: on.withValues(alpha: 0.22), width: 2)),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 40,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Icon(icon, color: on),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      // Large text gets a second line rather than losing the
                      // name of the street.
                      maxLines: MediaQuery.textScalerOf(context).scale(16) > 19 ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: on, fontSize: 16, height: 1.2, fontWeight: FontWeight.w600),
                    ),
                    if (subtitle != null) Text(subtitle!, style: TextStyle(color: on, fontSize: 15, height: 1.25)),
                  ],
                ),
              ),
              if (figure != null)
                Padding(
                  padding: const EdgeInsets.only(left: 10),
                  child: Text(
                    figure!,
                    style: TextStyle(
                      color: on,
                      fontFamily: AppTheme.displayFamily,
                      fontSize: 24,
                      height: 1,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small line under the sentence: something about the map worth knowing,
/// with one thing to do about it.
class DeckNote extends StatelessWidget {
  const DeckNote({super.key, required this.icon, required this.text, this.action, this.onAction});

  final IconData icon;
  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final on = HoldfastColors.of(context).onField;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.6,
      child: InkWell(
        onTap: onAction,
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: onAction == null ? 0 : 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Icon(icon, size: 20, color: on),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(text, style: TextStyle(color: on, fontSize: 15, height: 1.25)),
                ),
                if (action case final action?)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 190),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Text(
                        action,
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          color: on,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          decoration: TextDecoration.underline,
                          decorationColor: on,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Reports its child's height after each layout, so what floats above the
/// panel can sit above it, whatever it holds.
class HeightReporter extends SingleChildRenderObjectWidget {
  const HeightReporter({super.key, required this.height, required super.child});

  final ValueNotifier<double> height;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHeightReporter(height);

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) =>
      (renderObject as _RenderHeightReporter).height = height;
}

class _RenderHeightReporter extends RenderProxyBox {
  _RenderHeightReporter(this.height);
  ValueNotifier<double> height;

  @override
  void performLayout() {
    super.performLayout();
    final now = size.height;
    if (now == height.value) return;
    // Listeners rebuild, which isn't allowed in the middle of a layout.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) height.value = now;
    });
  }
}

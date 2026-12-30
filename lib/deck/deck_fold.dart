/// Folding the panel away: it gathers itself into a round button in the
/// corner, and the map gets the room. Tapping the button, or pulling it up,
/// pours the panel back out of it.
///
/// The panel is never laid out differently for this. When it starts to move,
/// Flutter takes one picture of it, and every frame after that only draws
/// that picture inside a changing outline. That is what keeps it smooth: no
/// text is set again and nothing around the panel is rebuilt.
///
/// The button is still the app's warning light. It has the colour of the
/// answer, and the panel comes back by itself when the answer gets worse or
/// the panel has something to ask.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../outlook/outlook.dart';
import '../coach/coach_target.dart';
import '../platform/feel.dart';
import '../theme/holdfast_colors.dart';
import '../theme/motion.dart';
import 'time_dial.dart';

/// The round button's width.
const foldedSize = 64.0;

/// And the room under it on a phone, above what the phone keeps for itself.
const foldedBottom = 16.0;

/// Where the panel is between open and folded, for what floats above it.
class FoldProgress extends ChangeNotifier {
  Object? _panel;
  double _up = 0;
  bool _folded = false;

  /// 0 with the panel open, 1 with only the button left. It can pass 1 by a
  /// little, as the button bounces.
  double get value => _up;

  /// Folded, or on the way there.
  bool get folded => _folded;

  void _set(Object panel, double up, {required bool folded}) {
    // A panel that is sliding away has no say any more.
    if (!identical(panel, _panel) || (up == _up && folded == _folded)) return;
    _up = up;
    _folded = folded;
    notifyListeners();
  }

  void _claim(Object panel) {
    _panel = panel;
    _set(panel, 0, folded: false);
  }

  /// A panel lets go after the frame it went in. When the whole page went,
  /// this has gone by then too.
  bool _gone = false;

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }

  void _release(Object panel) {
    if (_gone || !identical(panel, _panel)) return;
    _set(panel, 0, folded: false);
    _panel = null;
  }
}

/// Lets the panels below it fold. Without one they stay open.
class DeckFold extends InheritedWidget {
  const DeckFold({super.key, required this.progress, this.icon, this.stays = false, required super.child});

  final FoldProgress progress;

  /// On the button while all is clear. A warning has its own.
  final IconData? icon;

  /// A folded panel stays folded when its answer gets worse. For one that
  /// only works something out, where nothing real has happened.
  final bool stays;

  static DeckFold? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<DeckFold>();

  @override
  bool updateShouldNotify(DeckFold old) => old.progress != progress || old.icon != icon || old.stays != stays;
}

/// Keeps [child] above the panel while it folds. It is laid out for the open
/// panel and drawn [drop] lower when folded, so nothing is laid out on the
/// way.
class FoldRide extends StatelessWidget {
  const FoldRide({super.key, required this.progress, required this.drop, required this.child});

  final FoldProgress progress;
  final double drop;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: progress,
    builder: (context, child) => Transform.translate(offset: Offset(0, drop * progress.value), child: child),
    child: child,
  );
}

/// The outline between the panel and the button: at 0 a panel, with the
/// dial's round top or without a dial with round corners, and a circle at 1.
@visibleForTesting
class FoldShape {
  factory FoldShape(Size panel, Rect button, double t, {double corner = 0, bool dial = true}) {
    // The sides run ahead of the top on the way in, and lag it on the way
    // out: it narrows into the corner rather than shrinking like a photo.
    final across = t + 0.4 * t * (1 - t), up = upAt(t);
    final headroom = dial ? TimeDial.headroomFor(panel.width) : 0.0;
    final rect = Rect.fromLTRB(
      ui.lerpDouble(0, button.left, across)!,
      ui.lerpDouble(headroom, button.top, up)!,
      ui.lerpDouble(panel.width, button.right, across)!,
      ui.lerpDouble(panel.height, button.bottom, across)!,
    );
    double round(double from) => math.min(
      ui.lerpDouble(from, foldedSize / 2, t)! + 80 * math.sin(math.pi * t.clamp(0, 1)),
      rect.shortestSide / 2,
    );
    return FoldShape._(rect, round(corner), dial ? round(corner) : round(deckCorner), dial);
  }

  const FoldShape._(this.rect, this.radius, this._topRadius, this._dial);

  /// How far up the top edge has come, which the map's buttons ride on.
  static double upAt(double t) => t - 0.25 * t * (1 - t);

  final Rect rect;
  final double radius, _topRadius;
  final bool _dial;

  RRect get outline => RRect.fromRectAndCorners(
    rect,
    topLeft: Radius.circular(_topRadius),
    topRight: Radius.circular(_topRadius),
    bottomLeft: Radius.circular(radius),
    bottomRight: Radius.circular(radius),
  );

  /// The circle the dial's rim is part of. The button lies inside it, so
  /// clipping to both gives the round top at 0 and a clean circle at 1.
  /// Null without a dial: the outline is all there is.
  Rect? get dome {
    if (!_dial) return null;
    final r = rect.width * TimeDial.roundness;
    return Rect.fromCircle(center: Offset(rect.center.dx, rect.top + r), radius: r);
  }
}

/// The round corners of a panel without a dial.
const deckCorner = 22.0;

/// How much of the top of a panel without a dial its handle takes.
const deckHandleRoom = 34.0;

/// A panel that folds. [child] is all of it, with the dial on top if there
/// is one.
class FoldingDeck extends StatefulWidget {
  const FoldingDeck({
    super.key,
    required this.progress,
    required this.state,
    required this.field,
    required this.says,
    required this.atRight,
    required this.child,
    this.icon,
    this.asks,
    this.dial = true,
    this.stays = false,
  });

  final FoldProgress progress;

  /// Whether the panel has the dial on top.
  final bool dial;

  /// See [DeckFold.stays].
  final bool stays;
  final OutlookState state;
  final Color field;

  /// What the panel says, for a screen reader on the button.
  final String says;

  /// The button goes to the lower right, under the map's own buttons, or to
  /// the lower left where the panel is a card.
  final bool atRight;
  final IconData? icon;

  /// Set while the panel needs an answer. A new one opens it.
  final Object? asks;
  final Widget child;

  @override
  State<FoldingDeck> createState() => _FoldingDeckState();
}

class _FoldingDeckState extends State<FoldingDeck> with TickerProviderStateMixin {
  /// 0 open, 1 folded.
  late final _fold = AnimationController.unbounded(vsync: this, value: 0)..addListener(_onMove);

  /// The ring that leaves the button as it lands.
  late final _landing = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));
  final _picture = SnapshotController();
  late final _painter = _FoldPainter(fold: _fold, landing: _landing);

  bool _folded = false, _landed = false;
  bool _dragging = false;
  Size _panel = Size.zero;

  @override
  void initState() {
    super.initState();
    _afterFrame(() => widget.progress._claim(this));
  }

  @override
  void didUpdateWidget(FoldingDeck old) {
    super.didUpdateWidget(old);
    final worse = !widget.stays && widget.state.index > old.state.index;
    final asked = widget.asks != null && widget.asks != old.asks;
    if (_folded && (worse || asked)) _afterFrame(() => _go(false));
  }

  @override
  void dispose() {
    final progress = widget.progress;
    WidgetsBinding.instance.addPostFrameCallback((_) => progress._release(this));
    _painter.dispose();
    _fold.dispose();
    _landing.dispose();
    _picture.dispose();
    super.dispose();
  }

  /// Others listen to where the panel is, and can't be told mid-build.
  void _afterFrame(VoidCallback then) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) then();
  });

  void _tell() =>
      widget.progress._set(this, FoldShape.upAt(_fold.value.clamp(0, _FoldPainter.furthest)), folded: _folded);

  void _onMove() {
    _tell();
    if (_folded && !_landed && !_dragging && _fold.value >= 0.985) {
      _landed = true;
      Feel.tap();
      if (_fold.isAnimating) _landing.forward(from: 0);
    }
  }

  /// Folds or opens, carrying on at [velocity] where a finger let go.
  void _go(bool folded, {double velocity = 0}) {
    setState(() => _folded = _painter.folded = folded);
    _landed = false;
    final end = folded ? 1.0 : 0.0;
    if (!Motion.enabledNow(context)) {
      _fold.value = end;
      return _rest();
    }
    _tell();
    _landing.value = 0;
    _picture.allowSnapshotting = true;
    // Folding ends in a small bounce. Opening doesn't: a panel that dips
    // below the edge of the screen looks loose.
    final spring = SpringDescription.withDurationAndBounce(
      duration: Duration(milliseconds: folded ? 430 : 400),
      bounce: folded ? 0.22 : 0,
    );
    _fold.animateWith(SpringSimulation(spring, _fold.value, end, velocity)).then((_) {
      if (!mounted) return;
      _fold.value = end;
      _rest();
    });
  }

  void _rest() {
    _picture.allowSnapshotting = false;
    _painter.touch();
  }

  // ---- By hand ----------------------------------------------------------------

  void _onDragDown(DragDownDetails d) {
    // The dial is for looking ahead: a finger on it isn't folding.
    _dragging = false;
    _allowed = _folded || !widget.dial || d.localPosition.dy > TimeDial.heightFor(_panel.width) - _handle.height;
  }

  bool _allowed = false;

  /// How far down the finger has gone, for when the panel doesn't follow it.
  double _pulled = 0;

  void _onDragStart(DragStartDetails d) {
    _pulled = 0;
    if (!_allowed || !Motion.enabledNow(context)) return;
    _dragging = true;
    _fold.stop();
    _picture.allowSnapshotting = true;
  }

  double get _travel => math.max(1, _panel.height - foldedSize);

  void _onDragUpdate(DragUpdateDetails d) {
    _pulled += d.delta.dy;
    if (_dragging) _fold.value = (_fold.value + d.delta.dy / _travel).clamp(0.0, 1.0);
  }

  void _onDragEnd(DragEndDetails d) {
    final speed = d.primaryVelocity ?? 0;
    if (!_dragging) {
      // With motion off nothing follows the finger, but it still counts.
      final way = speed.abs() > 300 ? speed : (_pulled.abs() > 48 ? _pulled : 0.0);
      _pulled = 0;
      if (_allowed && way != 0) _go(way > 0);
      return;
    }
    _dragging = false;
    final folded = speed.abs() > 300 ? speed > 0 : _fold.value > (_folded ? 0.65 : 0.35);
    _go(folded, velocity: speed / _travel);
  }

  void _onDragCancel() {
    if (_dragging) _onDragEnd(DragEndDetails());
  }

  static const _handle = Size(72, 44);

  /// Something on the panel has been scrolled down.
  bool _scrolled = false;

  bool _onScroll(ScrollMetrics metrics, int depth) {
    if (depth == 0 && metrics.axis == Axis.vertical) _scrolled = metrics.extentBefore > 0.5;
    return false;
  }


  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    final night = colors.onField == HoldfastColors.night.onField;
    final safe = widget.atRight ? MediaQuery.paddingOf(context).bottom + foldedBottom : 0.0;
    _painter.look(
      field: widget.field,
      ink: colors.onField,
      night: night,
      atRight: widget.atRight,
      bottom: safe,
      dial: widget.dial,
    );
    final warns = widget.state != OutlookState.clear;
    return GestureDetector(
      onVerticalDragDown: _onDragDown,
      onVerticalDragStart: _onDragStart,
      onVerticalDragUpdate: _onDragUpdate,
      onVerticalDragEnd: _onDragEnd,
      onVerticalDragCancel: _onDragCancel,
      // The buttons do the same, with names.
      excludeFromSemantics: true,
      child: RepaintBoundary(
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            // A folded panel is only out of sight: nothing on it may be
            // touched, reached with Tab or read out.
            IgnorePointer(
              ignoring: _folded,
              child: ExcludeFocus(
                excluding: _folded,
                child: ExcludeSemantics(
                  excluding: _folded,
                  child: SnapshotWidget(
                    controller: _picture,
                    painter: _painter,
                    autoresize: true,
                    child: _Measure(
                      onSize: (size) => _panel = size,
                      child: Stack(
                        fit: StackFit.passthrough,
                        children: [
                          NotificationListener<ScrollMetricsNotification>(
                            onNotification: (n) => _onScroll(n.metrics, n.depth),
                            child: NotificationListener<ScrollUpdateNotification>(
                              onNotification: (n) => _onScroll(n.metrics, n.depth),
                              child: widget.child,
                            ),
                          ),
                          _handleOn(colors),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: widget.atRight ? null : 0,
              right: widget.atRight ? foldedRight : null,
              bottom: safe,
              width: foldedSize,
              height: foldedSize,
              child: IgnorePointer(
                ignoring: !_folded,
                child: ExcludeFocus(
                  excluding: !_folded,
                  child: ExcludeSemantics(
                    excluding: !_folded,
                    child: _button(
                      icon: warns ? Icons.warning_rounded : widget.icon ?? Icons.check_rounded,
                      ink: colors.onField,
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

  /// The way to fold: in the hollow under the middle of the dial, which is
  /// empty and where a thumb is, or at the very top without one.
  Widget _handleOn(HoldfastColors colors) => Positioned(
    top: 0,
    left: 0,
    right: 0,
    child: LayoutBuilder(
      builder: (context, box) => Padding(
        padding: EdgeInsets.only(
          top: widget.dial ? math.max(0, TimeDial.heightFor(box.maxWidth) - _handle.height) : 0,
        ),
        child: Center(
          heightFactor: 1,
          child: Tooltip(
            message: 'Fold the panel away',
            excludeFromSemantics: true,
            child: Semantics(
              button: true,
              label: 'Fold the panel away',
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: BorderRadius.circular(22),
                  splashFactory: NoSplash.splashFactory,
                  highlightColor: Colors.transparent,
                  onTap: () => _go(true),
                  child: SizedBox.fromSize(
                    size: _handle,
                    child: Align(
                      alignment: widget.dial ? Alignment.center : Alignment.topCenter,
                      child: Icon(Icons.keyboard_arrow_down_rounded, size: 34, color: colors.onField),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _button({required IconData icon, required Color ink}) => CoachTarget('unfold', child: Tooltip(
    message: 'Open the panel',
    excludeFromSemantics: true,
    child: Semantics(
      button: true,
      hint: 'Opens the panel',
      liveRegion: true,
      label: widget.says,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          customBorder: const CircleBorder(),
          // The button itself moves at a touch. A ripple would stay behind on
          // the panel that comes out of it.
          splashFactory: NoSplash.splashFactory,
          highlightColor: Colors.transparent,
          onTap: () => _go(false),
          child: AnimatedBuilder(
            animation: _fold,
            // The mark rides in the middle of the outline as it closes in.
            builder: (context, mark) {
              final t = _fold.value;
              final shown = _FoldPainter.ramp(t, 0.55, 0.95);
              if (shown == 0 || _panel.isEmpty) return const SizedBox.expand();
              final button = _painter.buttonIn(_panel);
              final shape = FoldShape(_panel, button, math.min(t, _FoldPainter.furthest), dial: widget.dial);
              return Transform.translate(
                offset: shape.rect.center - button.center,
                child: Transform.scale(
                  scale: 0.4 + 0.6 * shown,
                  child: Opacity(opacity: shown, child: mark),
                ),
              );
            },
            child: Center(child: Icon(icon, size: 32, color: ink)),
          ),
        ),
      ),
    ),
  ));
}

/// From the screen's edge to the button: its middle is then under the
/// middle of the map's own buttons.
const foldedRight = 8.0;

/// Draws the panel's picture inside the outline, and the button's ring.
class _FoldPainter extends SnapshotPainter {
  _FoldPainter({required this.fold, required this.landing}) {
    fold.addListener(notifyListeners);
    landing.addListener(notifyListeners);
  }

  final Animation<double> fold, landing;

  /// As far as the bounce may squeeze the button.
  static const furthest = 1.05;

  Color _field = Colors.black, _ink = Colors.white;
  bool _night = false, _atRight = true, _dial = true;
  double _bottom = 0;
  bool folded = false;

  void look({
    required Color field,
    required Color ink,
    required bool night,
    required bool atRight,
    required double bottom,
    required bool dial,
  }) {
    if (field == _field &&
        ink == _ink &&
        night == _night &&
        atRight == _atRight &&
        bottom == _bottom &&
        dial == _dial) {
      return;
    }
    _dial = dial;
    _field = field;
    _ink = ink;
    _night = night;
    _atRight = atRight;
    _bottom = bottom;
    touch();
  }

  /// Draw again although nothing moved.
  void touch() => notifyListeners();

  /// 0 before [from], 1 after [to], easing between.
  static double ramp(double t, double from, double to) {
    final x = ((t - from) / (to - from)).clamp(0.0, 1.0);
    return x * x * (3 - 2 * x);
  }

  Rect buttonIn(Size panel) => Rect.fromLTWH(
    _atRight ? panel.width - foldedRight - foldedSize : 0,
    panel.height - _bottom - foldedSize,
    foldedSize,
    foldedSize,
  );

  /// At rest: the panel itself, or just the button.
  @override
  void paint(PaintingContext context, ui.Offset offset, Size size, PaintingContextCallback painter) {
    if (!folded) return painter(context, offset);
    _draw(context.canvas, offset, size, null, Size.zero);
  }

  @override
  void paintSnapshot(
    PaintingContext context,
    Offset offset,
    Size size,
    ui.Image image,
    Size sourceSize,
    double pixelRatio,
  ) => _draw(context.canvas, offset, size, image, sourceSize);

  void _draw(Canvas canvas, Offset offset, Size size, ui.Image? picture, Size source) {
    final t = fold.value.clamp(0.0, furthest);
    final shape = FoldShape(size, buttonIn(size), t, corner: _atRight ? 0 : deckCorner, dial: _dial);
    final rect = shape.rect, outline = shape.outline, dome = shape.dome;
    canvas.save();
    canvas.translate(offset.dx, offset.dy);

    if (landing.isAnimating) {
      final gone = Curves.easeOutCubic.transform(landing.value);
      canvas.drawCircle(
        rect.center,
        foldedSize / 2 + 30 * gone,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5 * (1 - gone) + 0.5
          ..color = (_night ? _ink : _field).withValues(alpha: 0.75 * (1 - gone)),
      );
    }

    // It lifts off the edge of the screen as it gathers.
    final lift = ramp(t, 0.15, 0.8);
    if (lift > 0) {
      canvas.drawRRect(
        outline.shift(const Offset(0, 3)),
        Paint()
          ..color = Colors.black.withValues(alpha: 0.38 * lift)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
      );
    }

    canvas.save();
    canvas.clipRRect(outline);
    final paint = Paint()..color = _field;
    dome == null ? canvas.drawRect(rect, paint) : canvas.drawOval(dome, paint);
    canvas.restore();

    final shown = 1 - ramp(t, 0.04, 0.52);
    if (picture != null && shown > 0) {
      // Covering the outline, its top on the outline's top, as if the panel
      // were being drawn in through it.
      final headroom = _dial ? TimeDial.headroomFor(size.width) : 0.0;
      final scale = math.max(rect.width / size.width, rect.height / (size.height - headroom));
      final above = headroom * scale;
      canvas.save();
      if (dome == null) {
        canvas.clipRRect(outline);
      } else {
        // The sun stands out above the rim, so the picture gets that much more.
        canvas.clipRRect(
          RRect.fromRectAndRadius(rect.expandToInclude(rect.shift(Offset(0, -above))), outline.blRadius),
        );
        canvas.clipRRect(RRect.fromRectAndRadius(dome.inflate(above), Radius.circular(dome.width / 2 + above)));
      }
      canvas.drawImageRect(
        picture,
        Offset.zero & source,
        Rect.fromLTWH(
          rect.center.dx - size.width * scale / 2,
          rect.top - above,
          size.width * scale,
          size.height * scale,
        ),
        Paint()
          ..filterQuality = FilterQuality.low
          ..color = Colors.black.withValues(alpha: shown),
      );
      canvas.restore();
    }

    // A ring closes round the button as it arrives.
    final ring = ramp(t, 0.5, 1);
    if (ring > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: rect.center, radius: math.max(0, rect.shortestSide / 2 - 5.5)),
        -math.pi / 2,
        2 * math.pi * ring,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round
          ..color = _ink.withValues(alpha: 0.9 * ring),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FoldPainter old) => old != this;

  @override
  void dispose() {
    fold.removeListener(notifyListeners);
    landing.removeListener(notifyListeners);
    super.dispose();
  }
}

/// Around what scrolls on a panel that folds, inside the list. Pulling down
/// at the top of the list, where there is nothing left to scroll to, folds
/// the panel. The list and the panel want the same finger, and the innermost
/// is asked first: that is why this can't be left to the panel.
class FoldPull extends StatelessWidget {
  const FoldPull({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final deck = context.findAncestorStateOfType<_FoldingDeckState>();
    if (deck == null) return child;
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: {
        _PullDown: GestureRecognizerFactoryWithHandlers<_PullDown>(
          () => _PullDown(debugOwner: this),
          (pull) => pull
            ..mayPull = (() => !deck._scrolled)
            ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
            ..onDown = deck._onDragDown
            ..onStart = deck._onDragStart
            ..onUpdate = deck._onDragUpdate
            ..onEnd = deck._onDragEnd
            ..onCancel = deck._onDragCancel,
        ),
      },
      excludeFromSemantics: true,
      child: child,
    );
  }
}

/// A vertical drag that only begins downwards, and only when it [mayPull].
class _PullDown extends VerticalDragGestureRecognizer {
  _PullDown({super.debugOwner});

  bool Function() mayPull = () => true;

  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind pointerDeviceKind, double? deviceTouchSlop) =>
      globalDistanceMoved > 0 &&
      mayPull() &&
      super.hasSufficientGlobalDistanceToAccept(pointerDeviceKind, deviceTouchSlop);
}

/// Tells its child's size after each layout.
class _Measure extends SingleChildRenderObjectWidget {
  const _Measure({required this.onSize, required super.child});
  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMeasure(onSize);

  @override
  void updateRenderObject(BuildContext context, covariant _RenderMeasure renderObject) => renderObject.onSize = onSize;
}

class _RenderMeasure extends RenderProxyBox {
  _RenderMeasure(this.onSize);
  ValueChanged<Size> onSize;

  @override
  void performLayout() {
    super.performLayout();
    onSize(size);
  }
}

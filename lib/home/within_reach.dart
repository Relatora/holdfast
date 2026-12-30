/// The search bar within reach of a thumb: while the panel folds into its
/// round button, the bar comes down from the top of the screen and stops
/// beside it. When the panel opens again it goes back up.
///
/// It is one bar all the way, laid out where it is seen, so a tap finds it at
/// either end and the search page grows out of it from there.
library;

import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../deck/deck_fold.dart';
import '../theme/motion.dart';

/// How far down the bar is: 0 at the top, 1 beside the round button.
///
/// It keeps step with the panel, under a finger too. A panel that is replaced
/// by another starts open, all at once, and the bar would jump the length of
/// the screen. Then it takes its own time to get there.
class BarReach extends ChangeNotifier {
  BarReach(this._fold, {required TickerProvider vsync})
    : _catchUp = AnimationController(vsync: vsync, duration: const Duration(milliseconds: 320), value: 1) {
    _fold.addListener(_onFold);
    _catchUp.addListener(notifyListeners);
    _last = _fold.value;
  }

  final FoldProgress _fold;
  final AnimationController _catchUp;
  double _last = 0, _behind = 0;

  /// False where nothing is to move by itself.
  bool moves = true;

  double get value =>
      (_fold.value + _behind * (1 - Curves.easeInOutCubic.transform(_catchUp.value))).clamp(0.0, 1.0);

  void _onFold() {
    final now = _fold.value;
    if (moves && (now - _last).abs() > 0.5) {
      _behind = _last - now;
      _catchUp.forward(from: 0);
    }
    _last = now;
    notifyListeners();
  }

  @override
  void dispose() {
    _fold.removeListener(_onFold);
    _catchUp.dispose();
    super.dispose();
  }
}

/// Places its child at the top of the room there is, or beside the round
/// button, or anywhere on the way.
class WithinReach extends StatelessWidget {
  const WithinReach({super.key, required this.reach, this.atStart = false, required this.child});

  /// Null for what stays at the top.
  final BarReach? reach;

  /// At the left, over a panel that stands there, instead of in the middle.
  final bool atStart;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    reach?.moves = Motion.enabled(context);
    return CustomSingleChildLayout(delegate: _Reach(reach, atStart), child: child);
  }
}

class _Reach extends SingleChildLayoutDelegate {
  _Reach(this.reach, this.atStart) : super(relayout: reach);

  final BarReach? reach;
  final bool atStart;

  double get _down => reach?.value ?? 0;

  /// What the button takes of the width. The bar has a margin of its own.
  double get _button => (foldedRight + foldedSize) * _down;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints box) =>
      BoxConstraints(maxWidth: box.maxWidth - _button, maxHeight: box.maxHeight);

  @override
  Offset getPositionForChild(Size size, Size child) => Offset(
    atStart ? 0 : (size.width - _button - child.width) / 2,
    // Its middle level with the button's. The bar's margin is above it.
    ui.lerpDouble(0, size.height - foldedBottom - foldedSize / 2 - child.height / 2 - barMargin / 2, _down)!,
  );

  @override
  bool shouldRelayout(_Reach old) => old.reach != reach || old.atStart != atStart;
}

/// The room above the bar.
const barMargin = 10.0;

/// The map screen's frame. Short messages ("No drinking water near here") come
/// up from the bottom edge: with the panel folded, above the search bar and
/// the round button rather than over them.
class MapFrame extends StatefulWidget {
  const MapFrame({super.key, required this.reach, required this.wide, required this.body});

  final BarReach reach;

  /// The panel and the search bar are beside the map.
  final bool wide;
  final Widget body;

  @override
  State<MapFrame> createState() => _MapFrameState();
}

class _MapFrameState extends State<MapFrame> {
  /// Changes only once the bar has arrived, never while it moves.
  bool _low = false;

  @override
  void initState() {
    super.initState();
    widget.reach.addListener(_onReach);
  }

  @override
  void dispose() {
    widget.reach.removeListener(_onReach);
    super.dispose();
  }

  void _onReach() {
    final low = switch (widget.reach.value) {
      >= 1 => true,
      <= 0 => false,
      _ => _low,
    };
    if (low != _low) setState(() => _low = low);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: _low && !widget.wide
          ? theme.copyWith(
              snackBarTheme: theme.snackBarTheme.copyWith(
                insetPadding: const EdgeInsets.fromLTRB(15, 5, 15, 10 + foldedBottom + foldedSize),
              ),
            )
          : theme,
      child: Scaffold(
        // The panel moves up for the keyboard; the map stays as it is.
        resizeToAvoidBottomInset: false,
        // Its own theme, which stays the same: nothing on the map is built
        // again for this.
        body: Theme(data: theme, child: widget.body),
      ),
    );
  }
}

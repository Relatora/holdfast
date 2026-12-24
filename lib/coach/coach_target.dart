import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Marks a control so the coach can point at it by name: the demo before a
/// drill, and "Show me" during one.
///
/// It draws nothing and changes nothing. Marking the real control, instead
/// of drawing a picture of it, is what keeps the demo true: when a button
/// moves, so does the finger.
class CoachTarget extends StatefulWidget {
  CoachTarget(String id, {super.key, this.over, required this.child}) : ids = [id];

  /// Goes by several names: any report of a kind, and this one report.
  const CoachTarget.named(this.ids, {super.key, this.over, required this.child});

  final List<String> ids;

  /// For a spot that takes no touches itself: the id of what lies under it
  /// and does.
  final String? over;

  final Widget child;

  @override
  State<CoachTarget> createState() => _CoachTargetState();
}

class _CoachTargetState extends State<CoachTarget> {
  /// Everything marked that is on a screen now, in the order it came.
  static final _mounted = <_CoachTargetState>[];

  @override
  void initState() {
    super.initState();
    _mounted.add(this);
  }

  @override
  void dispose() {
    _mounted.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Something marked, found where it can be touched.
class CoachSpot {
  CoachSpot._(this._state);

  final _CoachTargetState _state;

  /// Where it is now, on the whole screen. Null once it has gone.
  Rect? get rect => _rectOf(_state);

  /// Its context, to scroll it into view.
  BuildContext get context => _state.context;

  @override
  bool operator ==(Object other) => other is CoachSpot && identical(other._state, _state);

  @override
  int get hashCode => identityHashCode(_state);
}

Rect? _rectOf(_CoachTargetState state) {
  if (!state.mounted) return null;
  final box = state.context.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) return null;
  final rect = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
  return rect.isFinite ? rect : null;
}

/// What is marked [id] and could be touched this moment: not under a sheet,
/// not scrolled away, not on a panel that is folded. Of several, the first,
/// which in a list is the top one.
CoachSpot? findCoachSpot(String id) {
  for (final state in _CoachTargetState._mounted.toList()) {
    if (state.widget.ids.contains(id) && _reachable(state)) return CoachSpot._(state);
  }
  return null;
}

/// Whether something marked [id] is on the page in front, in sight or a
/// scroll away.
bool onCoachPage(String id) =>
    findCoachSpot(id) != null || _CoachTargetState._mounted.any((state) => _scrollsIntoView(state, id));

bool _scrollsIntoView(_CoachTargetState state, String id) =>
    state.widget.ids.contains(id) &&
    _rectOf(state) != null &&
    Scrollable.maybeOf(state.context) != null &&
    (ModalRoute.of(state.context)?.isCurrent ?? true);

/// Scrolls what is marked [id] into view, if it is on the page in front and
/// in something that scrolls. False when there is nothing to scroll to.
bool bringCoachSpot(String id, {Duration duration = const Duration(milliseconds: 300)}) {
  for (final state in _CoachTargetState._mounted.toList()) {
    if (!_scrollsIntoView(state, id)) continue;
    unawaited(Scrollable.ensureVisible(state.context, alignment: 0.5, duration: duration, curve: Curves.easeOutCubic));
    return true;
  }
  return false;
}

/// Asks the screen itself: does a touch on it arrive there? In the middle,
/// or else a bit higher, lower or to the left: the middle of a few lines of
/// text can be the gap between two of them.
bool _reachable(_CoachTargetState state) {
  final rect = _rectOf(state);
  if (rect == null) return false;
  return const [
    Offset(0.5, 0.5),
    Offset(0.5, 0.25),
    Offset(0.5, 0.75),
    Offset(0.1, 0.1),
  ].any((at) => _arrives(state, rect.topLeft + Offset(rect.width * at.dx, rect.height * at.dy)));
}

bool _arrives(_CoachTargetState state, Offset at) {
  final hit = HitTestResult();
  CoachBarrier._letThrough(() {
    WidgetsBinding.instance.hitTestInView(hit, at, View.of(state.context).viewId);
  });
  final own = state.context.findRenderObject();
  final over = switch (state.widget.over) {
    final id? =>
      _CoachTargetState._mounted.where((s) => s.widget.ids.contains(id)).lastOrNull?.context.findRenderObject(),
    null => null,
  };
  for (final entry in hit.path) {
    final target = entry.target;
    if (target is! RenderObject) continue;
    for (RenderObject? node = target; node != null; node = node.parent) {
      if (identical(node, own) || (over != null && identical(node, over))) return true;
    }
  }
  return false;
}

/// Touches the screen at [at], as a finger would: whatever is there reacts
/// the way it really does. [hold] is for how long, [by] how far it drags
/// meanwhile, and [secondary] makes it the right mouse button.
Future<void> coachTouch(
  BuildContext context,
  Offset at, {
  Duration hold = const Duration(milliseconds: 110),
  Offset by = Offset.zero,
  bool secondary = false,
}) async {
  final viewId = View.of(context).viewId;
  final pointer = ++_lastPointer;
  final binding = GestureBinding.instance;
  final kind = secondary ? PointerDeviceKind.mouse : PointerDeviceKind.touch;
  final buttons = secondary ? kSecondaryMouseButton : kPrimaryButton;
  CoachBarrier._letThrough(() {
    binding.handlePointerEvent(
      PointerDownEvent(viewId: viewId, pointer: pointer, position: at, kind: kind, buttons: buttons),
    );
  });
  // Where a touch goes is settled when it comes down, so the rest of it needs
  // no way through. It is always lifted, even if the page has gone.
  var here = at;
  if (by == Offset.zero) {
    await Future<void>.delayed(hold);
  } else {
    const moves = 30;
    for (var i = 1; i <= moves; i++) {
      await Future<void>.delayed(hold ~/ moves);
      final to = at + by * Curves.easeInOut.transform(i / moves);
      binding.handlePointerEvent(
        PointerMoveEvent(
          viewId: viewId,
          pointer: pointer,
          position: to,
          delta: to - here,
          kind: kind,
          buttons: buttons,
        ),
      );
      here = to;
    }
  }
  binding.handlePointerEvent(PointerUpEvent(viewId: viewId, pointer: pointer, position: here, kind: kind));
}

/// Far from the numbers real fingers get.
int _lastPointer = 1 << 20;

/// Keeps the player's own touches off what is under it while the coach is
/// showing something. The coach's touches pass.
class CoachBarrier extends LeafRenderObjectWidget {
  const CoachBarrier({super.key});

  static bool _open = false;

  static void _letThrough(VoidCallback touch) {
    _open = true;
    try {
      touch();
    } finally {
      _open = false;
    }
  }

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderCoachBarrier();
}

class _RenderCoachBarrier extends RenderBox {
  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  bool hitTestSelf(Offset position) => !CoachBarrier._open;
}

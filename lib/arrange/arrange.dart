/// Putting things in an order of your own: by dragging, with the arrow keys,
/// or with a screen reader's "move up" and "move down".
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// [all] in the order of [names], and what isn't in there after it.
List<T> arranged<T extends Enum>(List<T> all, List<String> names) {
  final known = all.asNameMap();
  return {for (final name in names) ?known[name], ...all}.toList();
}

/// [all] with the one at [from] moved to [to], as names to keep.
List<String> moved<T extends Enum>(List<T> all, int from, int to) {
  final order = [for (final one in all) one.name];
  return order..insert(to, order.removeAt(from));
}

/// The handle something is dragged by to another place in its list. With
/// the keyboard, the up and down arrows move it.
class Grip extends StatefulWidget {
  const Grip({
    super.key,
    required this.what,
    required this.index,
    required this.count,
    required this.onMove,
    this.color,
    this.focusColor,
  });

  final String what;
  final int index, count;

  /// From one index to another.
  final void Function(int from, int to) onMove;

  /// Of the handle, and of the ring round it when the keyboard is on it; the
  /// theme's when left out.
  final Color? color, focusColor;

  @override
  State<Grip> createState() => _GripState();
}

class _GripState extends State<Grip> {
  bool _focused = false;

  void _by(int step) {
    final to = widget.index + step;
    if (to >= 0 && to < widget.count) widget.onMove(widget.index, to);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _by(-1),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _by(1),
      },
      child: Focus(
        onFocusChange: (on) => setState(() => _focused = on),
        child: Semantics(
          container: true,
          label: 'Move ${widget.what}, ${widget.index + 1} of ${widget.count}. Drag, or use the up and down arrows',
          value: '${widget.index + 1}',
          increasedValue: '${widget.index}',
          decreasedValue: '${widget.index + 2}',
          onIncrease: () => _by(-1),
          onDecrease: () => _by(1),
          child: ReorderableDragStartListener(
            index: widget.index,
            child: MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: Container(
                width: 34,
                height: 44,
                decoration: _focused
                    ? BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: widget.focusColor ?? scheme.primary, width: 2),
                      )
                    : null,
                child: Icon(Icons.drag_indicator_rounded, size: 20, color: widget.color ?? scheme.onSurfaceVariant),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A list whose lines can be put in another order by their [Grip].
class ArrangedList extends StatelessWidget {
  const ArrangedList({super.key, required this.count, required this.onMove, required this.builder, this.lifted, this.scrolls = false});

  final int count;
  final void Function(int from, int to) onMove;
  final Widget Function(BuildContext context, int index) builder;

  /// Behind the row that is being moved; the theme's when left out.
  final Color? lifted;

  /// It fills the screen and scrolls, also when something is dragged to its
  /// edge. Otherwise it is part of something that does.
  final bool scrolls;

  @override
  Widget build(BuildContext context) => ReorderableListView.builder(
    shrinkWrap: !scrolls,
    physics: scrolls ? null : const NeverScrollableScrollPhysics(),
    buildDefaultDragHandles: false,
    itemCount: count,
    onReorderItem: onMove,
    itemBuilder: builder,
    // Lifted off the panel.
    proxyDecorator: (child, _, lift) => AnimatedBuilder(
      animation: lift,
      child: child,
      builder: (context, child) => Transform.scale(
        scale: 1 + 0.02 * lift.value,
        child: Material(
          color: lifted ?? Theme.of(context).colorScheme.surfaceContainerHigh,
          elevation: 10 * lift.value,
          borderRadius: BorderRadius.circular(10),
          child: child,
        ),
      ),
    ),
  );
}

/// The colours of the command centre's panels, and the small parts they
/// share.
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart' show AppTheme;
import '../theme/holdfast_colors.dart';

/// Derived from the controls that float on the map, so the centre is the
/// same instrument.
@immutable
class CentreLook {
  CentreLook._(HoldfastColors colors)
    : slab = colors.chrome,
      ink = colors.onChrome,
      raise = Color.lerp(colors.chrome, colors.onChrome, 0.07)!,
      line = Color.lerp(colors.chrome, colors.onChrome, 0.15)!,
      soft = Color.lerp(colors.chrome, colors.onChrome, 0.72)!,
      attention = colors.onField == HoldfastColors.night.onField ? colors.onChrome : colors.soon;

  factory CentreLook.of(BuildContext context) => CentreLook._(HoldfastColors.of(context));

  final Color slab, raise, ink, line, soft;

  /// For the one thing that has to be noticed.
  final Color attention;
}

/// The condensed face of the headlines, for titles and figures.
TextStyle condensed(double size, Color color, {double height = 1.05}) => TextStyle(
  fontFamily: AppTheme.displayFamily,
  fontWeight: FontWeight.w600,
  fontSize: size,
  height: height,
  color: color,
  fontFeatures: const [FontFeature.tabularFigures()],
);

/// A plain button on a panel.
class CentreButton extends StatelessWidget {
  const CentreButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.main = false,
    this.fill,
    this.ink,
    this.tooltip,
    this.iconOnly = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  /// The one to press.
  final bool main;

  /// Its colours, where they are not the panel's.
  final Color? fill, ink;
  final String? tooltip;
  final bool iconOnly;

  @override
  Widget build(BuildContext context) {
    final look = CentreLook.of(context);
    final style = FilledButton.styleFrom(
      backgroundColor: fill ?? (main ? look.ink : look.raise),
      foregroundColor: ink ?? (main ? look.slab : look.ink),
      padding: EdgeInsets.symmetric(horizontal: iconOnly ? 0 : 14),
      minimumSize: Size(iconOnly ? 42 : 0, 42),
      textStyle: const TextStyle(fontFamily: AppTheme.bodyFamily, fontSize: 15, fontWeight: FontWeight.w600),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      elevation: 0,
    );
    final button = icon == null
        ? FilledButton(onPressed: onPressed, style: style, child: Text(label))
        : iconOnly
        ? FilledButton(onPressed: onPressed, style: style, child: Icon(icon, size: 21, semanticLabel: label))
        : FilledButton.icon(onPressed: onPressed, style: style, icon: Icon(icon, size: 20), label: Text(label));
    final hint = tooltip ?? (iconOnly ? label : null);
    return hint == null ? button : Tooltip(message: hint, excludeFromSemantics: iconOnly, child: button);
  }
}

/// The handle something is dragged by to another place in its list. With
/// the keyboard, the up and down arrows move it.
class Grip extends StatefulWidget {
  const Grip({super.key, required this.what, required this.index, required this.count, required this.onMove});

  final String what;
  final int index, count;

  /// From one index to another.
  final void Function(int from, int to) onMove;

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
    final look = CentreLook.of(context);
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
                        border: Border.all(color: look.attention, width: 2),
                      )
                    : null,
                child: Icon(Icons.drag_indicator_rounded, size: 20, color: look.soft),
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
  const ArrangedList({super.key, required this.count, required this.onMove, required this.builder});

  final int count;
  final void Function(int from, int to) onMove;
  final Widget Function(BuildContext context, int index) builder;

  @override
  Widget build(BuildContext context) => ReorderableListView.builder(
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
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
          color: CentreLook.of(context).raise,
          elevation: 10 * lift.value,
          borderRadius: BorderRadius.circular(10),
          child: child,
        ),
      ),
    ),
  );
}

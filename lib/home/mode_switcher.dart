import 'package:material_ui/material_ui.dart';

/// The map screen's modes: what the top and bottom of the screen are for.
enum MapMode {
  /// Looking around: search, filters, status and the main actions.
  browse,

  /// Putting an incident under the pin.
  placing,

  /// A route on the map, before setting off.
  directions,

  /// Following a route, turn by turn.
  driving,
}

/// Swaps the controls at one edge of the map when the mode changes. The old
/// controls slide back towards their edge and fade as the new ones slide
/// out of it, so a mode change reads as one dock changing shape rather than
/// the screen being rebuilt.
///
/// [fromTop] is the edge the controls hang from. With [animate] false
/// (reduced motion, battery saver) the swap is instant.
class ModeSwitcher extends StatelessWidget {
  const ModeSwitcher({super.key, required this.mode, required this.fromTop, required this.animate, required this.child});

  /// Keys the swap: a new mode animates, the same mode just rebuilds.
  final Object mode;
  final bool fromTop;
  final bool animate;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: animate ? const Duration(milliseconds: 340) : Duration.zero,
      reverseDuration: animate ? const Duration(milliseconds: 200) : Duration.zero,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      // Both edges' controls stay pinned to their own edge while they swap.
      layoutBuilder: (current, previous) => Stack(
        alignment: fromTop ? Alignment.topCenter : Alignment.bottomCenter,
        children: [...previous, ?current],
      ),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween(begin: Offset(0, fromTop ? -0.35 : 0.35), end: Offset.zero).animate(animation),
          child: child,
        ),
      ),
      child: KeyedSubtree(key: ValueKey(mode), child: child),
    );
  }
}

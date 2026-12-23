import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'holdfast_colors.dart';

/// Shades of red for night vision. Bright stays bright, so white on a badge
/// still stands out from it.
const _toRed = [
  0.45, 0.45, 0.25, 0.0, 0.0, //
  0.04, 0.05, 0.02, 0.0, 0.0, //
  0.0, 0.0, 0.0, 0.0, 0.0, //
  0.0, 0.0, 0.0, 1.0, 0.0, //
];

/// Turns everything drawn through it to shades of red, for night vision:
/// the colours of hazards and readings are full of the blue and green that
/// undo the eyes' dark adaptation. Bright stays bright, so a danger area
/// still stands out from the ground.
///
/// For the map's layers. A page is mostly the theme's own red already, which
/// this would dim: use [nightSafe] there, on the colours that need it.
class NightFilter extends StatelessWidget {
  const NightFilter({super.key, required this.on, required this.child});
  final bool on;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      on ? ColorFiltered(colorFilter: const ColorFilter.matrix(_toRed), child: child) : child;
}

/// Whether the screen is in night vision's one red.
bool isNightVision(BuildContext context) => HoldfastColors.of(context).onField == HoldfastColors.night.onField;

/// [color] as it may be shown now: itself, or its shade of red in night
/// vision. For every colour that isn't from the theme, such as a hazard's.
Color nightSafe(BuildContext context, Color color) {
  if (!isNightVision(context)) return color;
  double row(int r) => math.min(1, _toRed[r] * color.r + _toRed[r + 1] * color.g + _toRed[r + 2] * color.b);
  return Color.from(alpha: color.a, red: row(0), green: row(5), blue: row(10));
}

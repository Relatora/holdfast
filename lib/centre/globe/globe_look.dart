/// The globe's colours in each look of the app.
library;

import 'package:material_ui/material_ui.dart';

import '../../theme/holdfast_colors.dart';
import '../world_event.dart';

enum GlobeLook {
  dusk(
    stage: Color(0xFF0A1A1E),
    stageGlow: Color(0xFF16323A),
    sea: Color(0xFF16424A),
    deep: Color(0xFF0C262C),
    land: Color(0xFF3F7A6C),
    coast: Color(0xFF7FB9A3),
    border: Color(0x8C0C262C),
    grid: Color(0x1AA6DCC2),
    ice: Color(0xE8CFE9EE),
    current: Color(0xD98FE6EE),
    dark: Color(0xFF030E14),
    darkness: 0.62,
    air: Color(0xFF78D2BE),
    ink: Color(0xFFEAF1EA),
    halo: Color(0xFF0A1A1E),
    smoke: Color(0xFFB9C4BF),
  ),
  day(
    stage: Color(0xFFB9D6D3),
    stageGlow: Color(0xFFC9E2DE),
    sea: Color(0xFFD9EBE6),
    deep: Color(0xFFA3CCC8),
    land: Color(0xFFFBFDF5),
    coast: Color(0xFF6B9B90),
    border: Color(0x6B48646A),
    grid: Color(0x1410262B),
    ice: Color(0xF27FC0E2),
    current: Color(0xD9136A8C),
    dark: Color(0xFF103A48),
    darkness: 0.42,
    air: Color(0xFFFFFFFF),
    ink: Color(0xFF10262B),
    halo: Color(0xFFFBFDF8),
    smoke: Color(0xFF53676A),
  ),

  /// Reds only, and few of them: night eyes take half an hour to come back.
  night(
    stage: Color(0xFF000000),
    stageGlow: Color(0xFF000000),
    sea: Color(0xFF0D0200),
    deep: Color(0xFF050000),
    land: Color(0xFF350A01),
    coast: Color(0xFF8A1C04),
    border: Color(0xB3000000),
    grid: Color(0x17FF320A),
    ice: Color(0xFF6B1603),
    current: Color(0xCCB82A08),
    dark: Color(0xFF000000),
    darkness: 0.6,
    air: Color(0xFFA01E05),
    ink: Color(0xFFFF4A24),
    halo: Color(0xFF000000),
    smoke: Color(0xFF8A1C04),
  );

  const GlobeLook({
    required this.stage,
    required this.stageGlow,
    required this.sea,
    required this.deep,
    required this.land,
    required this.coast,
    required this.border,
    required this.grid,
    required this.ice,
    required this.current,
    required this.dark,
    required this.darkness,
    required this.air,
    required this.ink,
    required this.halo,
    required this.smoke,
  });

  /// Behind the globe, and around it.
  final Color stage, stageGlow;
  final Color sea, deep, land, coast, border, grid;

  /// The sea where all of it is ice. It has to tell from the land too, which
  /// is pale itself in the light look.
  final Color ice;

  /// The lines of the water that moves.
  final Color current;

  /// The side of the world where it is night, and how strongly.
  final Color dark;
  final double darkness;

  /// The glow around the globe.
  final Color air;

  /// Names, and what keeps them readable.
  final Color ink, halo;
  final Color smoke;

  static GlobeLook of(BuildContext context) => HoldfastColors.of(context).onField == HoldfastColors.night.onField
      ? night
      : Theme.of(context).brightness == Brightness.light
      ? day
      : dusk;

  Color colorOf(WorldKind kind) => switch (this) {
    dusk => kind.onDark,
    day => kind.onLight,
    night => const Color(0xFFFF4A1C),
  };
}

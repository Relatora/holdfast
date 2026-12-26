/// The map's colours in each look, in one place: the basemap, and what is
/// drawn over it (your route, your position, names, the wind).
library;

import 'package:material_ui/material_ui.dart';

import '../theme/app_theme_mode.dart';

@immutable
class MapPalette {
  const MapPalette({
    required this.land,
    required this.water,
    required this.green,
    required this.building,
    required this.roads,
    required this.rail,
    required this.text,
    required this.halo,
    required this.ink,
    required this.route,
    required this.routeCasing,
    required this.slow,
    required this.standing,
    required this.slowCars,
    required this.standingCars,
  });

  final Color land, water, green, building;

  /// Highways, main roads, streets, then lanes and paths: brightest first,
  /// so the way out of town stands out at a glance.
  final List<Color> roads;

  final Color rail;

  /// Names, and the edge that keeps them readable over anything.
  final Color text, halo;

  /// Small marks: places, your position, the wind.
  final Color ink;

  final Color route, routeCasing;

  /// Your road where the traffic is slow, and where it stands.
  final Color slow, standing;

  /// The cars drawn on those.
  final Color slowCars, standingCars;

  /// The palette for a resolved mode (never [AppThemeMode.system]).
  static MapPalette of(AppThemeMode resolved) => switch (resolved) {
    AppThemeMode.light || AppThemeMode.system => day,
    AppThemeMode.dark => dusk,
    AppThemeMode.nightVision => night,
  };

  static const dusk = MapPalette(
    land: Color(0xFF16302F),
    water: Color(0xFF0A1C27),
    green: Color(0xFF1B3B33),
    building: Color(0xFF1C3837),
    roads: [Color(0xFF7D968F), Color(0xFF54716F), Color(0xFF3A5759), Color(0xFF294647)],
    rail: Color(0xFF35504F),
    text: Color(0xFFCFDCD2),
    halo: Color(0xFF12292B),
    ink: Color(0xFFEAF1EA),
    route: Color(0xFFFFF3C4),
    routeCasing: Color(0xFF0A1A1E),
    slow: Color(0xFFF2A33A),
    standing: Color(0xFFE5483B),
    slowCars: Color(0xFF0A1A1E),
    standingCars: Color(0xFF0A1A1E),
  );

  static const day = MapPalette(
    land: Color(0xFFDBE4D6),
    water: Color(0xFF8FBCCB),
    green: Color(0xFFB9D1AB),
    building: Color(0xFFCDD8CA),
    roads: [Color(0xFFF7D98A), Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0xFFEFF3EA)],
    rail: Color(0xFFA9B8B0),
    text: Color(0xFF294349),
    halo: Color(0xFFE6EDE1),
    ink: Color(0xFF10262B),
    route: Color(0xFF17434F),
    routeCasing: Color(0xFFFFFFFF),
    slow: Color(0xFFE08A00),
    standing: Color(0xFFC4201A),
    slowCars: Color(0xFF10262B),
    standingCars: Color(0xFFFFFFFF),
  );

  /// Reds only: any blue or green would undo the eyes' dark adaptation.
  static const night = MapPalette(
    land: Color(0xFF000000),
    water: Color(0xFF170200),
    green: Color(0xFF070000),
    building: Color(0xFF0D0100),
    roads: [Color(0xFF8A1500), Color(0xFF5E0E00), Color(0xFF420A00), Color(0xFF2B0600)],
    rail: Color(0xFF260500),
    text: Color(0xFFC41C00),
    halo: Color(0xFF000000),
    ink: Color(0xFFFF2200),
    route: Color(0xFFFF2200),
    routeCasing: Color(0xFF000000),
    slow: Color(0xFF6B1000),
    standing: Color(0xFF3D0900),
    slowCars: Color(0xFFFF2200),
    standingCars: Color(0xFFFF2200),
  );
}

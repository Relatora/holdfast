import 'package:material_ui/material_ui.dart';

import '../map/map_palette.dart';
import '../outlook/outlook.dart';

/// The colours Material has no role for: the panel that answers "am I
/// safe?", the dark controls that float on the map, and the map itself.
///
/// The panel is the app's warning light. Its whole field takes the colour
/// of the answer, so the state reads from across a room, before the words.
@immutable
class HoldfastColors extends ThemeExtension<HoldfastColors> {
  const HoldfastColors({
    required this.chrome,
    required this.onChrome,
    required this.clear,
    required this.soon,
    required this.now,
    required this.onField,
    required this.map,
  });

  /// Search, menus and round buttons over the map, and what is on them.
  final Color chrome, onChrome;

  /// The panel's field: nothing reaches you, something will, it has.
  final Color clear, soon, now;

  /// Text on any of the three, and the fill of the main button there.
  final Color onField;

  final MapPalette map;

  Color field(OutlookState state) => switch (state) {
    OutlookState.clear => clear,
    OutlookState.soon => soon,
    OutlookState.now => now,
  };

  /// Text on a button filled with [onField]. It is the field's own colour,
  /// as if the button were cut out of the panel; in night vision the fields
  /// are too close to black to read, and black itself is right.
  Color onAction(OutlookState state) => onField == night.onField ? Colors.black : field(state);

  /// The same look with the panel in the colour of the controls on the map.
  /// For a panel full of hazard pictures: those are small scenes, dark with
  /// a bright rim, and on a warning colour they look stuck on. Night vision
  /// is dark all over already.
  HoldfastColors get forPictures => onField == night.onField
      ? this
      : HoldfastColors(
          chrome: chrome,
          onChrome: onChrome,
          clear: chrome,
          soon: chrome,
          now: chrome,
          onField: onChrome,
          map: map,
        );

  static HoldfastColors of(BuildContext context) => Theme.of(context).extension<HoldfastColors>() ?? dusk;

  static const dusk = HoldfastColors(
    chrome: Color(0xFF0F2227),
    onChrome: Color(0xFFEAF1EA),
    clear: Color(0xFFA6DCC2),
    soon: Color(0xFFFFB627),
    now: Color(0xFFFF6F52),
    onField: Color(0xFF0D2024),
    map: MapPalette.dusk,
  );

  static const day = HoldfastColors(
    chrome: Color(0xFFFBFDF8),
    onChrome: Color(0xFF10262B),
    clear: Color(0xFF7CCFA8),
    soon: Color(0xFFFFB627),
    now: Color(0xFFFF6A4A),
    onField: Color(0xFF0D2024),
    map: MapPalette.day,
  );

  /// Reds only. The fields differ in how dark they are, and the words and
  /// the dial carry the rest: a bright field would cost you your night eyes.
  static const night = HoldfastColors(
    chrome: Color(0xFF000000),
    onChrome: Color(0xFFFF2200),
    clear: Color(0xFF000000),
    soon: Color(0xFF1C0400),
    now: Color(0xFF3D0900),
    onField: Color(0xFFFF2200),
    map: MapPalette.night,
  );

  @override
  HoldfastColors copyWith() => this;

  /// Fades between looks with the rest of the theme. The map can't fade (it
  /// is made of drawn tiles), so it switches half way.
  @override
  HoldfastColors lerp(HoldfastColors? other, double t) {
    if (other == null || identical(this, other)) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return HoldfastColors(
      chrome: mix(chrome, other.chrome),
      onChrome: mix(onChrome, other.onChrome),
      clear: mix(clear, other.clear),
      soon: mix(soon, other.soon),
      now: mix(now, other.now),
      onField: mix(onField, other.onField),
      map: t < 0.5 ? map : other.map,
    );
  }
}

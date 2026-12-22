import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../settings/app_settings.dart';
import 'app_theme_mode.dart';
import 'motion.dart';
import 'theme_reveal.dart';

/// The concrete palette a mode resolves to on this device right now.
/// [AppThemeMode.system] becomes light or dark depending on the OS.
AppThemeMode resolveThemeMode(AppThemeMode mode, Brightness platformBrightness) {
  if (mode != AppThemeMode.system) return mode;
  return platformBrightness == Brightness.dark ? AppThemeMode.dark : AppThemeMode.light;
}

/// Light → dark → night vision → light. Starting from "system" moves on from
/// whatever system currently looks like, so the first tap always changes
/// something visible.
AppThemeMode nextThemeMode(AppThemeMode current, Brightness platformBrightness) {
  return switch (resolveThemeMode(current, platformBrightness)) {
    AppThemeMode.light => AppThemeMode.dark,
    AppThemeMode.dark => AppThemeMode.nightVision,
    _ => AppThemeMode.light,
  };
}

/// Changes the theme with the circular reveal, starting at [origin].
Future<void> switchTheme(BuildContext context, AppThemeMode mode, Offset origin) {
  final settings = context.read<AppSettings>();
  return ThemeReveal.of(context)
      .reveal(origin: origin, animate: Motion.enabledNow(context), applyChange: () => settings.themeMode = mode);
}

IconData themeIcon(AppThemeMode mode) => switch (mode) {
  AppThemeMode.light => Icons.light_mode_rounded,
  AppThemeMode.dark => Icons.dark_mode_rounded,
  AppThemeMode.nightVision => Icons.visibility_rounded,
  AppThemeMode.system => Icons.brightness_auto_rounded,
};

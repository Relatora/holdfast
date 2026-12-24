import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../hazards/hazard_repository.dart';
import '../coach/coach_target.dart';
import '../settings/app_settings.dart';
import '../theme/app_theme_mode.dart';
import '../theme/holdfast_colors.dart';
import '../theme/switch_theme.dart';
import 'map_overlays.dart' show syncStatus;

/// Everything that isn't needed in the first minute of an emergency, behind
/// one button in the search bar: the look, maps, reports, training,
/// settings, and how syncing is going.
///
/// A dot on the button says something in here is waiting.
class MapMenuButton extends StatelessWidget {
  const MapMenuButton({
    super.key,
    required this.mapStatus,
    required this.updates,
    required this.sync,
    required this.controller,
    required this.hazards,
    this.distant = 0,
    this.unsent = 0,
    required this.filtered,
    required this.onMyMaps,
    required this.onMaps,
    required this.onHazards,
    required this.onSettings,
    this.onTraining,
  });

  /// Which map is on screen, from `regionStatus`.
  final (IconData, String) mapStatus;

  /// Map updates waiting.
  final int updates;
  final SyncStatus sync;

  /// How many hazards the map shows, and whether a filter hides others.
  final int hazards;

  /// So that the home screen can close the menu when Back is pressed.
  final MenuController controller;

  /// Earthquakes, eruptions and wildfires on the map that are too far off to count among
  /// [hazards].
  final int distant;

  /// The line under "Hazards". It never says fewer are on the map than are.
  @visibleForTesting
  static String hazardCount(int hazards, int distant) {
    if (distant == 0) return hazards == 0 ? 'None on the map' : '$hazards on the map';
    return hazards == 0 ? 'Only $distant far away' : '$hazards, plus $distant far away';
  }

  /// Reports made here that nobody else has yet.
  final int unsent;

  final bool filtered;

  final VoidCallback onMyMaps, onMaps, onHazards, onSettings;

  /// Null inside a drill.
  final VoidCallback? onTraining;

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final (syncIcon, syncText, syncColor) = syncStatus(sync, scheme, waiting: unsent);
    final waiting = updates > 0 || sync == SyncStatus.offline;
    Widget item(IconData icon, String title, String? subtitle, VoidCallback? onPressed, {Color? color}) =>
        MenuItemButton(
          onPressed: onPressed,
          leadingIcon: Icon(icon, color: color ?? colors.onChrome),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 210, maxWidth: 280),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: colors.onChrome),
                ),
                if (subtitle != null)
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, height: 1.2, color: colors.onChrome.withValues(alpha: 0.78)),
                  ),
              ],
            ),
          ),
        );

    return MenuAnchor(
      controller: controller,
      alignmentOffset: const Offset(0, 6),
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(colors.chrome),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 6)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: scheme.outlineVariant),
          ),
        ),
      ),
      // Back closes the menu instead of leaving the app with it still open.
      // The home screen decides what Back means, and closes [controller].
      builder: (context, menu, _) => PopScope(
        canPop: !menu.isOpen,
        child: CoachTarget('menu', child: IconButton(
          tooltip: waiting ? 'Menu, something is waiting' : 'Menu',
          iconSize: 26,
          color: colors.onChrome,
          constraints: const BoxConstraints.tightFor(width: 52, height: 52),
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          icon: Badge(isLabelVisible: waiting, smallSize: 9, child: const Icon(Icons.menu_rounded)),
        )),
      ),
      menuChildren: [
        const _Looks(),
        item(mapStatus.$1, 'My maps', mapStatus.$2, onMyMaps),
        item(Icons.layers_rounded, 'Get and update maps', null, onMaps),
        CoachTarget(
          'menu.hazards',
          child: item(
            Icons.warning_amber_rounded,
            filtered ? 'Hazards (filtered)' : 'Hazards',
            hazardCount(hazards, distant),
            onHazards,
          ),
        ),
        if (onTraining != null) item(Icons.school_rounded, 'Training', 'Practise with pretend emergencies', onTraining),
        item(Icons.tune_rounded, 'Settings', null, onSettings),
        // Not a button: just how things stand.
        Semantics(
          label: syncText,
          excludeSemantics: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(syncIcon, size: 20, color: syncColor ?? colors.onChrome),
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 240),
                  child: Text(syncText, style: TextStyle(fontSize: 14, color: colors.onChrome)),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// The four looks in a row, one tap each. The menu stays open, so you can
/// see the map change behind it.
class _Looks extends StatelessWidget {
  const _Looks();

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    final current = context.select<AppSettings, AppThemeMode>((s) => s.themeMode);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final mode in AppThemeMode.values)
            Builder(
              builder: (button) => IconButton(
                tooltip: '${mode.label}: ${mode.description}',
                isSelected: mode == current,
                constraints: const BoxConstraints.tightFor(width: 60, height: 48),
                style: IconButton.styleFrom(
                  foregroundColor: mode == current ? colors.chrome : colors.onChrome,
                  backgroundColor: mode == current ? colors.onChrome : null,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () {
                  final box = button.findRenderObject()! as RenderBox;
                  switchTheme(context, mode, box.localToGlobal(box.size.center(Offset.zero)));
                },
                icon: Icon(themeIcon(mode)),
              ),
            ),
        ],
      ),
    );
  }
}

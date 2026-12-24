/// The bar along the top of the command centre: which view is in front, the
/// things you may have to do in a hurry, and the search.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../brand/holdfast_mark.dart';
import '../settings/app_settings.dart';
import '../theme/app_theme.dart' show AppTheme;
import '../theme/app_theme_mode.dart';
import '../theme/switch_theme.dart';
import 'centre_look.dart';
import 'home_link.dart';
import 'world_event.dart' show utcClock;

typedef CentreTool = ({HomeAction action, IconData icon, String label, String hint});

/// In the order they matter.
const List<CentreTool> centreTools = [
  (action: HomeAction.report, icon: Icons.add_alert_rounded, label: 'Report', hint: 'Report a hazard where you are (R)'),
  (action: HomeAction.nearest, icon: Icons.radar_rounded, label: 'Nearest', hint: 'The nearest hospital, water, shelter and more'),
  (action: HomeAction.wayOut, icon: Icons.logout_rounded, label: 'Way out', hint: 'The way out of the hazards around you'),
  (action: HomeAction.directions, icon: Icons.directions_rounded, label: 'Directions', hint: 'Find a place and how to get there'),
  (action: HomeAction.hazards, icon: Icons.warning_amber_rounded, label: 'Hazards', hint: 'Everything reported around you'),
  (action: HomeAction.maps, icon: Icons.download_rounded, label: 'Maps', hint: 'Get and update maps'),
  (action: HomeAction.training, icon: Icons.school_rounded, label: 'Training', hint: 'Practise with pretend emergencies'),
  (action: HomeAction.settings, icon: Icons.tune_rounded, label: 'Settings', hint: 'How Holdfast works for you'),
];

class CentreBar extends StatelessWidget {
  const CentreBar({
    super.key,
    required this.world,
    required this.onView,
    required this.onHome,
    required this.onAct,
    required this.onFind,
  });

  static const height = 60.0;

  /// The world is in front, rather than the map.
  final bool world;
  final ValueChanged<bool> onView;

  /// Back to the whole world.
  final VoidCallback onHome;
  final ValueChanged<HomeAction> onAct;
  final VoidCallback onFind;

  @override
  // It keeps its height, and words larger than this don't fit in that.
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(maxScaleFactor: 1.25, child: Builder(builder: _bar));

  Widget _bar(BuildContext context) {
    final look = CentreLook.of(context);
    // Larger words leave less room, as a smaller window does.
    final width = MediaQuery.sizeOf(context).width / (MediaQuery.textScalerOf(context).scale(16) / 16);
    final mode = context.select<AppSettings, AppThemeMode>((s) => s.themeMode);
    // Names beside the pictures, as far as there is room: first what you may
    // need in a hurry.
    final named = width >= 1540
        ? centreTools.length
        : width >= 1320
        ? 4
        : 0;
    return Material(
      color: look.slab,
      child: Container(
        height: height,
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: look.line))),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            Tooltip(
              message: 'The whole world',
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: onHome,
                child: Padding(
                  padding: const EdgeInsets.all(5),
                  child: Row(
                    children: [
                      const HoldfastMark(size: 34),
                      const SizedBox(width: 8),
                      Text('Holdfast', style: condensed(26, look.ink)),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            _Views(world: world, onView: onView),
            const SizedBox(width: 14),
            for (final (i, tool) in centreTools.indexed)
              Tooltip(
                message: tool.hint,
                child: i < named
                    ? TextButton.icon(
                        onPressed: () => onAct(tool.action),
                        style: TextButton.styleFrom(
                          foregroundColor: look.ink,
                          padding: const EdgeInsets.symmetric(horizontal: 11),
                          minimumSize: const Size(0, 42),
                          textStyle: const TextStyle(
                            fontFamily: AppTheme.bodyFamily,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        icon: Icon(tool.icon, size: 20),
                        label: Text(tool.label),
                      )
                    : IconButton(
                        onPressed: () => onAct(tool.action),
                        color: look.ink,
                        iconSize: 22,
                        constraints: const BoxConstraints.tightFor(width: 42, height: 42),
                        padding: EdgeInsets.zero,
                        icon: Icon(tool.icon, semanticLabel: tool.label),
                      ),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Material(
                    color: look.raise,
                    borderRadius: BorderRadius.circular(10),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: onFind,
                      child: SizedBox(
                        height: 42,
                        child: Row(
                          children: [
                            const SizedBox(width: 12),
                            Icon(Icons.search_rounded, size: 20, color: look.soft),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Search the world',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 15, color: look.soft),
                              ),
                            ),
                            if (width >= 1280)
                              Text('Ctrl K', style: TextStyle(fontSize: 13, color: look.soft)),
                            const SizedBox(width: 12),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Builder(
              builder: (button) => IconButton(
                tooltip: 'Look: ${mode.label}',
                color: look.ink,
                onPressed: () {
                  final box = button.findRenderObject()! as RenderBox;
                  final next = nextThemeMode(mode, MediaQuery.platformBrightnessOf(context));
                  unawaited(switchTheme(context, next, box.localToGlobal(box.size.center(Offset.zero))));
                },
                icon: Icon(themeIcon(mode)),
              ),
            ),
            const SizedBox(width: 6),
            const _Clock(),
          ],
        ),
      ),
    );
  }
}

/// The two views, with the light sliding from one to the other.
class _Views extends StatelessWidget {
  const _Views({required this.world, required this.onView});
  final bool world;
  final ValueChanged<bool> onView;

  static const _width = 98.0;

  @override
  Widget build(BuildContext context) {
    final look = CentreLook.of(context);
    Widget side(String name, bool value) => Semantics(
      button: true,
      selected: world == value,
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: () => onView(value),
        child: SizedBox(
          width: _width,
          height: 36,
          child: Center(
            child: AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 260),
              style: TextStyle(
                fontFamily: AppTheme.bodyFamily,
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: world == value ? look.slab : look.ink,
              ),
              child: Text(name),
            ),
          ),
        ),
      ),
    );
    return Material(
      color: look.raise,
      borderRadius: BorderRadius.circular(11),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Stack(
          children: [
            AnimatedPositioned(
              duration: const Duration(milliseconds: 320),
              curve: Curves.easeOutCubic,
              left: world ? 0 : _width,
              width: _width,
              top: 0,
              bottom: 0,
              child: DecoratedBox(
                decoration: BoxDecoration(color: look.ink, borderRadius: BorderRadius.circular(9)),
              ),
            ),
            Row(children: [side('The world', true), side('My area', false)]),
          ],
        ),
      ),
    );
  }
}

/// The time here, and the time the world's events go by.
class _Clock extends StatefulWidget {
  const _Clock();

  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock> {
  late final Timer _tick = Timer.periodic(const Duration(seconds: 5), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final look = CentreLook.of(context), now = DateTime.now();
    final here = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(now),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(here, style: condensed(21, look.ink)),
        Text('${utcClock(now)} UTC', style: TextStyle(fontSize: 12, color: look.soft)),
      ],
    );
  }
}

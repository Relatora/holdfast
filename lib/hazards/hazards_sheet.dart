import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../arrange/arrange.dart';
import '../arrange/arrange_screens.dart';
import '../centre/outages_view.dart';
import '../centre/world_event.dart';
import '../centre/world_lines.dart';
import '../map/hazard_marker.dart';
import '../outlook/outlook.dart';
import '../coach/coach_target.dart';
import '../map/scenes/hazard_scene.dart';
import '../platform/feel.dart';
import '../pois/poi.dart' show formatDistance;
import 'same_event.dart';
import '../settings/app_settings.dart';
import '../theme/night_filter.dart';
import '../training/training_hooks.dart';
import '../weather/weather_service.dart';
import '../weather/weather_view.dart';
import 'effects/distant.dart';
import 'hazard.dart';
import 'hazard_details.dart';
import 'hazard_engine.dart';
import 'hazard_filter.dart';
import 'hazard_repository.dart';

/// The Hazards list: every active report around [from], with category
/// chips that shortlist what the map shows (remembered between sessions)
/// and a choice of order. Returns the hazard tapped, if any, once the
/// sheet has closed, so the caller can open its details without two
/// sheets fighting over the same moment.
///
/// [about] is the place the panel speaks of: what reaches it is listed
/// whatever the filter. [weather] adds a line on the weather alerts at that place: whether there
/// are any, and whether anybody has looked.
Future<Hazard?> showHazardsSheet(
  BuildContext context, {
  required LatLng from,
  LatLng? about,
  (WeatherAlerts, LatLng)? weather,
}) {
  return showModalBottomSheet<Hazard>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _HazardsSheet(from: from, about: about ?? from, weather: weather),
  );
}

class _HazardsSheet extends StatefulWidget {
  const _HazardsSheet({required this.from, required this.about, this.weather});

  final LatLng from, about;
  final (WeatherAlerts, LatLng)? weather;

  @override
  State<_HazardsSheet> createState() => _HazardsSheetState();
}

class _HazardsSheetState extends State<_HazardsSheet> {
  HazardSort _drillSort = HazardSort.nearest;

  /// Earthquakes from the other side of the world, which would otherwise
  /// bury the hazards that matter here.
  bool _withDistant = false;

  /// Tapping a category while everything is shown starts a shortlist of
  /// just that one; after that, taps add and remove. Emptying the
  /// shortlist means "show all" again.
  void _toggle(AppSettings settings, HazardCategory category) {
    final shown = settings.hazardCategories;
    if (shown.isEmpty) {
      settings.hazardCategories = {category};
    } else if (shown.contains(category)) {
      settings.hazardCategories = shown..remove(category);
    } else {
      settings.hazardCategories = shown..add(category);
    }
    TrainingHooks.report(FilteredHazards(settings.hazardCategories));
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final repo = context.watch<HazardRepository>();
    final theme = Theme.of(context);
    final shown = settings.hazardCategories;
    // Drills show it the way they speak of it.
    final order = repo.isSandbox ? HazardCategory.values : arranged(HazardCategory.values, settings.hazardOrder);
    final sort = repo.isSandbox ? _drillSort : settings.hazardSort;

    bool distant(Hazard h) => isDistant(h, widget.from.latitude, widget.from.longitude);
    final everywhere = [
      for (final h in repo.hazards)
        if (repo.shows(h, showUnverified: settings.showUnverifiedHazards)) h,
    ];
    final active = [
      for (final h in everywhere)
        if (_withDistant || !distant(h)) h,
    ];
    // What the panel warns of is what its sentence opens this list for.
    final warned = shown.isEmpty
        ? const <String>{}
        : outlookFor(widget.about, everywhere, now: DateTime.now()).warnedOf;
    bool passes(Hazard h) => passesFilter(h, shown, mine: repo.isMine(h), warned: warned.contains(h.id));
    final far = [
      for (final h in everywhere)
        if (passes(h) && distant(h)) h,
    ];
    final counts = countByCategory(active);
    final listed = sortHazards(
      active.where(passes),
      sort,
      latitude: widget.from.latitude,
      longitude: widget.from.longitude,
      order: order,
    );

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
            child: Row(
              children: [
                Expanded(child: Text('Hazards (${listed.length})', style: theme.textTheme.titleLarge)),
                if (shown.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => settings.hazardCategories = {},
                    icon: const Icon(Icons.select_all_rounded),
                    label: const Text('Show all'),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                FilterChip(
                  label: const Text('All'),
                  selected: shown.isEmpty,
                  onSelected: (_) => settings.hazardCategories = {},
                ),
                for (final category in order)
                  if (category != HazardCategory.other || counts.containsKey(category))
                    CoachTarget(
                      'filter.${category.name}',
                      child: FilterChip(
                        avatar: Icon(category.icon, size: 18),
                        label: Text('${category.label}${counts[category] != null ? ' · ${counts[category]}' : ''}'),
                        selected: shown.contains(category),
                        onSelected: (_) => _toggle(settings, category),
                      ),
                    ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Text(
              shown.isEmpty
                  ? 'Showing every category.'
                  : 'The map shows only these categories, your own reports and what reaches you. '
                        'Directions still avoid every hazard.',
              style: theme.textTheme.bodySmall,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Wrap(
              spacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final s in HazardSort.values)
                  if (s != HazardSort.mine || !repo.isSandbox)
                    ChoiceChip(
                      label: Text(s.label),
                      selected: s == sort,
                      onSelected: (_) => repo.isSandbox ? setState(() => _drillSort = s) : settings.hazardSort = s,
                    ),
                if (sort == HazardSort.mine)
                  TextButton.icon(
                    onPressed: () => openScreen(context, const ArrangeHazardsScreen()),
                    icon: const Icon(Icons.swap_vert_rounded),
                    label: const Text('Arrange'),
                  ),
              ],
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 16),
              children: [
                if (widget.weather case (final alerts, final place))
                  ListenableBuilder(
                    listenable: alerts,
                    builder: (context, _) => ListTile(
                      leading: const Icon(Icons.thunderstorm_rounded),
                      title: const Text('Weather alerts'),
                      subtitle: Text(weatherStatus(alerts, place, DateTime.now())),
                      trailing: alerts.weatherAt(place).isEmpty ? null : const Icon(Icons.chevron_right_rounded),
                      onTap: alerts.weatherAt(place).isEmpty ? null : () => showWeatherSheet(context, alerts, place),
                    ),
                  ),
                if (widget.weather case (final alerts, final place)
                    when alerts.emergenciesCheckedAt(place).check != AlertCheck.outside)
                  ListenableBuilder(
                    listenable: alerts,
                    builder: (context, _) {
                      final open = alerts.emergenciesAt(place).isEmpty
                          ? null
                          : () => showWeatherSheet(context, alerts, place);
                      return ListTile(
                        leading: const Icon(Icons.campaign_rounded),
                        title: const Text('Emergency alerts'),
                        subtitle: Text(emergencyStatus(alerts, place, DateTime.now())),
                        trailing: open == null ? null : const Icon(Icons.chevron_right_rounded),
                        onTap: open,
                      );
                    },
                  ),
                if (widget.weather case (final alerts, final place))
                  StationsTile(weather: alerts, place: place, elsewhere: !repo.isSandbox),
                if (widget.weather case (WeatherAlerts(:final solar?) && final alerts, final place))
                  ListenableBuilder(
                    listenable: alerts,
                    // What it means here comes first; elsewhere there is the
                    // week to look back on.
                    builder: (context, _) => WithWorld(
                      builder: (context, feed) {
                        final here = solar.at(place).isNotEmpty;
                        final week = !repo.isSandbox && hasLooked(feed?.picture, WorldKind.solar);
                        return ListTile(
                          leading: const Icon(Icons.flare_rounded),
                          title: const Text('Solar storms'),
                          subtitle: Text(sunStatus(solar, place, DateTime.now())),
                          trailing: here || week ? const Icon(Icons.chevron_right_rounded) : null,
                          onTap: here
                              ? () => showWeatherSheet(context, alerts, place)
                              : week
                              ? () => showWorldSheet(context, feed!, WorldKind.solar)
                              : null,
                        );
                      },
                    ),
                  ),
                if (widget.weather != null && !repo.isSandbox) ...const [
                  TsunamiTile(),
                  WeatherElsewhereTile(),
                  OutagesTile(),
                ],
                if (far.isNotEmpty)
                  FeltSwitchTile(
                    dense: true,
                    value: _withDistant,
                    onChanged: (on) => setState(() => _withDistant = on),
                    title: Text(describeDistant(far)),
                    subtitle: Text(describeDistantRule(far)),
                  ),
                if (listed.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      active.isEmpty ? 'No active hazards reported.' : 'No hazards in the chosen categories.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                for (final hazard in listed)
                  ListTile(
                    leading: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        // Still: a list is read, and there may be hundreds.
                        HazardScene(hazard.type, size: 40, night: isNightVision(context)),
                        Positioned(right: -4, top: -4, child: HazardStatusBadge(repo.assess(hazard).status, size: 20)),
                      ],
                    ),
                    title: Text([hazard.label, ?hazard.quake?.label.toLowerCase()].join(', ')),
                    subtitle: Text(
                      [
                        ?hazard.wildfire?.size,
                        ?hazard.wildfire?.control,
                        ?switch (hazard.eruption?.ash) {
                          final ash? => sentenceCase(ash),
                          _ => null,
                        },
                        if (hazard.wildfire == null && hazard.eruption?.ash == null)
                          '${hazard.severity.label} severity',
                        switch (repo.assess(hazard).status) {
                          HazardStatus.verified => hazard.official ? 'official' : 'confirmed',
                          HazardStatus.disputed => 'disputed',
                          _ => 'not confirmed yet',
                        },
                        if (hazard.others.isNotEmpty) '${hazard.reports.length} reports',
                        if (repo.isMine(hazard)) 'your report',
                      ].join(' · '),
                    ),
                    trailing: Text(
                      formatDistance(metersToNearest(hazard, widget.from.latitude, widget.from.longitude)),
                    ),
                    onTap: () => Navigator.pop(context, hazard),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

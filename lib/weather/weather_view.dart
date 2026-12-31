import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../deck/answer_deck.dart';
import '../coach/coach_target.dart';
import 'solar_storm.dart';
import 'solar_service.dart';
import '../hazards/hazard_details.dart' show sentenceCase;
import '../navigation/drive_view.dart' show formatClock;
import '../outlook/outlook_text.dart' show formatSince;
import '../theme/holdfast_colors.dart';
import '../warning/warning_view.dart';
import 'weather_alert.dart';
import 'weather_service.dart';

IconData alertIcon(WeatherAlert alert) {
  // There is "ice" in "911 service" too.
  final name = alert.name.toLowerCase().replaceAll('service', '');
  bool about(List<String> words) => words.any(name.contains);
  return switch (null) {
    _ when alert.solar => Icons.flare_rounded,
    _ when alert.nuclear => Icons.factory_rounded,
    _ when about(['civil', 'emergency', 'evacuation', 'shelter in place', 'nuclear', 'radiolog', 'outage']) =>
      Icons.campaign_rounded,
    _ when about(['tornado', 'hurricane', 'tropical']) => Icons.tornado_rounded,
    _ when about(['flood', 'surf', 'surge', 'tsunami', 'rip current']) => Icons.flood_rounded,
    _ when about(['fire', 'red flag']) => Icons.local_fire_department_rounded,
    _ when about(['snow', 'winter', 'blizzard', 'ice', 'freez', 'frost', 'cold', 'squall']) => Icons.ac_unit_rounded,
    _ when about(['heat']) => Icons.thermostat_rounded,
    _ when about(['fog', 'smoke', 'dust']) => Icons.foggy,
    _ when about(['thunder', 'rain']) => Icons.thunderstorm_rounded,
    _ when about(['wind', 'gale']) => Icons.air_rounded,
    _ => Icons.campaign_rounded,
  };
}

/// The lines about the weather on the Home panel: every alert but the one
/// in the headline, [leading]. More than two are counted instead of listed.
class WeatherNotes extends StatelessWidget {
  const WeatherNotes({
    super.key,
    required this.alerts,
    required this.now,
    required this.onOpen,
    this.leading,
    this.age,
    this.warned,
  });

  /// The one the warning on the screen is about, if it is about one of these.
  final WeatherAlert? warned;

  final List<WeatherAlert> alerts;
  final WeatherAlert? leading;
  final DateTime now;
  final VoidCallback onOpen;

  /// How long ago they were checked, when that is too long to pass over.
  final Duration? age;

  @override
  Widget build(BuildContext context) {
    final rest = [
      for (final a in alerts)
        if (!identical(a, leading)) a,
    ];
    final listed = rest.length > 2 ? rest.take(1) : rest;
    return Column(
      children: [
        for (final a in listed)
          WarnedLine(
            on: a.key == warned?.key,
            child: DeckNote(
              icon: alertIcon(a),
              text: '${a.name} ${alertHours(a, now, (t) => formatClock(context, t))}',
              action: 'More',
              onAction: onOpen,
            ),
          ),
        if (rest.length > listed.length)
          WarnedLine(
            on: warned != null && listed.every((a) => a.key != warned?.key),
            child: DeckNote(
              icon: Icons.campaign_rounded,
              text:
                  '${rest.length - listed.length} more '
                  '${rest.skip(listed.length).any((a) => a.solar || a.nuclear || a.emergency) ? '' : 'weather '}alerts',
              action: 'See all',
              onAction: onOpen,
            ),
          ),
        if (age case final age? when alerts.isNotEmpty)
          DeckNote(icon: Icons.history_rounded, text: 'Weather alerts last checked ${formatSince(age)}'),
      ],
    );
  }
}

/// Where the alerts hold, for those that come with an outline. A thin line
/// and next to no fill: it can be a whole county, with everything that
/// matters more drawn inside it.
Widget alertAreaLayer(BuildContext context, List<WeatherAlert> alerts) {
  final colors = HoldfastColors.of(context);
  return IgnorePointer(
    child: PolygonLayer(
      polygons: [
        // The gravest last, on top.
        for (final a in alerts.reversed)
          if (!a.name.toLowerCase().contains('statement'))
            for (final ring in a.rings)
              if (switch (a.level) {
                    AlertLevel.act => colors.now,
                    AlertLevel.serious => colors.soon,
                    AlertLevel.note => Theme.of(context).colorScheme.onSurfaceVariant,
                  }
                  case final color)
                Polygon(
                  points: ring,
                  color: color.withValues(alpha: a.level.turnsPanel ? 0.08 : 0.03),
                  borderColor: color.withValues(alpha: a.level.turnsPanel ? 0.9 : 0.55),
                  borderStrokeWidth: a.level.turnsPanel ? 2.5 : 1.5,
                  pattern: StrokePattern.dashed(segments: const [14, 7]),
                ),
      ],
    ),
  );
}

/// "None here. Checked 4 min ago.": what the hazard list says about them.
/// No alerts and no answer look the same on the map, and are not.
String weatherStatus(WeatherAlerts weather, LatLng place, DateTime now) {
  if (!weather.settings.weatherAlerts) return 'Off in Settings.';
  if (weather.checkedAt(place).check == AlertCheck.outside) return 'Only for Canada and the United States so far.';
  return _status(weather, weather.weatherAt(place), weather.checkedAt(place), now);
}

/// The same about nuclear power stations: from the American weather service
/// for its side of the border, and from Alert Ready for Canada's. Near the
/// border it takes both to say that there is nothing.
String nuclearStatus(WeatherAlerts weather, LatLng place, DateTime now) {
  if (!weather.settings.nuclearAlerts) return 'Off in Settings.';
  final checked = weather.checkedAt(place, nuclear: true);
  if (checked.check == AlertCheck.outside) return 'Only for Canada and the United States so far.';
  return _status(weather, weather.nuclearAt(place), checked, now);
}

/// The same about Canada's other emergencies.
String emergencyStatus(WeatherAlerts weather, LatLng place, DateTime now) {
  if (!weather.settings.weatherAlerts) return 'Off in Settings, with the weather alerts.';
  // Which side of the border this is isn't known.
  final border = WeatherService.sourcesFor(place).length > 1;
  return _status(
    weather,
    weather.emergenciesAt(place),
    weather.emergenciesCheckedAt(place),
    now,
    none: border ? 'None here from Canada.' : 'None here.',
  );
}

String _status(
  WeatherAlerts weather,
  List<WeatherAlert> found,
  ({AlertCheck check, DateTime? at}) checked,
  DateTime now, {
  String none = 'None here.',
}) {
  final (:check, :at) = checked;
  final what = switch (found.length) {
    0 when check == AlertCheck.known => none,
    0 => null,
    1 => '${found.first.name}.',
    final n => '${found.first.name}, and ${n - 1} more.',
  };
  return [
    ?what,
    if (at != null)
      '${check == AlertCheck.known ? 'Checked' : 'Last checked'} ${formatSince(now.difference(at))}.'
    else
      'Not checked yet.',
    if (check == AlertCheck.unknown && !weather.gate.online) 'That needs a connection.',
  ].join(' ');
}

/// The same about the sun: "Quiet for the next three days. Checked 4 min ago."
String sunStatus(SolarStorms solar, LatLng place, DateTime now) {
  if (!solar.settings.solarAlerts) return 'Off in Settings.';
  final forecast = solar.forecast, at = solar.checkedAt;
  return [
    solarStatus(forecast, solar.at(place)),
    if (forecast != null && at != null) 'Checked ${formatSince(now.difference(at))}.',
    if (forecast == null && !solar.gate.online) 'That needs a connection.',
  ].join(' ');
}

Future<void> showWeatherSheet(BuildContext context, WeatherAlerts weather, LatLng place) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (context) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
    child: ListenableBuilder(
      listenable: weather,
      builder: (context, _) => WeatherSheet(weather: weather, place: place, now: DateTime.now()),
    ),
  ),
);

/// Every alert at a place, in the words of whoever issued it: a part for the
/// weather, one for nuclear power stations, one for Canada's other emergencies
/// and one for the sun.
class WeatherSheet extends StatelessWidget {
  const WeatherSheet({super.key, required this.weather, required this.place, required this.now});

  final WeatherAlerts weather;
  final LatLng place;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final alerts = weather.at(place);
    final sources = {for (final a in alerts) a.source};
    List<Widget> part(String title, String status, Iterable<WeatherAlert> its) => [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 2),
        child: Text(title, style: theme.textTheme.titleLarge),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: Text(status, style: quiet),
      ),
      for (final alert in its)
        _AlertTile(
          key: ValueKey('${alert.key}${alert.from}'),
          alert: alert,
          now: now,
          // The gravest of all, whichever part it is in.
          open: identical(alert, alerts.first),
        ),
    ];
    final inPlants = alerts.where((a) => a.nuclear);
    final nuclear = part('Nuclear power stations', nuclearStatus(weather, place, now), inPlants);
    final emergencies = alerts.where((a) => a.emergency);
    final emergency = weather.emergenciesCheckedAt(place).check == AlertCheck.outside && emergencies.isEmpty
        ? const <Widget>[]
        : part('Emergency alerts', emergencyStatus(weather, place, now), emergencies);
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        // Before the rain when there is one, and after it on every other day.
        if (inPlants.isNotEmpty) ...nuclear,
        if (emergencies.isNotEmpty) ...emergency,
        ...part(
          'Weather alerts',
          weatherStatus(weather, place, now),
          alerts.where((a) => !a.nuclear && !a.solar && !a.emergency),
        ),
        if (emergencies.isEmpty) ...emergency,
        if (inPlants.isEmpty) ...nuclear,
        if (weather.solar case final solar?)
          ...part('Solar storms', sunStatus(solar, place, now), alerts.where((a) => a.solar)),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Text(
            'An alert covers a whole county or zone, so it can be worse or milder where you are. Holdfast only checks '
            'while it is open, once every five minutes, so your phone\'s own emergency alerts are faster: leave '
            'them on.',
            style: quiet,
          ),
        ),
        if (sources.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
            child: Text('Data source: ${sources.map((s) => s.credit).join(', and ')}.', style: quiet),
          ),
      ],
    );
  }
}

class _AlertTile extends StatelessWidget {
  const _AlertTile({super.key, required this.alert, required this.now, required this.open});

  final WeatherAlert alert;
  final DateTime now;
  final bool open;

  /// The US service names every county: a few are enough to know it's yours.
  static String _shortArea(String area) {
    final names = area.split(', ');
    return names.length <= 4 ? area : '${names.take(3).join(', ')} and ${names.length - 3} more';
  }

  Future<void> _openSource(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final opened = await launchUrl(
      Uri.parse(alert.source.url),
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (!opened) messenger?.showSnackBar(SnackBar(content: Text("Couldn't open ${alert.source.site}.")));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = HoldfastColors.of(context);
    final grave = alert.level.turnsPanel;
    final heading = theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700);
    return ExpansionTile(
      initiallyExpanded: open,
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      childrenPadding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      shape: const Border(),
      leading: CircleAvatar(
        backgroundColor: switch (alert.level) {
          AlertLevel.act => colors.now,
          AlertLevel.serious => colors.soon,
          AlertLevel.note => theme.colorScheme.surfaceContainerHighest,
        },
        child: Icon(alertIcon(alert), size: 20, color: grave ? colors.onField : theme.colorScheme.onSurface),
      ),
      title: Text(alert.name, style: theme.textTheme.titleMedium),
      subtitle: Text(
        [
          sentenceCase(alertHours(alert, now, (t) => formatClock(context, t))),
          if (alert.area.isNotEmpty) _shortArea(alert.area),
        ].join('\n'),
      ),
      children: [
        if (alert.advice.isNotEmpty) ...[
          CoachTarget(
            'alert.advice',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('What to do', style: heading),
                const SizedBox(height: 2),
                SelectableText(alert.advice),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (alert.text.isNotEmpty) ...[
          if (alert.advice.isNotEmpty) Text('What to expect', style: heading),
          const SizedBox(height: 2),
          SelectableText(alert.text),
          const SizedBox(height: 6),
        ],
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => _openSource(context),
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: Text('Open ${alert.source.site}'),
          ),
        ),
      ],
    );
  }
}

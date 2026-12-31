/// What is going on elsewhere in the world, for the Hazards list: a line for
/// each kind, and a page behind it with the week.
///
/// None of it is a hazard of its own there. Those are what warnings and
/// directions come from; this is for looking at, and says whose word it is.
library;

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../weather/weather_service.dart';
import '../weather/weather_view.dart' show showWeatherSheet;
import 'world_event.dart';
import 'world_feed.dart';

/// The events of [kind] in [picture], those going on first, then the gravest
/// and then the latest.
List<WorldEvent> eventsOf(WorldPicture? picture, WorldKind kind) =>
    [
      for (final e in picture?.events ?? const <WorldEvent>[])
        if (e.kind == kind) e,
    ]..sort(
      (a, b) => (a.till == null) != (b.till == null)
          ? (a.till == null ? -1 : 1)
          : b.level != a.level && a.till == null
          ? b.level - a.level
          : b.from.compareTo(a.from),
    );

/// Whether anybody has looked at [kind] for [picture]: the server may leave
/// it out, or only just have started. "None" is only said after that.
bool hasLooked(WorldPicture? picture, WorldKind kind) =>
    picture?.sources.any((s) => s.kinds.contains(kind) && s.ok != null) ?? false;

/// "No warnings out for the Pacific, the Caribbean or North America. Checked 2
/// minutes ago", or the gravest there is. How old that is always goes with
/// it: here an hour matters.
String tsunamiStatus(WorldPicture? picture, DateTime now) {
  final checked = picture?.sources.where((s) => s.kinds.contains(WorldKind.tsunami)).firstOrNull?.ok;
  if (checked == null) return 'Not known yet';
  final on = [
    for (final e in eventsOf(picture, WorldKind.tsunami))
      if (e.till == null) e,
  ];
  final age = now.difference(checked), fresh = age < const Duration(minutes: 20);
  return [
    switch (on) {
      [] => fresh ? 'No warnings out for the Pacific, the Caribbean or North America' : 'There were no warnings out',
      [final only] => only.title,
      _ => '${on.first.title}, and ${on.length - 1} more',
    },
    '${fresh ? 'Checked' : 'Last checked'} ${ago(age).toLowerCase()}',
  ].join('. ');
}

/// "26 areas around the world, 3 at the highest level. Checked 4 minutes ago".
///
/// It comes from more than one source. The age is that of the oldest, and while
/// one of them hasn't answered yet, none found doesn't mean there are none.
String elsewhereStatus(WorldPicture? picture, DateTime now) {
  final sources = [...?picture?.sources.where((s) => s.kinds.contains(WorldKind.weather))];
  final answers = [for (final s in sources) ?s.ok]..sort();
  final areas = weatherElsewhere(picture), grave = areas.where((e) => e.level == 3).length;
  if (answers.isEmpty || areas.isEmpty && answers.length < sources.length) return 'Not known yet';
  final age = now.difference(answers.first);
  return [
    switch (areas.length) {
      0 => 'No official warnings that we know of',
      1 => 'One area in the world',
      final n => '$n areas around the world',
    },
    if (grave > 0) ', $grave at the highest level',
    '. ${age < const Duration(minutes: 40) ? 'Checked' : 'Last checked'} ${ago(age).toLowerCase()}',
  ].join();
}

/// Every mark made of official weather alerts, the floods as well.
List<WorldEvent> weatherElsewhere(WorldPicture? picture) =>
    [...eventsOf(picture, WorldKind.weather), ...eventsOf(picture, WorldKind.flood).where((e) => e.alerts > 0)]
      ..sort((a, b) => b.level != a.level ? b.level - a.level : b.alerts - a.alerts);

/// "No warnings out in the United States. Checked 2 minutes ago", or what
/// there is. Which country that is about always goes with it: for all others
/// nobody has looked.
String stationsStatus(WorldPicture? picture, DateTime now) {
  final checked = picture?.sources.where((s) => s.kinds.contains(WorldKind.nuclear)).firstOrNull?.ok;
  if (checked == null) return 'Not known yet. Only for the United States so far';
  final on = eventsOf(picture, WorldKind.nuclear);
  final age = now.difference(checked), fresh = age < const Duration(minutes: 20);
  return [
    switch (on) {
      [] => fresh ? 'No warnings out in the United States' : 'There were no warnings out in the United States',
      [final only] => only.title,
      _ => '${on.first.title}, and ${on.length - 1} more',
    },
    '${fresh ? 'Checked' : 'Last checked'} ${ago(age).toLowerCase()}',
  ].join('. ');
}

/// Nuclear power stations in trouble, in the Hazards list: one whose warning
/// holds at [place] first, and else those elsewhere, which a drill has none
/// of.
class StationsTile extends StatelessWidget {
  const StationsTile({super.key, required this.weather, required this.place, this.elsewhere = true});

  final WeatherAlerts weather;
  final LatLng place;
  final bool elsewhere;

  @override
  Widget build(BuildContext context) => WithWorld(
    builder: (context, feed) => ListenableBuilder(
      listenable: weather,
      builder: (context, _) {
        final picture = elsewhere ? feed?.picture : null, now = DateTime.now();
        final here = weather.nuclearAt(place).firstOrNull;
        final known = hasLooked(picture, WorldKind.nuclear);
        final on = here != null || eventsOf(picture, WorldKind.nuclear).isNotEmpty;
        return ListTile(
          leading: Icon(WorldKind.nuclear.icon, color: on ? Theme.of(context).colorScheme.error : null),
          title: Text(WorldKind.nuclear.plural),
          subtitle: Text(
            here != null
                ? '${here.name} for this place'
                : elsewhere
                ? stationsStatus(picture, now)
                : 'None here',
          ),
          trailing: here != null || known ? const Icon(Icons.chevron_right_rounded) : null,
          onTap: here != null
              ? () => showWeatherSheet(context, weather, place)
              : known
              ? () => showWorldSheet(context, feed!, WorldKind.nuclear)
              : null,
        );
      },
    ),
  );
}

/// Severe weather away from here, in the Hazards list.
class WeatherElsewhereTile extends StatelessWidget {
  const WeatherElsewhereTile({super.key});

  @override
  Widget build(BuildContext context) => WithWorld(
    builder: (context, feed) {
      if (feed == null) return const SizedBox.shrink();
      final known = hasLooked(feed.picture, WorldKind.weather);
      return ListTile(
        leading: Icon(WorldKind.weather.icon),
        title: const Text('Severe weather elsewhere'),
        subtitle: Text(elsewhereStatus(feed.picture, DateTime.now())),
        trailing: known ? const Icon(Icons.chevron_right_rounded) : null,
        onTap: known ? () => showWorldSheet(context, feed, WorldKind.weather) : null,
      );
    },
  );
}

/// Tsunami warnings in the Hazards list.
class TsunamiTile extends StatelessWidget {
  const TsunamiTile({super.key});

  @override
  Widget build(BuildContext context) => WithWorld(
    builder: (context, feed) {
      if (feed == null) return const SizedBox.shrink();
      final known = hasLooked(feed.picture, WorldKind.tsunami), now = DateTime.now();
      final on = eventsOf(feed.picture, WorldKind.tsunami).any((e) => e.till == null);
      return ListTile(
        leading: Icon(WorldKind.tsunami.icon, color: on ? Theme.of(context).colorScheme.error : null),
        title: const Text('Tsunamis'),
        subtitle: Text(tsunamiStatus(feed.picture, now)),
        trailing: known ? const Icon(Icons.chevron_right_rounded) : null,
        onTap: known ? () => showWorldSheet(context, feed, WorldKind.tsunami) : null,
      );
    },
  );
}

/// Keeps the picture of the world fresh while it is on screen, and builds
/// from it. Builds from null where the app has no such picture.
class WithWorld extends StatefulWidget {
  const WithWorld({super.key, required this.builder});

  final Widget Function(BuildContext context, WorldFeed? feed) builder;

  @override
  State<WithWorld> createState() => _WithWorldState();
}

class _WithWorldState extends State<WithWorld> {
  late final WorldFeed? _feed = context.read<WorldFeed?>();

  @override
  void initState() {
    super.initState();
    _feed?.look();
  }

  @override
  void dispose() {
    _feed?.lookAway();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => switch (_feed) {
    null => widget.builder(context, null),
    final feed => ListenableBuilder(listenable: feed, builder: (context, _) => widget.builder(context, feed)),
  };
}

/// Shows [WorldSheet], up to date for as long as it is open.
Future<void> showWorldSheet(BuildContext context, WorldFeed feed, WorldKind kind) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (context) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
    child: ListenableBuilder(
      listenable: feed,
      builder: (context, _) => WorldSheet(kind: kind, picture: feed.picture!, now: DateTime.now()),
    ),
  ),
);

/// Every event of a kind that is going on, or was this week.
class WorldSheet extends StatelessWidget {
  const WorldSheet({super.key, required this.kind, required this.picture, required this.now});

  final WorldKind kind;
  final WorldPicture picture;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), quiet = theme.colorScheme.onSurfaceVariant;
    final events = kind == WorldKind.weather ? weatherElsewhere(picture) : eventsOf(picture, kind);
    final old = now.difference(picture.now);
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      children: [
        Text(kind.plural, style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        if (old > const Duration(minutes: 20))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('This is how it was ${ago(old).toLowerCase()}. A newer answer needs a connection.'),
          ),
        if (events.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(_none)),
        for (final e in events)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(e.kind.icon, color: e.till == null ? theme.colorScheme.primary : quiet),
            title: Text(e.title),
            subtitle: Text('${e.detail}.\n${e.when(now)}${_over(e)}'),
          ),
        const SizedBox(height: 8),
        Text(_about, style: theme.textTheme.bodyMedium?.copyWith(color: quiet)),
        const SizedBox(height: 12),
        for (final source in picture.sources)
          if (source.kinds.contains(kind))
            Text(
              'Source: ${source.name}. '
              '${source.ok == null ? 'No answer yet' : 'Checked ${ago(now.difference(source.ok!)).toLowerCase()}'}.',
              style: theme.textTheme.bodySmall?.copyWith(color: quiet),
            ),
      ],
    );
  }

  static String _over(WorldEvent e) => e.till == null ? '' : ', until ${dayAndMonth(e.till!)} ${utcClock(e.till!)} UTC';

  String get _none => switch (kind) {
    WorldKind.solar => 'No solar storm in the past week.',
    WorldKind.tsunami => 'No warnings in the past week.',
    WorldKind.weather => 'No alerts for severe weather right now.',
    WorldKind.nuclear => 'No warnings in the United States right now. Nobody has looked anywhere else.',
    WorldKind.iceberg => 'No word on any right now.',
    _ => 'None in the past week, as far as we know.',
  };

  String get _about => switch (kind) {
    WorldKind.solar =>
      'Graded by NOAA from G1, a few times a month, to G5, once in many years. Solar storms can’t hurt you. They '
          'upset power lines, GPS and long-range radio, most of all far from the equator. What one means where you '
          'are is in the Hazards list.',
    WorldKind.weather =>
      'Official warnings of severe weather from the national weather services, with those close together counted as '
          'one. Not every country shares its warnings, so no mark doesn’t mean no danger. For Canada and the United '
          'States, the alerts for where you are, in full, are under Weather alerts.',
    WorldKind.tsunami =>
      'Strong or long shaking by the sea is the warning: go to high ground at once, and don’t wait for a message.\n\n'
          'These come from the two US centres, which watch the Pacific, the Caribbean and North America. The Indian '
          'Ocean, the Mediterranean and the North-East Atlantic have centres of their own, and are not here. Holdfast '
          'only checks while it is open, so sirens and your phone’s own alerts come first.',
    WorldKind.nuclear =>
      '${kind.advice}\n\nThis page and the globe only have the United States. Canada’s warnings are read as well, for '
          'where you are and where you look on the map. About every other country Holdfast knows nothing, so go by '
          'sirens, the radio and your phone’s own alerts. The American ones come from the authorities around a plant, '
          'through the National Weather Service. Warnings of radiation are here too. On the globe the mark is in the '
          'middle of the warned area, not on the plant.',
    WorldKind.eruption =>
      '${kind.advice}\n\nNew eruptions are here within the hour, from the ash warnings to aircraft. Those that have gone '
          'on for months or years come from the Smithsonian, which confirms them by hand some weeks later.',
    WorldKind.iceberg =>
      '${kind.advice}\n\nThe U.S. National Ice Center goes through the satellite pictures and names those that are at '
          'least 19 km long or 69 km² large. The Arctic has icebergs too, off Greenland and Newfoundland, but smaller '
          'ones, which are not here.',
    _ => kind.advice,
  };
}

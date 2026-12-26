/// What is going on elsewhere in the world, for the Hazards list: a line for
/// each kind, and a page behind it with the week.
///
/// None of it is a hazard of its own there. Those are what warnings and
/// directions come from; this is for looking at, and says whose word it is.
library;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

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
    final events = eventsOf(picture, kind), old = now.difference(picture.now);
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
            leading: Icon(kind.icon, color: e.till == null ? theme.colorScheme.primary : quiet),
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
    _ => 'None in the past week, as far as we know.',
  };

  String get _about => switch (kind) {
    WorldKind.solar =>
      'Graded by NOAA from G1, a few times a month, to G5, once in many years. Solar storms can’t hurt you. They '
          'upset power lines, GPS and long-range radio, most of all far from the equator. What one means where you '
          'are is in the Hazards list.',
    _ => kind.advice,
  };
}

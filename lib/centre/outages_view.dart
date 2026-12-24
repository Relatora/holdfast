/// Countries that are off the internet, for the Hazards list.
///
/// Not hazards of their own there: an outage is a whole country and not a
/// spot, and nobody should be warned away from it. It is one line of the
/// list, and a page behind it.
library;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../credits/ripe_credit.dart';
import 'world_event.dart';
import 'world_feed.dart';

/// The outages in [picture], those going on first and then the latest.
List<WorldEvent> outagesIn(WorldPicture picture) =>
    [
      for (final e in picture.events)
        if (e.kind == WorldKind.outage) e,
    ]..sort(
      (a, b) => (a.till == null) != (b.till == null)
          ? (a.till == null ? -1 : 1)
          : b.level != a.level && a.till == null
          ? b.level - a.level
          : b.from.compareTo(a.from),
    );

/// Whether anybody has looked at outages for [picture]: the server may leave
/// them out, or only just have started.
bool _looked(WorldPicture? picture) =>
    picture?.sources.any((s) => s.kinds.contains(WorldKind.outage) && s.ok != null) ?? false;

/// "None as far as we know", "Syria and Iraq", "Syria, Iraq and 3 more", and
/// how old that is when it isn't fresh.
String outageStatus(WorldPicture? picture, DateTime now) {
  if (!_looked(picture)) return 'Not known yet';
  final names = [
    for (final e in outagesIn(picture!))
      if (e.till == null) e.name,
  ];
  final says = switch (names) {
    [] => 'No country is cut off, as far as we know',
    [final only] => only,
    [final one, final two] => '$one and $two',
    _ => '${names[0]}, ${names[1]} and ${names.length - 2} more',
  };
  final age = now.difference(picture.now);
  return age > const Duration(minutes: 20) ? '$says. As it was ${ago(age).toLowerCase()}' : says;
}

/// The line in the Hazards list. While it is on screen the picture of the
/// world is kept fresh.
class OutagesTile extends StatefulWidget {
  const OutagesTile({super.key});

  @override
  State<OutagesTile> createState() => _OutagesTileState();
}

class _OutagesTileState extends State<OutagesTile> {
  late final WorldFeed? _feed = context.read<WorldFeed?>();

  /// The command centre may be looking already, and goes on doing so.
  late final bool _wasWatched = _feed?.watched ?? true;

  @override
  void initState() {
    super.initState();
    if (!_wasWatched) _feed!.watched = true;
  }

  @override
  void dispose() {
    if (!_wasWatched) _feed!.watched = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final feed = _feed;
    if (feed == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: feed,
      builder: (context, _) {
        final known = _looked(feed.picture);
        return ListTile(
          leading: const Icon(Icons.wifi_off_rounded),
          title: const Text('Internet outages'),
          subtitle: Text(outageStatus(feed.picture, DateTime.now())),
          trailing: known ? const Icon(Icons.chevron_right_rounded) : null,
          onTap: known ? () => showOutagesSheet(context, feed) : null,
        );
      },
    );
  }
}

Future<void> showOutagesSheet(BuildContext context, WorldFeed feed) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (context) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
    child: ListenableBuilder(
      listenable: feed,
      builder: (context, _) => OutagesSheet(picture: feed.picture!, now: DateTime.now()),
    ),
  ),
);

/// Every country that is, or this week was, off the internet.
class OutagesSheet extends StatelessWidget {
  const OutagesSheet({super.key, required this.picture, required this.now});

  final WorldPicture picture;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final outages = outagesIn(picture);
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      children: [
        Text('Internet outages', style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        if (outages.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('No country has dropped off the internet in the past week, as far as we know.'),
          ),
        for (final e in outages)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              e.till == null ? Icons.wifi_off_rounded : Icons.wifi_rounded,
              color: e.till == null ? theme.colorScheme.primary : null,
            ),
            title: Text(e.name),
            subtitle: Text(
              '${e.detail}. ${e.when(now)}${e.till == null ? '' : ', lasted ${_length(e.till!.difference(e.from))}'}.',
            ),
          ),
        const SizedBox(height: 8),
        Text(
          'Shows whole countries and their large providers dropping off. It can’t see one town, slow connections, or '
          'mobile internet that is switched off on its own. If yours is out, report “No internet”.',
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        const RipeCredit(),
      ],
    );
  }

  static String _length(Duration d) => switch (d) {
    _ when d.inHours < 1 => '${d.inMinutes} minutes',
    _ when d.inHours >= 48 => '${d.inDays} days',
    _ when d.inMinutes % 60 == 0 => '${d.inHours} h',
    _ => '${d.inHours} h ${d.inMinutes % 60} min',
  };
}

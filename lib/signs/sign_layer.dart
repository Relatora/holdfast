/// The traffic lights and stop signs that people have added, on the map and up
/// close.
library;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../hazards/hazard_repository.dart';
import '../navigation/road_sign_view.dart';
import '../routing/road_signs.dart';
import '../platform/feel.dart';
import 'added_sign.dart';
import 'junction.dart';

/// Each sign on its post. A stop sign stands where its drivers wait for it, so
/// that those of one junction don't cover each other.
class AddedSignLayer extends StatelessWidget {
  const AddedSignLayer({super.key, required this.signs, required this.zoom, required this.onTap});
  final List<SignSpot> signs;
  final double zoom;
  final ValueChanged<SignSpot> onTap;

  /// From here on streets are more than lines.
  static const fromZoom = 15.5;

  static LatLng placeOf(SignSpot spot) => switch (spot.way) {
    final way? => const Distance().offset(spot.at, 16, (way + 180) % 360),
    null => spot.at,
  };

  @override
  Widget build(BuildContext context) => zoom < fromZoom || signs.isEmpty
      ? const SizedBox.shrink()
      : MarkerLayer(
          rotate: true,
          markers: [
            for (final spot in signs)
              Marker(
                point: placeOf(spot),
                // Room for a finger around it.
                width: 48,
                height: RoadSignMarker.size.height,
                alignment: Alignment.topCenter,
                child: Semantics(
                  button: true,
                  label: spot.isShared ? 'added by drivers' : 'added by you',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      Feel.tap();
                      onTap(spot);
                    },
                    child: Center(child: RoadSignMarker(spot.sign)),
                  ),
                ),
              ),
          ],
        );
}

/// What was picked in [showAddSignSheet].
typedef SignChoice = ({RoadSign sign, List<int> ways});

/// "Which sign is missing at Front Street and George Street?" Lights are one
/// tap. Of a stop sign it asks for whom: most junctions have one for some and
/// none for the others.
Future<SignChoice?> showAddSignSheet(BuildContext context, Junction junction, {required bool Function(RoadSign, int?) known}) =>
    showModalBottomSheet<SignChoice>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _AddSignSheet(junction: junction, known: known),
    );

class _AddSignSheet extends StatefulWidget {
  const _AddSignSheet({required this.junction, required this.known});
  final Junction junction;
  final bool Function(RoadSign sign, int? way) known;

  @override
  State<_AddSignSheet> createState() => _AddSignSheetState();
}

class _AddSignSheetState extends State<_AddSignSheet> {
  bool _stop = false;
  final _ways = <int>{};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), quiet = theme.colorScheme.onSurfaceVariant;
    final approaches = widget.junction.approaches;
    final open = [for (final a in approaches) if (!widget.known(RoadSign.stop, a.way)) a];
    final hasLight = widget.known(RoadSign.light, null);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_stop ? 'Who has to stop?' : 'Which sign is missing?', style: theme.textTheme.titleLarge),
            const SizedBox(height: 2),
            Text('At ${widget.junction.name}', style: theme.textTheme.bodyMedium?.copyWith(color: quiet)),
            const SizedBox(height: 14),
            if (!_stop)
              Row(
                spacing: 10,
                children: [
                  for (final (sign, has, press) in [
                    (RoadSign.light, hasLight, () => Navigator.pop(context, (sign: RoadSign.light, ways: const <int>[]))),
                    (RoadSign.stop, open.isEmpty, () => setState(() => _stop = true)),
                  ])
                    Expanded(child: _SignTile(sign: sign, onTap: has ? null : press)),
                ],
              )
            else ...[
              for (final a in approaches)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: !open.contains(a) || _ways.contains(a.way),
                  onChanged: open.contains(a)
                      ? (on) => setState(() => on ?? false ? _ways.add(a.way) : _ways.remove(a.way))
                      : null,
                  title: Text('Going ${a.direction}'),
                  subtitle: Text([?a.road, if (!open.contains(a)) 'on the map already'].join(', ')),
                ),
              const SizedBox(height: 10),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: _ways.isEmpty
                    ? null
                    : () => Navigator.pop(context, (sign: RoadSign.stop, ways: _ways.toList())),
                child: Text(_ways.length > 1 ? 'Add ${_ways.length} stop signs' : 'Add the stop sign'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SignTile extends StatelessWidget {
  const _SignTile({required this.sign, required this.onTap});
  final RoadSign sign;

  /// Null when the map has it already.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: Material(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Opacity(
            opacity: onTap == null ? 0.6 : 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 16),
              child: Column(
                children: [
                  ExcludeSemantics(child: RoadSignMarker(sign)),
                  const SizedBox(height: 10),
                  Text(sign.label, textAlign: TextAlign.center, style: theme.textTheme.titleSmall),
                  if (onTap == null)
                    Text('On the map already', textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A sign that was added: by whom, and how to take it away.
Future<void> showAddedSignSheet(BuildContext context, SignSpot spot, HazardRepository repo) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (context) {
    final theme = Theme.of(context), mine = spot.isFrom(repo.deviceId), others = spot.people - (mine ? 1 : 0);
    final messenger = ScaffoldMessenger.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              spacing: 16,
              children: [
                ExcludeSemantics(child: RoadSignMarker(spot.sign)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(spot.sign.label, style: theme.textTheme.titleLarge),
                      if (spot.way case final way?) Text('For traffic going ${Approach(way, null).direction}'),
                      Text(
                        switch ((mine, others)) {
                          (true, 0) => 'You added it. Others get it once a second person adds it.',
                          (true, 1) => 'You and one other person added it. Everybody has it now.',
                          (true, final n) => 'You and $n other people added it. Everybody has it now.',
                          (false, final n) => 'Added by $n people who drive here.',
                        },
                        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: () {
                Navigator.pop(context);
                repo.voteSign(spot.id, there: false);
                // Not after the one that says it was added: its Undo is another.
                messenger.removeCurrentSnackBar();
                messenger.showSnackBar(
                  SnackBar(
                    persist: false,
                    content: Text(mine ? 'Taken back.' : 'Off your map. For everybody once a second person says so.'),
                    action: SnackBarAction(label: 'Undo', onPressed: () => repo.voteSign(spot.id, there: true)),
                  ),
                );
              },
              child: Text(mine ? 'Take it back' : 'It isn\'t there'),
            ),
          ],
        ),
      ),
    );
  },
);

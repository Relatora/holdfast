/// The two orders people can set for themselves: the report buttons, and the
/// kinds in the Hazards list. Each is a screen to itself, so that nothing
/// can move while it is being used.
///
/// The orders are for finding things. What is warned of first is not theirs
/// to change.
library;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../hazards/hazard.dart';
import '../hazards/hazard_filter.dart';
import '../map/hazard_marker.dart';
import '../map/scenes/hazard_scene.dart';
import '../placement/place_flow.dart';
import '../platform/feel.dart';
import '../settings/app_settings.dart';
import '../theme/night_filter.dart';
import 'arrange.dart';

/// Opens [screen] over this one.
void openScreen(BuildContext context, Widget screen) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

/// The report buttons.
class ArrangeReportsScreen extends StatefulWidget {
  const ArrangeReportsScreen({super.key});

  @override
  State<ArrangeReportsScreen> createState() => _ArrangeReportsScreenState();
}

class _ArrangeReportsScreenState extends State<ArrangeReportsScreen> {
  bool _driving = false;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>(), night = isNightVision(context);
    // Undo has to put back this one, whichever is showing by then.
    final driving = _driving, order = driving ? settings.drivingReportOrder : settings.reportOrder;
    void keep(List<String> names) => driving ? settings.drivingReportOrder = names : settings.reportOrder = names;
    final kinds = reportKinds(driving: driving, order: order);
    return _ArrangeScreen(
      title: 'Report buttons',
      about: 'The first $firstTiles are what you see when you press Report. The rest are one tap further, under More.',
      top: SegmentedButton<bool>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: false, label: Text('Usually')),
          ButtonSegment(value: true, label: Text('While driving')),
        ],
        selected: {driving},
        onSelectionChanged: (s) => setState(() => _driving = s.first),
      ),
      // A different list, not the same one in another order.
      listKey: ValueKey(driving),
      usual: order.isEmpty,
      onUsual: () => keep(const []),
      onUndo: () => keep(order),
      names: [for (final k in kinds) k.type.name],
      onOrder: keep,
      labels: [for (final k in kinds) k.short],
      pictures: [for (final k in kinds) HazardScene(k.type, size: 36, night: night)],
      headings: const {0: 'First screen', firstTiles: 'Under More'},
    );
  }
}

/// The kinds in the Hazards list.
class ArrangeHazardsScreen extends StatelessWidget {
  const ArrangeHazardsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>(), order = settings.hazardOrder, sort = settings.hazardSort;
    final kinds = arranged(HazardCategory.values, order);
    return _ArrangeScreen(
      title: 'Order of hazards',
      about: 'With “My order” chosen, the Hazards list shows these kinds from top to bottom, the nearest first in each. '
          'Warnings still go by what reaches you first.',
      usual: order.isEmpty,
      onUsual: () => settings.hazardOrder = const [],
      onUndo: () => settings.hazardOrder = order,
      names: [for (final k in kinds) k.name],
      onOrder: (names) {
        settings.hazardOrder = names;
        // Nobody arranges a list to go on seeing it some other way.
        if (sort != HazardSort.mine) settings.hazardSort = HazardSort.mine;
      },
      labels: [for (final k in kinds) k.label],
      pictures: [for (final k in kinds) SizedBox.square(dimension: 36, child: Icon(k.icon, size: 26))],
    );
  }
}

/// A list to put in order, and a way back to the usual one.
class _ArrangeScreen extends StatelessWidget {
  const _ArrangeScreen({
    required this.title,
    required this.about,
    required this.usual,
    required this.onUsual,
    required this.onUndo,
    required this.names,
    required this.onOrder,
    required this.labels,
    required this.pictures,
    this.top,
    this.listKey,
    this.headings = const {},
  });

  final String title, about;
  final Widget? top;
  final Key? listKey;

  /// Nothing has been moved.
  final bool usual;
  final VoidCallback onUsual;

  /// Puts back the order there was before [onUsual].
  final VoidCallback onUndo;

  final List<String> names, labels;
  final ValueChanged<List<String>> onOrder;
  final List<Widget> pictures;

  /// What is said above the row at an index.
  final Map<int, String> headings;

  void _move(int from, int to) {
    if (from == to) return;
    Feel.tick();
    final order = [...names];
    onOrder(order..insert(to, order.removeAt(from)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          TextButton(
            onPressed: usual
                ? null
                : () {
                    onUsual();
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(
                        SnackBar(
                          content: const Text('Back in the usual order.'),
                          action: SnackBarAction(label: 'Undo', onPressed: onUndo),
                        ),
                      );
                  },
            child: const Text('Usual order'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 12), child: Text(about)),
                if (top case final top?) Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: top),
                Expanded(
                  child: ArrangedList(
                    key: listKey,
                    scrolls: true,
                    count: names.length,
                    onMove: _move,
                    builder: (context, i) => Column(
                      key: ValueKey(names[i]),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (headings[i] case final heading?)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
                            child: Text(
                              heading,
                              style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          child: Row(
                            children: [
                              Grip(what: labels[i], index: i, count: names.length, onMove: _move),
                              const SizedBox(width: 6),
                              ExcludeSemantics(child: pictures[i]),
                              const SizedBox(width: 14),
                              Expanded(child: Text(labels[i], style: theme.textTheme.titleMedium)),
                              if (i > 0)
                                IconButton(
                                  tooltip: 'Move ${labels[i]} to the top',
                                  onPressed: () => _move(i, 0),
                                  icon: const Icon(Icons.vertical_align_top_rounded),
                                )
                              else
                                const SizedBox(height: 48),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

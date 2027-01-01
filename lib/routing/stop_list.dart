import 'package:material_ui/material_ui.dart';

import '../deck/answer_deck.dart';
import '../platform/feel.dart';
import '../theme/holdfast_colors.dart';
import 'trip_stops.dart';

/// A trip in order, to drag into another one: where it starts, the stops, and
/// the end of it.
class StopList extends StatelessWidget {
  const StopList({
    super.key,
    required this.points,
    required this.onPoints,
    this.hasStart = true,
    this.live = false,
    this.keepLast = true,
    this.onKeepLast,
    this.saved,
  });

  /// The start of the trip, and everywhere it goes, the end last. On the way
  /// there is no start any more ([hasStart]), only what is still ahead.
  final List<TripStop> points;
  final ValueChanged<List<TripStop>> onPoints;
  final bool hasStart;

  /// It starts at your own position. That can be moved, and not be taken out.
  final bool live;

  /// Whether the quickest order still ends where the trip does. Without
  /// [onKeepLast] none is looked for.
  final bool keepLast;
  final ValueChanged<bool>? onKeepLast;

  /// How much sooner the order that was looked for gets you there.
  final Duration? saved;

  void _move(int from, int to) {
    Feel.firm();
    final moved = [...points];
    moved.insert(to, moved.removeAt(from));
    onPoints(moved);
  }

  @override
  Widget build(BuildContext context) {
    final on = HoldfastColors.of(context).onField;
    final last = points.length - 1, first = hasStart ? 0 : -1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.3),
          child: ReorderableListView.builder(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            buildDefaultDragHandles: false,
            proxyDecorator: (child, _, _) =>
                Material(color: on.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12), child: child),
            itemCount: points.length,
            onReorderItem: _move,
            itemBuilder: (context, i) => Row(
              // A round trip has one place twice.
              key: ValueKey((points[i], points.take(i).where((p) => p == points[i]).length)),
              children: [
                SizedBox(
                  width: 34,
                  // The signs and numbers that are on the map.
                  child: i == first || i == last
                      ? Icon(
                          i == last
                              ? Icons.flag_rounded
                              : live
                              ? Icons.my_location_rounded
                              : Icons.trip_origin_rounded,
                          color: on,
                          size: 22,
                          semanticLabel: i == last ? 'Ends at' : 'Starts at',
                        )
                      : CircleAvatar(
                          radius: 11,
                          backgroundColor: on,
                          child: Text(
                            '${i - first}',
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                              color: DeckScope.of(context).field,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    points[i].label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: on, fontSize: 16, fontWeight: FontWeight.w500),
                  ),
                ),
                if (i > 0 || !live)
                  IconButton(
                    tooltip: 'Take out ${points[i].label}',
                    color: on,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => onPoints([...points]..removeAt(i)),
                  ),
                ReorderableDragStartListener(
                  index: i,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: SizedBox.square(
                      dimension: 48,
                      child: Icon(Icons.drag_handle_rounded, color: on, semanticLabel: 'Move ${points[i].label}'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (saved case final saved?)
          DeckNote(
            icon: Icons.check_rounded,
            text: saved == Duration.zero
                ? 'This is the quickest order already.'
                : 'The quickest order, ${saved.inMinutes < 1 ? 'a little' : '${saved.inMinutes} min'} sooner.',
          ),
        // With two places to go to there is only one order that ends at the last.
        if (onKeepLast != null && last - first > 2)
          DeckNote(
            icon: Icons.flag_rounded,
            text: keepLast ? 'The trip ends at ${points[last].label}' : 'The trip can end anywhere',
            action: keepLast ? 'End anywhere' : 'Keep the end',
            onAction: () => onKeepLast!(!keepLast),
          ),
      ],
    );
  }
}

import 'package:material_ui/material_ui.dart';

import '../deck/answer_deck.dart';
import '../platform/feel.dart';
import '../theme/holdfast_colors.dart';
import 'trip_stops.dart';

/// The places of a trip in order, to drag into another one, the end of it
/// included.
class StopList extends StatefulWidget {
  const StopList({
    super.key,
    required this.places,
    required this.onPlaces,
    required this.onDone,
    this.onQuickest,
    this.onAdd,
    this.busy = false,
    this.saved,
  });

  /// Everywhere the trip goes, the end last.
  final List<TripStop> places;
  final ValueChanged<List<TripStop>> onPlaces;
  final VoidCallback onDone;

  /// Finds the quickest order; with `true` the trip still ends where it does.
  final ValueChanged<bool>? onQuickest;
  final VoidCallback? onAdd;

  /// A route is being worked out.
  final bool busy;

  /// How much sooner the order that was looked for gets you there.
  final Duration? saved;

  @override
  State<StopList> createState() => _StopListState();
}

class _StopListState extends State<StopList> {
  bool _keepLast = true;

  void _move(int from, int to) {
    Feel.firm();
    final places = [...widget.places];
    places.insert(to, places.removeAt(from));
    widget.onPlaces(places);
  }

  @override
  Widget build(BuildContext context) {
    final on = HoldfastColors.of(context).onField;
    final places = widget.places, last = places.length - 1;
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
            proxyDecorator: (child, _, _) => Material(
              color: on.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              child: child,
            ),
            itemCount: places.length,
            onReorderItem: _move,
            itemBuilder: (context, i) => Row(
              key: ValueKey(places[i]),
              children: [
                SizedBox(
                  width: 34,
                  child: i == last
                      ? Icon(Icons.flag_rounded, color: on, size: 22)
                      : CircleAvatar(
                          radius: 11,
                          backgroundColor: on,
                          child: Text(
                            '${i + 1}',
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
                    places[i].label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: on, fontSize: 16, fontWeight: FontWeight.w500),
                  ),
                ),
                IconButton(
                  tooltip: 'Take out ${places[i].label}',
                  color: on,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => widget.onPlaces([...places]..removeAt(i)),
                ),
                ReorderableDragStartListener(
                  index: i,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: SizedBox.square(
                      dimension: 48,
                      child: Icon(Icons.drag_handle_rounded, color: on, semanticLabel: 'Move ${places[i].label}'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (widget.saved case final saved?)
          DeckNote(
            icon: Icons.check_rounded,
            text: saved == Duration.zero
                ? 'This is the quickest order already.'
                : 'The quickest order, ${saved.inMinutes < 1 ? 'a little' : '${saved.inMinutes} min'} sooner.',
          ),
        // With two places there is only one order that ends at the last.
        if (widget.onQuickest != null && places.length > 2)
          DeckNote(
            icon: Icons.flag_rounded,
            text: _keepLast ? 'The trip ends at ${places[last].label}' : 'The trip can end anywhere',
            action: _keepLast ? 'End anywhere' : 'Keep the end',
            onAction: () => setState(() => _keepLast = !_keepLast),
          ),
        DeckActions([
          DeckButton(icon: Icons.add_location_alt_rounded, tooltip: 'Add a stop', onPressed: widget.busy ? null : widget.onAdd),
          if (widget.onQuickest case final onQuickest?)
            DeckButton(
              label: 'Quickest order',
              onPressed: widget.busy ? null : () => onQuickest(_keepLast && places.length > 2),
            ),
          DeckButton(label: 'Done', main: true, onPressed: widget.onDone),
        ]),
      ],
    );
  }
}

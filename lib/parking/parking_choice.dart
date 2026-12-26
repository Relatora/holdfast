/// Where a drive ends: at the door, or at the parking around it. Picked while
/// the trip is set up, in the panel or on the map itself.
library;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import '../deck/answer_deck.dart';
import '../map/map_palette.dart';
import '../map/world_markers.dart';
import '../platform/pointer.dart';
import '../pois/poi.dart';
import '../routing/directions.dart';
import '../theme/holdfast_colors.dart';
import '../theme/night_filter.dart';

/// The blue of parking signs nearly everywhere.
const parkingBlue = Color(0xFF2F5BC7);

/// From this zoom on each lot has a sign of its own. Further out they would
/// lie on top of each other, and one sign leads in.
const parkingSignsFrom = 14.3;

/// What tells one lot from the next in a word or two: what it costs, else what
/// it is called, else how big it is. Most maps say little about most lots.
String parkingInShort(Poi lot) => switch (lot.tags) {
  {'access': 'customers'} => 'Customers only',
  {'fee': 'no'} => 'Free',
  {'fee': 'yes', 'charge': _} => lot.parkingPrice?.short ?? 'See price',
  {'fee': 'yes'} => 'Paid',
  _ when lot.name.isNotEmpty => lot.name,
  {'parking': 'multi-storey'} => 'Garage',
  {'parking': 'underground'} => 'Underground',
  {'capacity': final spaces} => '$spaces spaces',
  _ => 'Parking lot',
};

/// The choices side by side in the panel, the shortest walk first.
class ParkingStrip extends StatelessWidget {
  const ParkingStrip({super.key, required this.directions, required this.onPick});

  final Directions directions;

  /// Null is the door.
  final ValueChanged<ParkingOption?> onPick;

  @override
  Widget build(BuildContext context) {
    final d = directions, parked = d.parkedAt;
    final cards = [
      _Card(
        icon: Icons.flag_rounded,
        title: 'At the door',
        detail: 'No walk',
        selected: parked == null,
        onTap: () => onPick(null),
      ),
      for (final option in d.parking)
        _Card(
          icon: Icons.local_parking_rounded,
          title: formatDistance(option.walkMeters),
          detail: parkingInShort(option.lot),
          says: '${option.lot.title}, ${[?option.lot.parkingFacts, '${formatDistance(option.walkMeters)} on foot'].join(', ')}',
          selected: parked?.lot.id == option.lot.id,
          onTap: () => onPick(option),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 4),
        _Row(cards: cards),
        // Under them, so they stay where they are when one is picked.
        if (parked != null)
          DeckNote(
            icon: Icons.directions_walk_rounded,
            text:
                '${[parked.lot.title, ?parked.lot.parkingFacts?.inSentence].join(', ')}. '
                'Then ${formatDistance(parked.walkMeters)} on foot to ${d.doorLabel}.'
                '${parked.lot.parkingPrice == null ? '' : ' Prices change: check the sign.'}',
          ),
      ],
    );
  }
}

/// Side by side, further than the panel is wide. A mouse can drag them too,
/// and sees by the bar that there are more. A finger needs no bar: it would
/// come up over the words while they move.
class _Row extends StatefulWidget {
  const _Row({required this.cards});
  final List<Widget> cards;

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cards = SingleChildScrollView(
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.only(bottom: isDesktop ? 12 : 0),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, card) in widget.cards.indexed) ...[if (i > 0) const SizedBox(width: 8), card],
          ],
        ),
      ),
    );
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        dragDevices: PointerDeviceKind.values.toSet(),
        scrollbars: false,
      ),
      child: isDesktop ? Scrollbar(controller: _scroll, thumbVisibility: true, child: cards) : cards,
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.icon,
    required this.title,
    required this.detail,
    required this.selected,
    required this.onTap,
    this.says,
  });

  final IconData icon;
  final String title, detail;
  final String? says;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final on = HoldfastColors.of(context).onField;
    final ink = selected ? DeckScope.of(context).onAction : on;
    return Semantics(
      button: true,
      selected: selected,
      label: says,
      excludeSemantics: says != null,
      onTap: onTap,
      child: Material(
        color: selected ? on : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: on.withValues(alpha: selected ? 1 : 0.35), width: 1.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: Container(
              constraints: const BoxConstraints(minHeight: 54, minWidth: 84, maxWidth: 170),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 18, color: ink),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: ink, fontSize: 16, height: 1.2, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: ink, fontSize: 14, height: 1.2),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The same choices on the map, around the place. [onLook] comes closer, when
/// the map shows too much to tell them apart.
class ParkingLayer extends StatelessWidget {
  const ParkingLayer({
    super.key,
    required this.directions,
    required this.map,
    required this.onPick,
    required this.onLook,
  });

  final Directions directions;
  final MapPalette map;
  final ValueChanged<ParkingOption?> onPick;
  final VoidCallback onLook;

  @override
  Widget build(BuildContext context) {
    final options = directions.parking, door = directions.door;
    if (options.isEmpty || door == null) return const SizedBox.shrink();
    final parked = directions.parkedAt;
    final blue = nightSafe(context, parkingBlue);
    if (MapCamera.of(context).zoom < parkingSignsFrom) {
      return WorldMarkerLayer(
        markers: [
          Marker(
            point: door,
            width: 128,
            height: 56,
            // Under the flag: a way north ends just below the search bar.
            alignment: Alignment.bottomCenter,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: _Sign(color: blue, text: 'Parking', says: 'See the parking around ${directions.doorLabel}', onTap: onLook),
            ),
          ),
        ],
      );
    }
    return WorldMarkerLayer(
      markers: [
        if (parked != null)
          Marker(
            point: door,
            width: 48,
            height: 48,
            child: Semantics(
              button: true,
              label: 'Drive to the door of ${directions.doorLabel}',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onPick(null),
                child: Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: map.routeCasing, shape: BoxShape.circle),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(Icons.flag_rounded, color: map.route, size: 24),
                    ),
                  ),
                ),
              ),
            ),
          ),
        // The furthest first, so the closest lies on top where they touch, and
        // over them all the one that was picked: the way ends there.
        for (final option in [...options.reversed.where((o) => o.lot.id != parked?.lot.id), ?parked])
          Marker(
            key: ValueKey('park-${option.lot.id}'),
            point: option.lot.wayIn,
            width: 132,
            height: 50,
            child: Center(
              child: _Sign(
                color: blue,
                picked: option.lot.id == parked?.lot.id,
                text: formatDistance(option.walkMeters),
                price: option.lot.parkingPrice?.short,
                says:
                    '${option.lot.id == parked?.lot.id ? 'You park here' : 'Park here'}: '
                    '${[option.lot.title, ?option.lot.parkingPrice?.text, '${formatDistance(option.walkMeters)} on foot'].join(', ')}',
                onTap: () => onPick(option),
              ),
            ),
          ),
      ],
    );
  }
}

/// A parking sign with a word beside the P; the [picked] one turned inside out.
class _Sign extends StatelessWidget {
  const _Sign({required this.color, required this.text, required this.says, this.price, required this.onTap, this.picked = false});
  final Color color;
  final bool picked;
  final String text, says;

  /// Under the rest, where it is known.
  final String? price;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _sign(context, nightSafe(context, Colors.white));

  Widget _sign(BuildContext context, Color white) => Semantics(
    button: true,
    label: says,
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: picked ? white : color,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: picked ? color : white, width: picked ? 3 : 2),
          boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 5, offset: Offset(0, 2))],
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(5, 3, 8, 3),
          child: Text.rich(
            TextSpan(
              children: [
                const TextSpan(text: 'P ', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                TextSpan(text: text, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                if (price case final price?)
                  TextSpan(text: '\n$price', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
              ],
            ),
            maxLines: price == null ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            textScaler: TextScaler.noScaling,
            style: TextStyle(color: picked ? color : white, height: 1.15),
          ),
        ),
      ),
    ),
  );
}

/// Which lane to be in for a turn, from the arrows painted on them.
///
/// Plain Dart. It only says so where the arrows leave no doubt: the wrong lane
/// is worse than none.
library;

import 'router.dart' show Turn;

/// The arrows on one lane, as bits. Must match `server/osm/lane.go`.
abstract final class LaneArrow {
  static const sharpLeft = 1;
  static const left = 2;
  static const slightLeft = 4;
  static const through = 8;
  static const slightRight = 16;
  static const right = 32;
  static const sharpRight = 64;
  static const reverse = 128;

  /// Not an arrow: the lane is for buses or bicycles.
  static const closed = 256;

  static const all = [sharpLeft, left, slightLeft, through, slightRight, right, sharpRight, reverse];

  /// How a turn is drawn that goes by this arrow.
  static Turn turnOf(int arrow) => switch (arrow) {
    sharpLeft => Turn.sharpLeft,
    left => Turn.left,
    slightLeft => Turn.slightLeft,
    slightRight => Turn.slightRight,
    right => Turn.right,
    sharpRight => Turn.sharpRight,
    reverse => Turn.uTurn,
    _ => Turn.straight,
  };
}

/// The lanes of a road, from the left to the right of who drives there. None
/// at all where the arrows are about something else than the next turn, as on
/// the way into a roundabout.
typedef Lanes = List<int>;

/// One lane, as it is shown before a turn.
class LaneHint {
  const LaneHint(this.arrows, this.take);

  /// Its [LaneArrow]s; at least one.
  final int arrows;

  /// The arrow to follow, or 0 when this isn't the lane to be in.
  final int take;

  bool get good => take != 0;

  @override
  bool operator ==(Object other) => other is LaneHint && other.arrows == arrows && other.take == take;
  @override
  int get hashCode => Object.hash(arrows, take);
  @override
  String toString() => good ? '[$arrows>$take]' : '$arrows';
}

/// The lanes to show for [turn], or none where there is nothing to choose or
/// it isn't certain. With [splits] the road parts there, and the way taken is
/// on that side of all others.
List<LaneHint> laneHints(Lanes lanes, Turn turn, {bool splits = false}) {
  final open = [
    for (final lane in lanes)
      // A bare lane between others with arrows goes straight on.
      if (lane & LaneArrow.closed == 0) lane == 0 ? LaneArrow.through : lane,
  ];
  if (open.length < 2) return const [];
  bool has(int arrow) => open.any((lane) => lane & arrow != 0);
  const a = LaneArrow.through;
  final wanted = switch (turn) {
    Turn.straight => const [a],
    Turn.left => const [LaneArrow.left, LaneArrow.sharpLeft, LaneArrow.slightLeft],
    Turn.right => const [LaneArrow.right, LaneArrow.sharpRight, LaneArrow.slightRight],
    Turn.sharpLeft => const [LaneArrow.sharpLeft, LaneArrow.left],
    Turn.sharpRight => const [LaneArrow.sharpRight, LaneArrow.right],
    Turn.uTurn => const [LaneArrow.reverse],
    // At a small angle the road may as well be the one straight on. Only where
    // it splits is it known to be on that side of it.
    Turn.slightLeft when splits => const [LaneArrow.slightLeft, LaneArrow.left, a],
    Turn.slightRight when splits => const [LaneArrow.slightRight, LaneArrow.right, a],
    Turn.slightLeft => [LaneArrow.slightLeft, if (!has(a)) LaneArrow.left, if (!has(LaneArrow.left)) a],
    Turn.slightRight => [LaneArrow.slightRight, if (!has(a)) LaneArrow.right, if (!has(LaneArrow.right)) a],
    Turn.start || Turn.arrive => const <int>[],
  };
  final take = wanted.where(has).firstOrNull;
  if (take == null || open.every((lane) => lane & take != 0)) return const [];
  return [for (final lane in open) LaneHint(lane, lane & take)];
}

/// "the left lane", "the two right lanes", "the middle lane"; null when it
/// takes too many words to be heard once.
String? laneWords(List<LaneHint> lanes) {
  final first = lanes.indexWhere((l) => l.good), last = lanes.lastIndexWhere((l) => l.good);
  if (first < 0) return null;
  final count = last - first + 1;
  if (lanes.sublist(first, last + 1).any((l) => !l.good)) return null;
  const numbers = ['', '', 'two ', 'three ', 'four ', 'five '];
  if (count >= numbers.length) return null;
  final lane = count == 1 ? 'lane' : 'lanes';
  if (first == 0) return 'the ${count == 1 ? '' : numbers[count]}left $lane';
  if (last == lanes.length - 1) return 'the ${count == 1 ? '' : numbers[count]}right $lane';
  if (first == lanes.length - 1 - last) return 'the ${count == 1 ? '' : numbers[count]}middle $lane';
  if (count > 1) return null;
  return first == 1
      ? 'the second lane from the left'
      : last == lanes.length - 2
      ? 'the second lane from the right'
      : null;
}

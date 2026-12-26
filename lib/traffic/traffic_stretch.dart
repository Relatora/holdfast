/// A slow stretch of a road, and putting several of them together.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// What the traffic runs into, the mildest first.
enum Traffic {
  works('Roadworks'),
  slow('Slow traffic'),
  standing('A traffic jam'),
  closed('Road closed');

  const Traffic(this.words);
  final String words;
}

/// A stretch of a trip's road, from and to so many metres down it.
@immutable
class TrafficStretch {
  const TrafficStretch(this.from, this.to, this.traffic, {this.extra = 0, this.by});
  final double from, to;
  final Traffic traffic;

  /// How many seconds longer than usual it takes, where that is known.
  final double extra;

  /// Who says so, when that is a road agency.
  final String? by;

  double get length => to - from;

  @override
  bool operator ==(Object other) =>
      other is TrafficStretch &&
      other.from == from &&
      other.to == to &&
      other.traffic == traffic &&
      other.extra == extra &&
      other.by == by;

  @override
  int get hashCode => Object.hash(from, to, traffic, extra, by);

  @override
  String toString() => '${traffic.name} ${from.round()}-${to.round()}${extra > 0 ? ' +${extra.round()} s' : ''}';
}

/// [all] as stretches in order that don't overlap. Where two do, the worse
/// one counts, and so does the longer wait.
List<TrafficStretch> layTraffic(Iterable<TrafficStretch> all) {
  final open = [
    for (final s in all)
      if (s.length > 0) s,
  ]..sort((a, b) => a.from.compareTo(b.from));
  final cuts = {for (final s in open) ...[s.from, s.to]}.toList()..sort();
  final laid = <TrafficStretch>[];
  final here = <TrafficStretch>[];
  var next = 0;
  for (var i = 0; i + 1 < cuts.length; i++) {
    final from = cuts[i], to = cuts[i + 1];
    here.removeWhere((s) => s.to <= from);
    while (next < open.length && open[next].from <= from) {
      here.add(open[next++]);
    }
    if (here.isEmpty) continue;
    final worst = here.reduce((a, b) => b.traffic.index > a.traffic.index ? b : a);
    final extra = here.map((s) => s.extra / s.length).reduce(math.max) * (to - from);
    final last = laid.lastOrNull;
    if (last != null && last.to == from && last.traffic == worst.traffic && last.by == worst.by) {
      laid.last = TrafficStretch(last.from, to, last.traffic, extra: last.extra + extra, by: last.by);
    } else {
      laid.add(TrafficStretch(from, to, worst.traffic, extra: extra, by: worst.by));
    }
  }
  return laid;
}

/// The seconds that [stretches] add to the first [along] metres of the road.
double extraUntil(List<TrafficStretch> stretches, double along) {
  var extra = 0.0;
  for (final s in stretches) {
    if (s.from >= along) break;
    extra += s.extra * ((math.min(along, s.to) - s.from) / s.length);
  }
  return extra;
}

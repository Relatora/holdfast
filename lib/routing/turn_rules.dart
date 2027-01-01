/// Turns a car may not make: "no left turn", "only straight on", and those that
/// count at certain hours.
///
/// A routing pack has each as a row of streets that may not be driven one
/// after the other, named by the places next to the junction they meet at (see
/// `server/osm/turn.go`). That way a row still finds its streets when they come
/// from the files of two squares, or when some of them were left out.
///
/// For the search the rows become a small machine. Its state is the street a
/// car has just come along, or, while a rule that goes over several streets is
/// under way, how far along that rule it is.
library;

import 'dart:math' as math;

import 'lanes.dart';
import 'routing_graph.dart';

/// When a rule counts: each span on some days of the week (Monday is the lowest
/// bit), in minutes from midnight. One that ends before it starts goes on into
/// the next day.
class TurnHours {
  const TurnHours(this.spans);
  final List<({int days, int from, int to})> spans;

  bool covers(DateTime time) {
    final minute = time.hour * 60 + time.minute, today = 1 << (time.weekday - 1);
    final yesterday = 1 << ((time.weekday + 5) % 7);
    return spans.any((s) {
      if (s.from < s.to) return s.days & today != 0 && minute >= s.from && minute < s.to;
      return s.days & today != 0 && minute >= s.from || s.days & yesterday != 0 && minute < s.to;
    });
  }
}

/// A row as the pack has it. [places] are in millionths of a degree: the first
/// is next to [junction] on the street one comes by, the second on the one
/// that is taken there, and so on from junction to junction.
class TurnNote {
  const TurnNote(this.junction, this.places, [this.hours]);
  final int junction;
  final List<(int lat, int lon)> places;
  final TurnHours? hours;

  /// The same row in a graph where the junction has another number.
  TurnNote at(int junction) => TurnNote(junction, places, hours);
}

/// Reads the parts at the end of a pack that not every version has. It passes
/// over those that are newer than this app.
extension TurnReader on PackReader {
  static const _turns = 1, _lanes = 2;

  /// The forbidden rows, given where the junctions are, and the lanes of the
  /// streets by half-edge, where they are known.
  (List<TurnNote>, Map<int, Lanes>) extras(List<int> lat, List<int> lon) {
    final notes = <TurnNote>[], lanes = <int, Lanes>{};
    while (offset < bytes.length) {
      final part = uint(), size = uint(), end = offset + size;
      if (end > bytes.length) throw const RoutingFormatException('Routing pack is truncated');
      if (part == _turns) {
        final table = [
          for (var left = uint(); left > 0; left--)
            TurnHours([for (var spans = uint(); spans > 0; spans--) (days: uint(), from: uint(), to: uint())]),
        ];
        var junction = 0;
        for (var left = uint(); left > 0; left--) {
          junction += uint();
          final hours = uint();
          var y = lat[junction], x = lon[junction];
          final places = [for (var streets = uint(); streets > 0; streets--) (y += sint(), x += sint())];
          notes.add(TurnNote(junction, places, hours == 0 ? null : table[hours - 1]));
        }
      } else if (part == _lanes) {
        // Streets with the same arrows share one list.
        final kinds = [
          for (var left = uint(); left > 0; left--) [for (var lane = uint(); lane > 0; lane--) uint()],
        ];
        var edge = 0;
        for (var left = uint(); left > 0; left--) {
          edge += uint();
          final forward = uint(), backward = uint();
          if (forward > 0) lanes[edge * 2] = kinds[forward - 1];
          if (backward > 0) lanes[edge * 2 + 1] = kinds[backward - 1];
        }
      }
      offset = end;
    }
    return (notes, lanes);
  }
}

/// The rows of [graph] as the search uses them. Streets are half-edges, as in
/// [RoutingGraph.adjacency].
class TurnRules {
  TurnRules(this.graph) : _streets = graph.edgeCount * 2 {
    final steps = <String, _Step>{};
    _Step step(List<int> way) => steps.putIfAbsent(way.join(' '), () => _Step(way));
    for (final note in graph.turnNotes) {
      final way = _wayOf(note);
      if (way == null) continue;
      for (var i = 1; i < way.length - 1; i++) {
        final before = step(way.sublist(0, i)), after = step(way.sublist(0, i + 1));
        before.next[way[i]] = after;
      }
      (step(way.sublist(0, way.length - 1)).forbidden[way.last] ??= []).add(note.hours);
      count++;
    }
    // Being somewhere along one rule can also be the start of another, so each
    // step has the rules of the shorter ones it ends in.
    for (final s in steps.values.toList()..sort((a, b) => a.way.length.compareTo(b.way.length))) {
      for (var from = 1; from < s.way.length; from++) {
        final shorter = steps[s.way.sublist(from).join(' ')];
        if (shorter == null) continue;
        shorter.forbidden.forEach((half, hours) => (s.forbidden[half] ??= []).addAll(hours));
        shorter.next.forEach((half, after) => s.next.putIfAbsent(half, () => after));
        break; // That one has those of the ones shorter still.
      }
      if (s.way.length == 1) {
        _first[s.way.single] = s;
      } else {
        s.state = _streets + _longer.length;
        _longer.add(s);
      }
    }
  }

  final RoutingGraph graph;
  final int _streets;

  /// How many rows found their streets.
  int count = 0;

  final _first = <int, _Step>{};
  final _longer = <_Step>[];

  /// States go from 0 up to this. Those below the number of half-edges mean
  /// that a car has just come along that one.
  int get states => _streets + _longer.length;

  _Step? _stepOf(int state) => state < _streets ? _first[state] : _longer[state - _streets];

  /// The street a car in [state] has just come along.
  int streetOf(int state) => state < _streets ? state : _longer[state - _streets].way.last;

  /// Whether what may follow depends on how one got here.
  bool matters(int state) => _stepOf(state) != null;

  /// The state after going on along [half].
  int after(int state, int half) => _stepOf(state)?.next[half]?.state ?? half;

  /// Whether [half] may not follow at the time [when] says.
  bool forbids(int state, int half, DateTime Function() when) {
    final hours = _stepOf(state)?.forbidden[half];
    if (hours == null) return false;
    return hours.contains(null) || hours.any((h) => h!.covers(when()));
  }

  /// The half-edges of [note], or null when one isn't here.
  List<int>? _wayOf(TurnNote note) {
    var vertex = note.junction;
    final way = <int>[];
    for (final (i, place) in note.places.indexed) {
      final half = _leaving(vertex, place);
      if (half == null) return null;
      if (i == 0) {
        way.add(half ^ 1); // It is come by, not left by.
      } else {
        way.add(half);
        vertex = half.isOdd ? graph.edgeFrom[half >> 1] : graph.edgeTo[half >> 1];
      }
    }
    return way.length < 2 ? null : way;
  }

  /// The road that leaves [vertex] by way of [place].
  int? _leaving(int vertex, (int, int) place) {
    for (var i = graph.adjacencyStart[vertex]; i < graph.adjacencyStart[vertex + 1]; i++) {
      final half = graph.adjacency[i], edge = half >> 1;
      if (graph.edgeModes[edge] & ModeBits.car == 0) continue;
      final first = graph.shapeStart[edge], end = graph.shapeStart[edge + 1];
      final int lat, lon;
      if (first < end) {
        final bend = half.isOdd ? end - 1 : first;
        (lat, lon) = (graph.shapeLat[bend], graph.shapeLon[bend]);
      } else {
        final far = half.isOdd ? graph.edgeFrom[edge] : graph.edgeTo[edge];
        (lat, lon) = (graph.vertexLat[far], graph.vertexLon[far]);
      }
      if (math.max((lat - place.$1).abs(), (lon - place.$2).abs()) <= 1) return half;
    }
    return null;
  }
}

/// Being along the first streets of one or more rows.
class _Step {
  _Step(this.way) : state = way.last;
  final List<int> way;
  int state;

  /// The streets that go on along a longer row.
  final next = <int, _Step>{};

  /// The streets that may not follow, and when; null is always.
  final forbidden = <int, List<TurnHours?>>{};
}

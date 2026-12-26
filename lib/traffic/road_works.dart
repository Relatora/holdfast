/// Roadworks and closed roads, as the road agencies publish them (see
/// server/roadworks.go), and finding them on the road of a trip.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../navigation/route_track.dart';
import '../routing/router.dart';
import 'square_feed.dart';
import 'traffic_stretch.dart';

@immutable
class RoadWork {
  const RoadWork({required this.line, required this.by, this.closed = false, this.both = false, this.to});

  /// Null for anything that isn't one.
  static RoadWork? fromJson(Object? json) {
    if (json case {'line': final List points, 'by': final String by}) {
      final line = [
        for (final p in points)
          if (p case [final num lat, final num lon] when lat.abs() <= 90 && lon.abs() <= 180)
            LatLng(lat.toDouble(), lon.toDouble()),
      ];
      if (line.length < 2) return null;
      final to = json['to'];
      return RoadWork(
        line: line,
        by: by,
        closed: json['closed'] == true,
        both: json['both'] == true,
        to: to is String ? DateTime.tryParse(to) : null,
      );
    }
    return null;
  }

  /// The road, drawn the way the traffic goes that this is about, unless that
  /// is [both].
  final List<LatLng> line;
  final bool closed, both;

  /// Who says so.
  final String by;

  /// When it ends, if that is known.
  final DateTime? to;

  @override
  bool operator ==(Object other) =>
      other is RoadWork &&
      other.closed == closed &&
      other.both == both &&
      other.by == by &&
      other.to == to &&
      listEquals(other.line, line);

  @override
  int get hashCode => Object.hash(closed, both, by, to, Object.hashAll(line));
}

class RoadWorks extends SquareFeed<List<RoadWork>> {
  RoadWorks({required super.gate, super.client, super.server, super.clock})
    // They stay where they are for days.
    : super(path: '/v1/roadworks', every: const Duration(minutes: 15), lasts: const Duration(hours: 24));

  @override
  List<RoadWork> get nothing => const [];

  @override
  bool same(List<RoadWork> a, List<RoadWork> b) => listEquals(a, b);

  @override
  Map<String, List<RoadWork>> read(Object? json) => switch (json) {
    {'works': final Map all} => {
      for (final MapEntry(key: square, value: works) in all.entries)
        if (square is String && works is List) square: [for (final work in works) ?RoadWork.fromJson(work)],
    },
    _ => throw const FormatException('Not the roadworks'),
  };

  /// Those known in [squares] that aren't over.
  Iterable<RoadWork> among(Iterable<String> squares) {
    final now = clock();
    return {
      for (final square in squares)
        for (final work in of(square))
          if (work.to?.isAfter(now) ?? true) work,
    };
  }
}

/// The road of a trip as places some metres apart, to find what lies on it
/// without going over all of the trip each time.
class RoadPlaces {
  RoadPlaces(this.track) {
    for (var i = 0; i * _step <= track.length; i++) {
      final at = track.pointAt(i * _step);
      (_near[_box(at)] ??= []).add(i);
    }
  }

  final RouteTrack track;

  static const _step = 15.0;

  /// The agency's line and the map's road are the same road when they are this
  /// close and lead the same way: a side street crosses it, and the road beside
  /// a motorway is further off.
  static const _close = 20.0, _aligned = 30.0;

  /// Some 50 metres, less from west to east: enough for [_close] up to 65
  /// degrees north, where the roads end that have a feed.
  static const _size = 0.0005;
  final _near = <(int, int), List<int>>{};

  static (int, int) _box(LatLng at) => ((at.latitude / _size).floor(), (at.longitude / _size).floor());

  /// Where the road of [work] is the road of the trip.
  List<TrafficStretch> where(RoadWork work) {
    const distance = Distance();
    final on = <int>{};
    for (var i = 1; i < work.line.length; i++) {
      final a = work.line[i - 1], b = work.line[i];
      final length = distance(a, b), heading = bearingDegrees(a, b);
      if (length == 0 || length > 50000) continue;
      final steps = (length / _step).ceil();
      for (var s = 0; s <= steps; s++) {
        final t = s / steps;
        final at = LatLng(a.latitude + (b.latitude - a.latitude) * t, a.longitude + (b.longitude - a.longitude) * t);
        final (row, column) = _box(at);
        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            for (final place in _near[(row + dy, column + dx)] ?? const <int>[]) {
              if (on.contains(place)) continue;
              final along = place * _step;
              if (distance(at, track.pointAt(along)) > _close || track.kindAt(along) != LegKind.car) continue;
              var turn = (track.bearingAt(along) - heading).abs() % 360;
              if (turn > 180) turn = 360 - turn;
              if (work.both && turn > 90) turn = 180 - turn;
              if (turn <= _aligned) on.add(place);
            }
          }
        }
      }
    }
    if (on.isEmpty) return const [];
    final places = on.toList()..sort();
    final found = <TrafficStretch>[];
    var first = places.first, last = first;
    void close() {
      final from = first * _step, to = last * _step;
      // Less than that is a corner of it, unless it is all there is.
      if (to - from < math.min(60, _lengthOf(work) / 2)) return;
      found.add(TrafficStretch(from, to, work.closed ? Traffic.closed : Traffic.works, by: work.by));
    }

    for (final place in places.skip(1)) {
      if (place - last > 4) {
        close();
        first = place;
      }
      last = place;
    }
    close();
    return found;
  }

  static double _lengthOf(RoadWork work) {
    var length = 0.0;
    for (var i = 1; i < work.line.length; i++) {
      length += const Distance().distance(work.line[i - 1], work.line[i]);
    }
    return length;
  }
}

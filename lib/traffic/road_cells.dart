/// Names for stretches of road that every phone comes up with by itself, so
/// that what one driver tells of a road can be found by another.
///
/// The maps on two phones can come from different days and be cut
/// differently, so a stretch goes by where it is and not by a number in a
/// map: the world is a grid, and a stretch is a road's way through one cell of
/// it. Which way it goes tells the two sides of a road apart, and how fast it
/// usually is tells a motorway from the street beside it.
library;

import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../navigation/route_track.dart';

class RoadCell {
  const RoadCell(this.from, this.to, this.square, this.road);

  /// How far down the trip it begins and ends, in metres.
  final double from, to;

  /// The square of one degree it is in, by its south-west corner.
  final String square;

  /// Its name in there.
  final String road;

  double get length => to - from;
}

/// The height of a cell in degrees, about 550 metres, and as wide on the
/// ground. Long enough that one red light is not a traffic jam.
const _cell = 0.005;

/// Less of a road than this says little about it: the way cuts a corner of
/// the cell.
const _least = 150.0;

/// How closely the road is followed through the grid, in metres.
const _step = 20.0;

/// The road of [track], cell by cell. The first and last cell are left out:
/// a trip begins and ends somewhere inside them.
List<RoadCell> roadCells(RouteTrack track) {
  final cells = <RoadCell>[];
  (int, int)? now;
  LatLng? inside;
  var from = 0.0;
  void close(double to) {
    if (now != null && from > 0 && to - from >= _least) {
      final (row, column) = now;
      final a = track.pointAt(from), b = track.pointAt(to);
      final heading = ((bearingDegrees(a, b) + 22.5) ~/ 45) % 8;
      final seconds = track.usualSecondsAt(to) - track.usualSecondsAt(from);
      if (seconds <= 0) return;
      cells.add(
        RoadCell(
          from,
          to,
          squareOf(inside!),
          '$row/$column/$heading/${_kind((to - from) / seconds * 3.6)}',
        ),
      );
    }
  }

  for (var along = 0.0; along < track.length; along += _step) {
    final at = track.pointAt(along), here = _cellOf(at);
    if (here == now) continue;
    // Just where it crosses: a road that leads halfway between two of the
    // directions would else be another one for each phone.
    var before = math.max(0.0, along - _step), border = along;
    while (now != null && border - before > 0.2) {
      final middle = (before + border) / 2;
      _cellOf(track.pointAt(middle)) == now ? before = middle : border = middle;
    }
    close(border);
    now = here;
    inside = at;
    from = border;
  }
  return cells;
}

/// The square of one degree that [at] is in, by its south-west corner.
String squareOf(LatLng at) => '${at.latitude.floor()},${at.longitude.floor()}';

(int, int) _cellOf(LatLng at) {
  final row = (at.latitude / _cell).floor();
  // Rows further from the equator are shorter, and get fewer cells.
  final wide = _cell / math.max(0.01, math.cos((row + 0.5) * _cell * math.pi / 180));
  return (row, ((at.longitude + 180) / wide).floor());
}

/// The kind of road, from its usual speed in km/h. No limit there is lies
/// close to where one kind ends and the next begins, or two phones could
/// disagree on it.
int _kind(double kmh) => kmh < 40
    ? 0
    : kmh < 76
    ? 1
    : 2;

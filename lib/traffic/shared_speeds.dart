/// The speeds that drivers share, by way of the map server: sending yours, if
/// you agreed to that, and getting everybody's.
///
/// Neither says who you are or where you are going. What is sent is one
/// stretch of road at a time, with nothing to connect it to the next one (see
/// server/speeds.go).
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'road_cells.dart';
import 'square_feed.dart';

/// By the name of each stretch, how fast it goes as a share of its usual speed.
class SharedSpeeds extends SquareFeed<Map<String, double>> {
  SharedSpeeds({required super.gate, super.client, super.server, super.clock})
    // A jam from before the tunnel may be long gone.
    : super(path: '/v1/traffic', every: const Duration(minutes: 2), lasts: const Duration(minutes: 10));

  @override
  Map<String, double> get nothing => const {};

  @override
  bool same(Map<String, double> a, Map<String, double> b) => mapEquals(a, b);

  @override
  Map<String, Map<String, double>> read(Object? json) => switch (json) {
    {'slow': final Map all} => {
      for (final MapEntry(key: square, value: roads) in all.entries)
        if (square is String && roads is Map)
          square: {
            for (final MapEntry(:key, :value) in roads.entries)
              if (key is String && value is num && value >= 0 && value < 1) key: value.toDouble(),
          },
    },
    _ => throw const FormatException('Not the traffic'),
  };

  /// How fast [cell] goes, as a share of its usual speed; null when nobody
  /// says that it is slow.
  double? paceOf(RoadCell cell) => of(cell.square)[cell.road];

  /// Tells that [cell] just went at [pace] of its usual speed. Said now or
  /// never: it isn't kept for when there is a connection.
  Future<void> tell(RoadCell cell, double pace) async {
    if (!gate.online) return;
    try {
      await client
          .post(
            Uri.parse('$server/v1/speeds'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'in': cell.square, 'road': cell.road, 'pace': (pace.clamp(0.0, 2.0) * 100).round() / 100}),
          )
          .timeout(const Duration(seconds: 15));
    } on Object catch (e) {
      debugPrint('Traffic: not shared: $e');
    }
  }
}

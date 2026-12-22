/// Frame timings in the log, for comparing the cost of one way of drawing
/// with another on a real device. Only in builds made with
/// `--dart-define=HOLDFAST_FRAMES=true`; everywhere else it does nothing.
library;

import 'dart:ui' show FramePhase;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

const _enabled = bool.fromEnvironment('HOLDFAST_FRAMES');

/// Prints a line for every 120 frames: how many reached the screen per
/// second, and how long the typical (p50) and the slow (p90) ones took to
/// build and to draw, in milliseconds.
void startFrameLog(String Function() label) {
  if (!_enabled) return;
  final frames = <FrameTiming>[];
  SchedulerBinding.instance.addTimingsCallback((timings) {
    frames.addAll(timings);
    if (frames.length < 120) return;
    final batch = frames.toList();
    frames.clear();
    final micros =
        batch.last.timestampInMicroseconds(FramePhase.rasterFinish) -
        batch.first.timestampInMicroseconds(FramePhase.rasterFinish);
    String spread(Duration Function(FrameTiming) of) {
      final ms = [for (final f in batch) of(f).inMicroseconds / 1000]..sort();
      return '${ms[ms.length ~/ 2].toStringAsFixed(1)}/${ms[ms.length * 9 ~/ 10].toStringAsFixed(1)}';
    }

    debugPrint(
      'FRAMES ${label()} fps=${((batch.length - 1) * 1e6 / micros).toStringAsFixed(1)} '
      'build=${spread((f) => f.buildDuration)} raster=${spread((f) => f.rasterDuration)}',
    );
  });
}

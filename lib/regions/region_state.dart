import 'package:flutter/foundation.dart';

/// Where one region stands from the user's point of view.
enum RegionPhase {
  /// The server has it; it can be downloaded.
  available,

  /// The server doesn't have it yet but can build it on request.
  preparable,

  /// The server is building it; the download follows automatically.
  preparing,

  /// Can't be had right now: see `RegionStore.unavailableReason`.
  unavailable,

  downloading,

  /// Stored on this device (or, on the web, selected for streaming).
  ready,

  /// Stored, and a newer build is downloading beside it. The map stays
  /// usable throughout; the new files replace the old ones at the end.
  updating,

  failed,
}

@immutable
class RegionState {
  const RegionState(this.phase, {this.received = 0, this.total = 0, this.error, this.step, this.note});

  final RegionPhase phase;
  final int received;
  final int total;
  final String? error;

  /// While preparing: "queued", "map" or "supplies".
  final String? step;

  /// What is going on, in words, where the numbers don't say it all.
  final String? note;

  double get progress => total == 0 ? 0 : received / total;
}

import 'dart:async';
import 'dart:math' as math;

import '../platform/connection.dart';
import '../settings/app_settings.dart';
import 'region.dart';
import 'region_files.dart' show noRoom;
import 'region_store.dart';

/// Updates the maps on this device by itself, on Wi-Fi, and finishes those
/// whose download was cut off.
///
/// One after the other, while the app is open, and never on a connection that
/// somebody pays for by the gigabyte. The map in use keeps working until the
/// new one is all here; an update that has to stop goes on where it was.
///
/// Not in the middle of a trip: with a new map its streets are read again,
/// and that can wait until you are there.
class MapUpdater {
  MapUpdater({
    required this.regions,
    required this.settings,
    required this.busy,
    this.isFree = Connection.isFree,
    this.look = const Duration(minutes: 1),
    this.watch = const Duration(seconds: 10),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final RegionStore regions;
  final AppSettings settings;

  /// Whether the maps are needed as they are now.
  final bool Function() busy;

  /// Whether the connection costs nothing. Asked, not listened to: it only
  /// matters while there is something to update.
  final Future<bool> Function() isFree;

  /// How often to see whether a waiting update can start, and whether the one
  /// under way still may.
  final Duration look, watch;
  final DateTime Function() _clock;

  /// How long one that failed is left alone: at first not long, as a phone
  /// that is put away may only have cut the connection, and then ever longer.
  static Duration _rest(int failures) => Duration(minutes: 5 << math.min(failures - 1, 6));
  final Map<String, int> _failures = {};

  /// The updates that failed or were stopped by hand, by
  /// [RegionStore.updateKey], and until when they are left alone; null is for
  /// as long as the app runs.
  final Map<String, DateTime?> _left = {};

  Timer? _timer;
  bool _working = false, _closed = false;

  void start() {
    regions.addListener(_go);
    settings.addListener(_go);
    _timer = Timer.periodic(look, (_) => _go());
    _go();
  }

  void dispose() {
    _closed = true;
    _timer?.cancel();
    regions.removeListener(_go);
    settings.removeListener(_go);
  }

  /// Whether the update of [region] comes by itself now, or as soon as the
  /// trip is over. Then nobody has to be told that there is one.
  Future<bool> takesCareOf(Region region) async => _wants(region) && await isFree();

  /// Names what there is to get of [region]: a newer one, or the rest of one
  /// whose download was cut off.
  String? _keyOf(Region region) =>
      regions.updateKey(region) ?? (regions.isUnfinished(region) ? '${region.id}@rest' : null);

  bool _wants(Region region) {
    final key = _keyOf(region);
    if (_closed || key == null || !settings.updateMapsOnWifi) return false;
    if (!_left.containsKey(key)) return true;
    final until = _left[key];
    return until != null && !_clock().isBefore(until);
  }

  Region? get _next => regions.loaded ? [...regions.unfinished, ...regions.updatable].where(_wants).firstOrNull : null;

  void _go() => unawaited(_work());

  Future<void> _work() async {
    if (_working) return;
    _working = true;
    try {
      while (_next != null && !busy() && await isFree()) {
        // Asking took a moment.
        final region = _next;
        if (region == null || busy()) break;
        if (!await _update(region)) break;
      }
    } finally {
      _working = false;
    }
  }

  /// Whether to go on with the next one.
  Future<bool> _update(Region region) async {
    final key = _keyOf(region)!;
    var held = false;
    final watching = Timer.periodic(watch, (_) async {
      if (settings.updateMapsOnWifi && !busy() && await isFree()) return;
      held = true;
      regions.cancelDownload(region, forNow: true);
    });
    try {
      await regions.download(region);
    } finally {
      watching.cancel();
    }
    if (_keyOf(region) != key) return true; // It is here, or was called off.
    // Without its connection a download fails before anybody has looked.
    if (held || !await isFree()) return false;
    // Stopped by hand, or there is no room for it: trying again by itself
    // would only fill the device up every time.
    if (regions.updateError(region) ?? regions.stateOf(region).error case null || noRoom) {
      _left[key] = null;
    } else {
      _left[key] = _clock().add(_rest(_failures[key] = (_failures[key] ?? 0) + 1));
    }
    return true;
  }
}

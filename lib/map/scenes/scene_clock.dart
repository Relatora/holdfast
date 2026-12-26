import 'dart:async';

import 'package:flutter/widgets.dart';

/// The one clock every marker on the map moves by.
///
/// An AnimationController in each marker redraws at the screen's full rate,
/// up to 120 times a second, for pictures that look the same at a quarter of
/// it. This ticks 30 times a second for all of them together. It runs only
/// while something listens, and stops when the app is out of sight.
class SceneClock extends ChangeNotifier with WidgetsBindingObserver {
  SceneClock._();
  static final instance = SceneClock._();

  static const _tick = Duration(milliseconds: 33);

  Timer? _timer;
  Duration _elapsed = Duration.zero;

  /// How long it has ticked in all.
  Duration get elapsed => _elapsed;

  /// How far round a loop of [period] is, from 0 to 1. A different [phase]
  /// keeps neighbours from moving in step.
  double turn(Duration period, [double phase = 0]) => (_elapsed.inMicroseconds / period.inMicroseconds + phase) % 1.0;

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners) {
      WidgetsBinding.instance.addObserver(this);
      _run(_visible(WidgetsBinding.instance.lifecycleState));
    }
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (hasListeners) return;
    WidgetsBinding.instance.removeObserver(this);
    _run(false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _run(_visible(state));

  /// Without focus a desktop window can still be seen.
  static bool _visible(AppLifecycleState? state) =>
      state == null || state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;

  void _run(bool on) {
    if (on == (_timer != null)) return;
    _timer?.cancel();
    _timer = on
        ? Timer.periodic(_tick, (_) {
            _elapsed += _tick;
            notifyListeners();
          })
        : null;
  }
}

/// A steady phase for [id], so a marker never jumps when the map is rebuilt.
double phaseOf(String id) => (id.hashCode & 0xFFFF) / 0x10000;

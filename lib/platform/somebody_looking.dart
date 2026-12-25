import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Completes once the app has a screen to draw on.
///
/// On Android a car can start the app with the phone locked (EngineKeeper.kt).
/// It then runs without one, perhaps for the whole trip, and building the
/// phone's screens for nobody would only cost memory and battery. Everywhere
/// else there is always a screen.
Future<void> somebodyLooking() {
  bool looking() => WidgetsBinding.instance.platformDispatcher.views.any((view) => !view.physicalSize.isEmpty);
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android || looking()) return Future.value();
  final seen = Completer<void>();
  late final _Watcher watcher;
  watcher = _Watcher(() {
    if (!looking() || seen.isCompleted) return;
    WidgetsBinding.instance.removeObserver(watcher);
    seen.complete();
  });
  WidgetsBinding.instance.addObserver(watcher);
  return seen.future;
}

class _Watcher with WidgetsBindingObserver {
  _Watcher(this.onChange);

  final void Function() onChange;

  @override
  void didChangeMetrics() => onChange();
}

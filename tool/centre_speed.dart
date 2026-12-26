/// Measures how smoothly the command centre moves, here or in a browser,
/// with the world as the map server has it now.
///
///     flutter build windows --profile -t tool/centre_speed.dart
///     build\windows\x64\runner\Profile\holdfast.exe
///
///     flutter build web --profile -t tool/centre_speed.dart [--wasm]
///     (serve build/web, and open it in a window that stays in front)
///
/// It shows the globe at rest, turned by hand, on patrol, replaying the week
/// and unrolling. On Windows it writes centre-speed.txt where it was started,
/// and closes; in a browser it prints to the console, ending with "done".
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show FramePhase;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/scheduler.dart';
import 'package:holdfast/centre/globe/globe_controller.dart';
import 'package:holdfast/centre/home_link.dart';
import 'package:holdfast/centre/world_feed.dart';
import 'package:holdfast/centre/world_model.dart';
import 'package:holdfast/centre/world_view.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Not the settings of the app that is in use on this computer.
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.setMockInitialValues({});
  final settings = await AppSettings.load();
  final gate = NetworkGate();
  final feed = WorldFeed(prefs: await SharedPreferences.getInstance(), gate: gate)..watched = true;
  final reports = HazardRepository.sandbox(deviceId: 'speed');
  final model = WorldModel(feed: feed, reports: reports, settings: settings);
  final view = GlobalKey<WorldViewState>();
  final globe = GlobeController(-30, 15);
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: reports),
        ChangeNotifierProvider.value(value: model),
      ],
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: WorldView(
          key: view,
          globe: globe,
          link: HomeLink(onComeForward: () {}, onWorld: (_) {}, onEvent: (_) {}),
          keys: FocusNode(),
          onAct: (_) {},
          onMap: (_, _) {},
        ),
      ),
    ),
  );

  final frames = <FrameTiming>[];
  SchedulerBinding.instance.addTimingsCallback(frames.addAll);
  final lines = <String>[];
  Future<void> measure(String what, int seconds, [VoidCallback? start]) async {
    start?.call();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    frames.clear();
    await Future<void>.delayed(Duration(seconds: seconds));
    String at(Duration Function(FrameTiming) of) {
      final all = [for (final f in frames) of(f).inMicroseconds / 1000]..sort();
      double part(double p) => all[((all.length - 1) * p).round()];
      return '${part(0.5).toStringAsFixed(1)} / ${part(0.95).toStringAsFixed(1)} / ${all.last.toStringAsFixed(1)}';
    }

    // The longest that nothing new was shown: what the eye sees as a stutter.
    final shown = [for (final f in frames) f.timestampInMicroseconds(FramePhase.rasterFinish)];
    var gap = 0;
    for (var i = 1; i < shown.length; i++) {
      gap = math.max(gap, shown[i] - shown[i - 1]);
    }
    if (frames.isEmpty) return lines.add('$what: nothing drawn');
    lines.add(
      '$what: ${(frames.length / seconds).round()} frames a second, longest gap ${(gap / 1000).round()} ms; '
      'ms (middle, 95%, worst): build ${at((f) => f.buildDuration)}, draw ${at((f) => f.rasterDuration)}',
    );
  }

  await Future<void>.delayed(const Duration(seconds: 6));
  final size = view.currentContext!.size!;
  lines.add('${model.events.length} events, ${size.width.round()} by ${size.height.round()}');
  await measure('at rest', 4);
  await measure('turned by hand', 6, () {
    late final Ticker hand;
    hand = Ticker((t) => t.inSeconds < 7 ? globe.drag(const Offset(6, 1)) : hand.dispose())..start();
  });
  await measure('patrol', 8, () => view.currentState!.patrol());
  view.currentState!.endPatrol();
  await measure('replay', 8, () => view.currentState!.playPause());
  view.currentState!.playPause();
  model.at = null;
  await measure('unrolling', 3, () => view.currentState!.unroll());
  if (kIsWeb) {
    for (final line in [...lines, 'done']) {
      // ignore: avoid_print
      print('SPEED $line');
    }
    return;
  }
  File('centre-speed.txt').writeAsStringSync('${lines.join('\n')}\n');
  exit(0);
}

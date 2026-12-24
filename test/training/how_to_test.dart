import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/coach/coach_overlay.dart';
import 'package:holdfast/coach/coach_step.dart';
import 'package:holdfast/coach/coach_target.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/regions/region.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/training/drill_demo.dart';
import 'package:holdfast/training/scenario.dart';
import 'package:holdfast/training/scenarios.dart';
import 'package:holdfast/training/training_controller.dart';
import 'package:holdfast/training/training_hooks.dart';
import 'package:holdfast/training/training_screen.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  /// Everything in the app's code that is marked for the coach, with what is
  /// filled in at run time as `*`.
  Set<String> marked() {
    final ids = <String>{};
    final id = RegExp(r"'([a-z]+(?:\.[A-Za-z]+|\.\$\{[^}]*\})*)'");
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart') || file.path.contains('training')) continue;
      final text = file.readAsStringSync();
      for (final m in RegExp(
        r"(?:CoachTarget(?:\.named)?\(\s*\[?|coach: )([^\]\n]*(?:\n\s*'[^\n]*)?)",
      ).allMatches(text)) {
        for (final n in id.allMatches(m[1]!)) {
          ids.add(n[1]!.replaceAll(RegExp(r'\$\{[^}]*\}'), '*'));
        }
      }
    }
    return ids;
  }

  test('every task of every drill says how it is done, with controls that exist', () {
    final there = marked();
    for (final s in scenarios) {
      for (final o in s.objectives) {
        expect(o.steps, isNotEmpty, reason: '${s.id}: ${o.text}');
        for (final step in o.steps) {
          final kind = step.target.replaceFirst(
            RegExp(r'^(hazard|near|tile|filter|spot|report\.still|report\.gone)\..*'),
            r'',
          );
          final general = step.target.replaceFirstMapped(
            RegExp(r'^(hazard|near|tile|filter|spot|report\.still|report\.gone)\..+$'),
            (m) => '${m[1]}.*',
          );
          expect(
            there.contains(step.target) || there.contains(general),
            isTrue,
            reason: '${step.target} ($kind) in ${s.id}',
          );
          expect(step.says.length, inInclusiveRange(8, 130), reason: step.says);
        }
      }
    }
  });

  test('a step about one report means that report', () async {
    SharedPreferences.setMockInitialValues({});
    final flood = scenarios.firstWhere((s) => s.id == 'springFlood');
    final c = TrainingController(scenario: flood, center: const LatLng(45.42, -75.69), playerId: 'me', demo: true);
    addTearDown(c.dispose);
    await c.start();
    for (final o in flood.objectives.take(2)) {
      expect(c.isOnMap(o.steps.first.target), isTrue, reason: o.steps.first.target);
    }
    // And only that one counts: doubting the true report used to pass.
    final doubt = flood.objectives[1];
    expect(
      doubt.done(const VotedOnHazard(HazardType.flood, VoteKind.clear, id: 'training-springFlood-flood')),
      isFalse,
    );
    expect(
      doubt.done(const VotedOnHazard(HazardType.flood, VoteKind.clear, id: 'training-springFlood-falseFlood')),
      isTrue,
    );
  });

  test('a demo has everything on the map at once, and scores nothing', () async {
    SharedPreferences.setMockInitialValues({});
    for (final scenario in scenarios) {
      final c = TrainingController(scenario: scenario, center: const LatLng(45, -75), playerId: 'me', demo: true);
      await c.start();
      expect(c.sandbox.hazards, hasLength(scenario.events.whereType<ScriptedReport>().length), reason: scenario.id);
      final first = c.sandbox.hazards.first;
      await c.sandbox.vote(first.id, VoteKind.confirm);
      expect(c.done, isEmpty);
      expect(c.finished, isFalse);
      c.dispose();
    }
  });

  test('a demo shows each kind of task once, and only what is new to you', () {
    final unrest = scenarios.firstWhere((s) => s.id == 'unrestInjuries');
    expect(demoTasks(unrest).map((o) => o.kind), [TaskKind.report, TaskKind.find]);
    expect(demoTasks(unrest, seen: {'report'}).map((o) => o.kind), [TaskKind.find]);
    // Asked for again, all of it plays.
    expect(demoTasks(unrest, seen: {'report', 'find'}), hasLength(2));
  });

  test('resetting one drill leaves the others; resetting all brings the demos back', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    settings
      ..recordTraining('iceStorm', 3)
      ..recordTraining('springFlood', 2)
      ..markTaskShown('report')
      ..resetTraining('iceStorm');
    expect(settings.trainingStars, {'springFlood': 2});
    expect(settings.tasksShown, {'report'});
    settings.resetAllTraining();
    expect(settings.trainingStars, isEmpty);
    expect(settings.tasksShown, isEmpty);
  });

  test('a drill is set around you when you are on the map', () {
    final region = Region.fromJson({
      'id': 'x',
      'name': 'X',
      'level': 'city',
      'approxBytes': 1,
      'bbox': [-76.0, 44.0, -74.0, 46.0],
    });
    expect(drillCenter(region, const LatLng(44.5, -75.5)), const LatLng(44.5, -75.5));
    expect(drillCenter(region, const LatLng(10, 10)), region.center);
    expect(drillCenter(region, null), region.center);
  });

  group('the coach', () {
    Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(body: child),
      ),
    );

    testWidgets('finds what can be touched, not what is covered', (tester) async {
      var covered = false;
      late StateSetter set;
      await show(
        tester,
        StatefulBuilder(
          builder: (context, setState) {
            set = setState;
            return Stack(
              children: [
                Center(
                  child: CoachTarget(
                    'go',
                    child: FilledButton(onPressed: () {}, child: const Text('Go')),
                  ),
                ),
                if (covered) const Positioned.fill(child: ColoredBox(color: Colors.white)),
              ],
            );
          },
        ),
      );
      expect(findCoachSpot('go'), isNotNull);
      expect(findCoachSpot('other'), isNull);
      expect(findCoachSpot('go')!.rect!.center, tester.getCenter(find.text('Go')));
      set(() => covered = true);
      await tester.pump();
      expect(findCoachSpot('go'), isNull);
    });

    testWidgets('finds lines of text with a gap in the middle', (tester) async {
      await show(
        tester,
        Align(
          alignment: Alignment.topLeft,
          child: CoachTarget(
            'lines',
            child: const Column(children: [Text('One line'), SizedBox(height: 40), Text('Another')]),
          ),
        ),
      );
      expect(findCoachSpot('lines'), isNotNull);
    });

    testWidgets('its finger gets through the barrier, and yours does not', (tester) async {
      var pressed = 0;
      await show(
        tester,
        Stack(
          children: [
            Center(
              child: CoachTarget(
                'go',
                child: FilledButton(onPressed: () => pressed++, child: const Text('Go')),
              ),
            ),
            const Positioned.fill(child: CoachBarrier()),
          ],
        ),
      );
      await tester.tapAt(tester.getCenter(find.text('Go')));
      await tester.pump();
      expect(pressed, 0);
      final spot = findCoachSpot('go')!;
      final touch = coachTouch(tester.element(find.text('Go')), spot.rect!.center);
      await tester.pump(const Duration(milliseconds: 200));
      await touch;
      await tester.pumpAndSettle();
      expect(pressed, 1);
    });

    testWidgets('a demo waits to know which side of the border the water is on', (tester) async {
      final step = findA(PoiCategory.water, 'Find water.').steps.firstWhere((s) => s.target == 'border.cross');
      final on = ValueNotifier(const <String>[]);
      addTearDown(on.dispose);
      await show(
        tester,
        ValueListenableBuilder(
          valueListenable: on,
          builder: (_, ids, _) => Column(
            children: [
              for (final id in ids)
                CoachTarget(id, child: FilledButton(onPressed: () {}, child: Text(id))),
            ],
          ),
        ),
      );
      Future<CoachSpot?> wait() => findStep(step, step.target, gone: () => false);
      Future<void> pass(int ms) async {
        for (var i = 0; i < ms; i += 50) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      // The radar turns, the water is listed for a moment, then the question.
      CoachSpot? spot;
      var settled = false;
      unawaited(wait().then((s) => (spot = s, settled = true)));
      await pass(2000);
      on.value = ['near.water'];
      await pass(300);
      expect(settled, isFalse);
      on.value = ['border.cross'];
      await pass(300);
      expect(spot?.rect, tester.getRect(find.byType(CoachTarget)));

      // Water on this side: nothing to ask, and no long wait.
      settled = false;
      on.value = ['near.water'];
      await tester.pump();
      unawaited(wait().then((s) => (spot = s, settled = true)));
      await pass(1200);
      expect((spot, settled), (null, true));
    });

    testWidgets('scrolls to what is out of sight', (tester) async {
      await show(
        tester,
        SingleChildScrollView(
          child: Column(
            children: [
              const SizedBox(height: 3000),
              CoachTarget(
                'low',
                child: FilledButton(onPressed: () {}, child: const Text('Low')),
              ),
              const SizedBox(height: 3000),
            ],
          ),
        ),
      );
      expect(findCoachSpot('low'), isNull);
      expect(bringCoachSpot('low'), isTrue);
      await tester.pumpAndSettle();
      expect(findCoachSpot('low'), isNotNull);
      expect(bringCoachSpot('nothing'), isFalse);
    });

    testWidgets('its words stay on the screen, at any size and in any corner', (tester) async {
      tester.view
        ..physicalSize = const Size(360, 640)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final settings = await AppSettings.load();
      final longest = [
        for (final s in scenarios)
          for (final o in s.objectives)
            for (final step in o.steps) step.says,
      ].reduce((a, b) => a.length > b.length ? a : b);
      for (final at in const [
        Alignment.topLeft,
        Alignment.topRight,
        Alignment.center,
        Alignment.bottomLeft,
        Alignment.bottomRight,
      ]) {
        await tester.pumpWidget(
          ChangeNotifierProvider<AppSettings>.value(
            value: settings,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(360, 640),
                  textScaler: TextScaler.linear(2),
                  disableAnimations: true,
                ),
                child: Builder(
                  builder: (context) => Stack(
                    children: [
                      Align(
                        alignment: at,
                        child: CoachTarget(
                          'it',
                          child: const SizedBox(width: 60, height: 60, child: ColoredBox(color: Colors.red)),
                        ),
                      ),
                      Positioned.fill(
                        child: CoachOverlay(says: longest, spot: findCoachSpot('it')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        final words = tester.getRect(find.text(longest));
        expect(words.top, greaterThan(0), reason: '$at');
        expect(words.bottom, lessThan(640), reason: '$at');
        expect(words.left, greaterThan(0));
        expect(words.right, lessThan(360));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  test('long steps get longer to be read', () {
    expect(readingTime('Tap Report.'), lessThan(readingTime('Tap Report. ' * 6)));
    expect(readingTime('x' * 1000), const Duration(seconds: 7));
  });
}

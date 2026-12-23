import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/deck/answer_deck.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/training/drill_look.dart';
import 'package:holdfast/training/scenarios.dart';
import 'package:holdfast/training/training_controller.dart';
import 'package:holdfast/training/training_screen.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The app's own letters, for what depends on how wide they are.
Future<void> _loadBarlow() async {
  final fonts = Directory('assets/fonts').listSync(recursive: true).whereType<File>().where((f) {
    final name = f.uri.pathSegments.last;
    return name.startsWith('Barlow-') && name.endsWith('.ttf');
  });
  final loader = FontLoader('Barlow');
  for (final f in fonts) {
    loader.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
  }
  await loader.load();
}

/// How a drill presents itself: the task on every panel, what neighbours
/// say, the briefing and the result.
void main() {
  late AppSettings settings;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await AppSettings.load();
  });

  Future<void> show(WidgetTester tester, Widget child, {double text = 1, ThemeData? theme}) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppSettings>.value(
        value: settings,
        child: MaterialApp(
          theme: theme ?? AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text), disableAnimations: true),
            child: child!,
          ),
          home: child,
        ),
      ),
    );
    await tester.pump();
  }

  Widget deck() => const Align(
    alignment: Alignment.bottomCenter,
    child: AnswerDeck(state: OutlookState.soon, children: [DeckSentence('Lead dust reaches you in 22 min')]),
  );

  testWidgets('in a drill every panel carries the current task, and only in a drill', (tester) async {
    var taps = 0;
    await show(tester, Scaffold(body: deck()));
    expect(find.byType(DrillTask), findsNothing);
    await show(
      tester,
      Scaffold(
        body: DrillScope(task: 'Find a clinic', done: 1, total: 4, onTap: () => taps++, child: deck()),
      ),
    );
    expect(find.text('Lead dust reaches you in 22\u00a0min'), findsOneWidget);
    await tester.tap(find.text('Find a clinic'));
    expect(taps, 1);
  });

  testWidgets('what a neighbour says shows in the bar for a while, or until it is tapped', (tester) async {
    await tester.runAsync(_loadBarlow);
    final notices = ValueNotifier<String?>(null);
    addTearDown(notices.dispose);
    await show(
      tester,
      Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: DrillBar(
            title: 'Wildfire smoke',
            elapsed: const Duration(seconds: 65),
            done: 1,
            total: 4,
            notices: notices,
            listOpen: false,
            onList: () {},
            onFinish: () {},
          ),
        ),
      ),
    );
    expect(find.text('Wildfire smoke, 1:05'), findsOneWidget);
    // The longest any drill has, in the app's own letters: it must not grow
    // over the search bar below.
    final longest = [
      for (final s in scenarios)
        for (final e in s.events) e.notice,
    ].reduce((a, b) => a.length > b.length ? a : b);
    notices.value = longest;
    await tester.pumpAndSettle();
    expect(find.text(longest), findsOneWidget);
    expect(tester.getSize(find.byType(DrillBar)).height, lessThanOrEqualTo(DrillBar.height + 8));
    await tester.pump(DrillBar.noticeStays);
    await tester.pumpAndSettle();
    expect(find.text(longest), findsNothing);
    notices.value = 'The road is closed';
    await tester.pumpAndSettle();
    await tester.tap(find.text('The road is closed'));
    await tester.pumpAndSettle();
    expect(find.text('The road is closed'), findsNothing);
    expect(find.text('Drill, not real'), findsOneWidget);
  });

  testWidgets('every briefing says what to do and fits, at any text size', (tester) async {
    for (final scenario in scenarios) {
      for (final text in [1.0, 2.5]) {
        await show(
          tester,
          TrainingRunScreen(scenario: scenario, center: const LatLng(45, -75), closestZoom: 13),
          text: text,
          theme: text == 1 ? null : AppTheme.nightVision(),
        );
        expect(tester.takeException(), isNull, reason: '${scenario.id} at $text');
        expect(find.text('Start').hitTestable(), findsOneWidget);
        for (final o in scenario.objectives) {
          expect(find.text(o.text), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  testWidgets('the result has the stars, the lesson and a way to try again', (tester) async {
    for (final text in [1.0, 2.5]) {
      final run = TrainingController(scenario: scenarios.first, center: const LatLng(45, -75), playerId: 'me')
        ..stars = 2
        ..score = 240;
      await show(
        tester,
        Scaffold(body: DrillResult(controller: run)),
        text: text,
      );
      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.star_rounded), findsNWidgets(2));
      expect(find.text(scenarios.first.lesson), findsOneWidget);
      expect(find.text('Try again').hitTestable(), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      run.dispose();
    }
  });
}

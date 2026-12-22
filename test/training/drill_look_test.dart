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
    expect(find.text('Lead dust reaches you in 22 min'), findsOneWidget);
    await tester.tap(find.text('Find a clinic'));
    expect(taps, 1);
  });

  testWidgets('what a neighbour says shows for a while, or until it is tapped', (tester) async {
    final notices = ValueNotifier<String?>(null);
    addTearDown(notices.dispose);
    await show(tester, Scaffold(body: DrillNotice(notices: notices)));
    notices.value = 'Smoke over the ridge';
    await tester.pump();
    expect(find.text('Smoke over the ridge'), findsOneWidget);
    await tester.pump(DrillNotice.stay);
    await tester.pump();
    expect(find.text('Smoke over the ridge'), findsNothing);
    notices.value = 'The road is closed';
    await tester.pump();
    await tester.tap(find.text('The road is closed'));
    await tester.pump();
    expect(find.text('The road is closed'), findsNothing);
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

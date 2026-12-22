import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/training/training_screen.dart';
import 'package:material_ui/material_ui.dart';

/// Back during a drill belongs to the map first: it closes a sheet or puts
/// the pin away, and only then leaves the drill.
void main() {
  Future<void> openDrill(WidgetTester tester, Widget map) async {
    final inside = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              body: BackInside(
                navigator: inside,
                child: Navigator(key: inside, onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => map)),
              ),
            ),
          )),
          child: const Text('start'),
        ),
      ),
    ));
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  testWidgets('closes an open sheet, then leaves', (tester) async {
    await openDrill(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showModalBottomSheet<void>(context: context, builder: (_) => const Text('sheet')),
          child: const Text('map'),
        ),
      ),
    );
    await tester.tap(find.text('map'));
    await tester.pumpAndSettle();
    expect(find.text('sheet'), findsOneWidget);

    await back(tester);
    expect(find.text('sheet'), findsNothing);
    expect(find.text('map'), findsOneWidget, reason: 'the drill is still running');

    await back(tester);
    expect(find.text('map'), findsNothing);
    expect(find.text('start'), findsOneWidget);
  });

  testWidgets('goes to a screen that wants it, such as a pin being placed', (tester) async {
    var cancelled = 0;
    await openDrill(
      tester,
      PopScope(canPop: false, onPopInvokedWithResult: (_, _) => cancelled++, child: const Text('placing')),
    );
    await back(tester);
    expect(cancelled, 1);
    expect(find.text('placing'), findsOneWidget);
  });
}

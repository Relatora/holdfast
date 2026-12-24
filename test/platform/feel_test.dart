import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/platform/feel.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late List<Object?> felt;
  setUp(() {
    felt = [];
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') felt.add(call.arguments);
        return null;
      },
    );
  });
  tearDown(() => Feel.on = true);

  Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(),
      home: Scaffold(body: ListView(children: [child, const SizedBox(height: 2000)])),
    ),
  );

  /// Long enough for the next one not to be taken for the same touch.
  Future<void> rest(WidgetTester tester) => tester.runAsync(() => Future.delayed(const Duration(milliseconds: 90)));

  testWidgets('every button is felt, but not the start of a scroll', (tester) async {
    await rest(tester);
    var pressed = 0;
    await show(tester, FilledButton(onPressed: () => pressed++, child: const Text('Go')));
    await tester.tap(find.text('Go'));
    await tester.pump();
    expect(pressed, 1);
    expect(felt, ['HapticFeedbackType.lightImpact']);
    await tester.drag(find.text('Go'), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(felt, hasLength(1));
  });

  testWidgets('a switch is felt, on its knob or its row', (tester) async {
    await rest(tester);
    var on = false;
    await show(
      tester,
      StatefulBuilder(
        builder: (context, setState) =>
            FeltSwitchTile(title: const Text('Layer'), value: on, onChanged: (v) => setState(() => on = v)),
      ),
    );
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(on, isTrue);
    expect(felt, hasLength(1));
  });

  testWidgets('switched off, nothing is felt', (tester) async {
    await rest(tester);
    Feel.on = false;
    await show(tester, FilledButton(onPressed: Feel.done, child: const Text('Go')));
    await tester.tap(find.text('Go'));
    await tester.pump();
    expect(felt, isEmpty);
  });
}

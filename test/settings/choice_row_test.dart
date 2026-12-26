import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/theme/choice_row.dart';
import 'package:material_ui/material_ui.dart';

import '../photo.dart';

/// The rows of choices there are in the app, by where they are.
const _rows = {
  'directions out loud': [
    ('Voice', Icons.volume_up_rounded),
    ('Sounds', Icons.music_note_rounded),
    ('Silent', Icons.volume_off_rounded),
  ],
  'how severe': [('Low', null), ('Moderate', null), ('High', null), ('Extreme', null)],
  'rings': [('Human impact', null), ('Building damage', null), ('Hide rings', null)],
  'report buttons': [('Usually', null), ('While driving', null)],
  'tsunami': [('Where it starts', Icons.waves_rounded), ('Where waves hit', Icons.beach_access_rounded)],
};

void main() {
  Future<void> show(WidgetTester tester, List<(String, IconData?)> row, double width, double text) async {
    await ownLetters(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
          child: child!,
        ),
        home: Center(
          child: SizedBox(
            width: width,
            child: Material(
              child: ChoiceRow(
                options: {for (final (label, icon) in row) label: (label, icon)},
                selected: row.first.$1,
                onSelected: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
  }

  for (final MapEntry(key: name, value: row) in _rows.entries) {
    testWidgets('$name: no word is broken in two, at any width and size of letters', (tester) async {
      for (final width in [240.0, 288.0, 328.0, 380.0, 600.0]) {
        for (final text in [1.0, 1.15, 1.3, 2.0]) {
          await show(tester, row, width, text);
          expect(tester.takeException(), isNull);
          for (final (label, _) in row) {
            final style = tester.renderObject<RenderBox>(find.text(label));
            final painter = TextPainter(
              text: TextSpan(text: 'Ag', style: AppTheme.dark().textTheme.labelLarge),
              textDirection: TextDirection.ltr,
              textScaler: TextScaler.linear(text),
            )..layout();
            final lines = (style.size.height / painter.height).round();
            expect(lines, lessThanOrEqualTo(label.split(' ').length), reason: '"$label", $width wide, letters $text');
          }
        }
      }
    });
  }

  testWidgets('keeps the icons while they fit, and becomes chips when the words do not', (tester) async {
    final row = _rows['directions out loud']!;
    final icons = find.descendant(of: find.byType(SegmentedButton<String>), matching: find.byType(Icon));
    await show(tester, row, 328, 1);
    expect(icons, findsNWidgets(3));
    await show(tester, row, 250, 1);
    expect(icons, findsNothing);
    expect(find.byType(SegmentedButton<String>), findsOneWidget);
    await show(tester, row, 250, 2);
    expect(find.byType(ChoiceChip), findsNWidgets(3));
  });
}

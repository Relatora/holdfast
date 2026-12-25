import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/car_theme.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// WCAG's contrast, from 1 to 21.
double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
}

void main() {
  test('words can be read in every theme, and are white on green', () {
    for (final theme in CarTheme.values) {
      for (final look in [theme.day, theme.dusk]) {
        expect(_contrast(Colors.white, look.card), greaterThanOrEqualTo(4.5), reason: theme.label);
        expect(_contrast(look.onButton, look.button), greaterThanOrEqualTo(4.5), reason: theme.label);
      }
    }
    expect({CarTheme.forest.day.onButton, CarTheme.forest.dusk.onButton}, {const Color(0xFFFFFFFF)});
  });

  testWidgets('a tap picks a theme, and it stays picked', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    expect(settings.carTheme, CarTheme.graphite);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: settings,
        child: const MaterialApp(home: Scaffold(body: CarThemeSheet())),
      ),
    );
    await tester.ensureVisible(find.text('Sunset'));
    await tester.tap(find.text('Sunset'));
    await tester.pump();
    expect((await AppSettings.load()).carTheme, CarTheme.sunset);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
  });
}

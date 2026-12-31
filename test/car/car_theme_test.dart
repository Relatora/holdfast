import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/car_theme.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo.dart';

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

  test('a theme that is no longer there becomes the usual one', () async {
    SharedPreferences.setMockInitialValues({'carTheme': 'vivid'});
    expect((await AppSettings.load()).carTheme, CarTheme.sunny);
  });

  test('the map goes light and dark with the car until told otherwise', () async {
    SharedPreferences.setMockInitialValues({'carLight': 'dim'});
    expect((await AppSettings.load()).carLight, CarLight.car);
  });

  testWidgets('light or dark can be kept, and it says what that means', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: settings,
        child: const MaterialApp(home: Scaffold(body: CarThemeSheet())),
      ),
    );
    for (final (light, says) in [
      (CarLight.dark, 'The map stays dark by day too.'),
      (CarLight.light, 'The map stays light after dark too.'),
      (CarLight.car, 'dark when your car says that it is.'),
    ]) {
      await tester.tap(find.text(light.label));
      await tester.pump();
      expect(settings.carLight, light);
      expect(find.textContaining(says), findsOneWidget);
    }
  });

  test('no two cards look the same', () {
    expect({for (final theme in CarTheme.values) theme.day}, hasLength(CarTheme.values.length));
    expect({for (final theme in CarTheme.values) theme.dusk}, hasLength(CarTheme.values.length));
  });

  for (final (name, size, letters, look) in [
    ('phone', const Size(400, 1160), 1.0, AppTheme.light()),
    ('small', const Size(360, 640), 1.3, AppTheme.dark()),
  ]) {
    testWidgets('every theme can be reached ($name)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = await AppSettings.load();
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = letters;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await ownLetters(tester);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: settings,
          child: MaterialApp(theme: look, home: const Scaffold(body: CarThemeSheet())),
        ),
      );
      await photo(tester, 'themes-$name');
      for (final theme in CarTheme.values) {
        await tester.ensureVisible(find.text(theme.label));
        await tester.tap(find.text(theme.label));
        await tester.pump();
        expect(settings.carTheme, theme);
      }
    });
  }

  testWidgets('a tap picks a theme, and it stays picked', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    expect(settings.carTheme, CarTheme.sunny);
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

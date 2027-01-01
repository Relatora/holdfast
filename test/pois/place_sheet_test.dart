import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/favorites/favorites_store.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/pois/poi_sheets.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo.dart';

void main() {
  testWidgets('a place with two names fits a small phone with large letters', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final starred = await FavoritesStore.load(), settings = await AppSettings.load();
    await ownLetters(tester);
    await tester.runAsync(() async {
      // Arabic, where there is a font with it: for the picture.
      final file = File('C:/Windows/Fonts/tahoma.ttf');
      if (file.existsSync()) await (FontLoader('Arabic')..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())))).load();
    });
    tester.view
      ..physicalSize = const Size(360, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const hospital = Poi(
      id: 'n1',
      category: PoiCategory.medical,
      name: 'مستشفى عين شمس العام',
      latitude: 30.03,
      longitude: 31.23,
      tags: {'amenity': 'hospital', 'name:en': 'Ain Shams Public Hospital', 'addr:street': 'شارع الخليفة المأمون', 'phone': '+20 2 5550 0100'},
    );
    final theme = AppTheme.light();
    var directions = 0;
    await tester.pumpWidget(
      MultiProvider(
        providers: [ChangeNotifierProvider.value(value: starred), ChangeNotifierProvider.value(value: settings)],
        child: MaterialApp(
          theme: theme.copyWith(textTheme: theme.textTheme.apply(fontFamilyFallback: ['Arabic'])),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showPlaceSheet(context, hospital, meters: 2300, onDirections: () => directions++, onAddStop: () {}),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await photo(tester, 'two-names');
    expect(find.text('مستشفى عين شمس العام'), findsOneWidget);
    expect(find.text('Ain Shams Public Hospital'), findsOneWidget);
    await tester.ensureVisible(find.textContaining('In an emergency'));
    await tester.ensureVisible(find.text('Directions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Directions'));
    expect(directions, 1);
  });
}

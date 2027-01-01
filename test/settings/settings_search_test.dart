import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/account/account_service.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/settings/settings_screen.dart';
import 'package:holdfast/settings/settings_search.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo.dart';

/// Finding a setting by typing.
void main() {
  late AppSettings settings;

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(400, 860),
    double letters = 1,
    ThemeData? theme,
    double keyboard = 0,
  }) async {
    SharedPreferences.setMockInitialValues({});
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1
      ..viewInsets = FakeViewPadding(bottom: keyboard);
    addTearDown(tester.view.reset);
    await ownLetters(tester);
    settings = await AppSettings.load();
    final hazards = HazardRepository.sandbox(deviceId: 'me');
    addTearDown(hazards.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<HazardRepository>.value(value: hazards),
          Provider<AccountService?>.value(value: null),
        ],
        child: MaterialApp(
          theme: theme ?? AppTheme.dark(),
          builder: (context, child) => MediaQuery.withClampedTextScaling(minScaleFactor: letters, child: child!),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => SettingsScreen(
                    mapCenter: () => const LatLng(0, 0),
                    onShowWelcome: () {},
                    openMap: () async => null,
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  final field = find.byType(SettingsSearchField);
  Future<void> type(WidgetTester tester, String words) async {
    await tester.enterText(field, words);
    await tester.pumpAndSettle();
  }

  /// The names of everything on the page.
  Set<String> names(WidgetTester tester) => {
    for (final tile in tester.widgetList<ListTile>(find.byType(ListTile)))
      if (tile.title case Text(:final data?)) data,
  };

  testWidgets('every setting is found by its name', (tester) async {
    // All of the page at once.
    await open(tester, size: const Size(900, 9000));
    final all = names(tester);
    expect(all.length, greaterThan(35));
    for (final name in all) {
      await type(tester, name);
      expect(names(tester), contains(name));
      expect(find.textContaining('No setting'), findsNothing);
    }
  });

  testWidgets('and by what people call it', (tester) async {
    await open(tester, size: const Size(900, 3000));
    for (final (words, name) in const [
      ('dark', 'Night vision'),
      ('color', 'Your vehicle'),
      ('mute', 'Directions out loud'),
      ('VOICE', 'Directions out loud'),
      ('vibr', 'Touch feedback'),
      ('airplane', 'Offline mode'),
      ('parking close', 'Pick the closest parking first'),
      ('avoid tolls', 'Keep off toll roads'),
      ('freeway', 'Keep off highways'),
      ('boat', 'Keep off ferries'),
      ('default walk', 'Always on foot'),
      ('wi-fi', 'Update maps on Wi-Fi'),
      ('wifi', 'Update maps on Wi-Fi'),
      ('unblock', 'Blocked people'),
      ('hazards order', 'Order of hazards'),
      ('open-meteo', 'Fetch wind for hazards'),
    ]) {
      await type(tester, words);
      expect(find.text(name), findsOneWidget, reason: words);
    }
  });

  testWidgets('what is called so comes before what only mentions it', (tester) async {
    await open(tester, size: const Size(900, 3000));
    await type(tester, 'battery');
    final named = tester.getTopLeft(find.text('Battery saver')).dy;
    final mentions = tester.getTopLeft(find.text('These mention it too')).dy;
    expect(named, lessThan(mentions));
    expect(tester.getTopLeft(find.text('Offline mode')).dy, greaterThan(mentions));
    expect(find.text('Power & motion'), findsWidgets, reason: 'it says where on the page it is');
  });

  testWidgets('a setting is changed where it is found', (tester) async {
    await open(tester);
    await type(tester, 'zoom');
    expect(settings.zoomButtons, isTrue);
    await tester.tap(find.text('Zoom buttons on the map'));
    await tester.pumpAndSettle();
    expect(settings.zoomButtons, isFalse);
    expect(find.text('Zoom buttons on the map'), findsOneWidget);
  });

  testWidgets('nothing found says so, and the page comes back where it was', (tester) async {
    await open(tester);
    final page = find.byType(ListView);
    await tester.drag(page, const Offset(0, -900));
    await tester.pumpAndSettle();
    final seen = names(tester);
    expect(field, findsOneWidget, reason: 'it does not scroll away');

    await type(tester, 'xylophone');
    expect(find.text('No setting has to do with “xylophone”.'), findsOneWidget);
    await tester.tap(find.text('Show all settings'));
    await tester.pumpAndSettle();
    expect(names(tester), seen);

    await type(tester, 'dark');
    await tester.tap(find.byTooltip('Clear the search'));
    await tester.pumpAndSettle();
    expect(names(tester), seen);
    await type(tester, '   ');
    expect(names(tester), seen, reason: 'a space is not a search');
  });

  testWidgets('works from the keyboard alone', (tester) async {
    await open(tester, size: const Size(1280, 760));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    final box = tester.widget<EditableText>(find.byType(EditableText));
    expect(box.focusNode.hasFocus, isTrue);
    await type(tester, 'solar');
    expect(find.text('Solar storms'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(box.controller.text, isEmpty);
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  testWidgets('a screen reader hears what it is and how many there are', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    expect(
      tester.getSemantics(find.byType(EditableText)),
      isSemantics(isTextField: true, isHeader: false, label: 'Search settings'),
    );
    expect(find.bySemanticsLabel('Settings'), findsOneWidget, reason: 'the name of the page');
    await type(tester, 'solar');
    expect(tester.getSemantics(find.text('1 setting found')), isSemantics(isLiveRegion: true));
    semantics.dispose();
  });

  for (final (name, size, letters, theme, keyboard) in [
    ('phone', const Size(400, 860), 1.0, AppTheme.light(), 300.0),
    ('small', const Size(360, 640), 1.3, AppTheme.dark(), 260.0),
    ('huge', const Size(360, 640), 2.0, AppTheme.nightVision(), 260.0),
    ('sideways', const Size(860, 400), 1.0, AppTheme.light(), 200.0),
    ('wide', const Size(1280, 760), 1.0, AppTheme.dark(), 0.0),
  ]) {
    testWidgets('it covers nothing, also with the keyboard up ($name)', (tester) async {
      await open(tester, size: size, letters: letters, theme: theme, keyboard: keyboard);
      await photo(tester, 'find-$name');
      await type(tester, 'sound');
      await photo(tester, 'find-$name-typed');
      final bar = tester.getRect(find.byType(AppBar)), page = tester.getRect(find.byType(ListView));
      final box = tester.getRect(find.byType(TextField));
      expect(bar.contains(box.topLeft) && bar.contains(box.bottomRight - const Offset(1, 1)), isTrue);
      expect(page.top, greaterThanOrEqualTo(bar.bottom));
      expect(page.bottom, lessThanOrEqualTo(size.height - keyboard), reason: 'the last result can be reached');
      expect(box.width, greaterThan(200));
    });
  }
}

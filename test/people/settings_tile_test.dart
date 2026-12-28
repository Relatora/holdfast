import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/settings/settings_screen.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo.dart';

void main() {
  testWidgets('Settings says how many are blocked, and opens the list', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view
      ..physicalSize = const Size(360, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await ownLetters(tester);
    final settings = await AppSettings.load();
    final hazards = HazardRepository.sandbox(deviceId: 'me');
    addTearDown(hazards.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<HazardRepository>.value(value: hazards),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          builder: (context, child) => MediaQuery.withClampedTextScaling(minScaleFactor: 1.3, child: child!),
          home: SettingsScreen(mapCenter: () => const LatLng(0, 0), onShowWelcome: () {}, openMap: () async => null),
        ),
      ),
    );
    await tester.scrollUntilVisible(find.text('Blocked people'), 150, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('Nobody. You can block'), findsOneWidget);
    await hazards.block('liar', about: 'Flood');
    await tester.pumpAndSettle();
    expect(find.textContaining('the reports of 1 person'), findsOneWidget);
    await photo(tester, 'problem-settings');
    await tester.ensureVisible(find.text('Blocked people'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Blocked people'));
    await tester.pumpAndSettle();
    await photo(tester, 'problem-list');
    expect(find.text('Unblock'), findsOneWidget);
  });
}

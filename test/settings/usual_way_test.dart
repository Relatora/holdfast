import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/routing/usual_way.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/settings/settings_screen.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo.dart';

void main() {
  for (final (name, size, letters, theme) in [
    ('phone', const Size(400, 860), 1.0, AppTheme.light()),
    ('small', const Size(360, 640), 1.3, AppTheme.dark()),
    ('wide', const Size(1280, 760), 1.0, AppTheme.dark()),
  ]) {
    testWidgets('how you travel, and whether you park first, is yours to choose ($name)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view
        ..physicalSize = size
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
            theme: theme,
            builder: (context, child) => MediaQuery.withClampedTextScaling(minScaleFactor: letters, child: child!),
            home: SettingsScreen(mapCenter: () => const LatLng(0, 0), onShowWelcome: () {}, openMap: () async => null),
          ),
        ),
      );
      final page = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text('Always by car'), 150, scrollable: page);
      await tester.pumpAndSettle();
      expect(settings.usualWay, UsualWay.automatic);
      await photo(tester, 'set-travel-$name');
      await tester.tap(find.text('Always by car'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Pick the closest parking first'), 150, scrollable: page);
      await tester.pumpAndSettle();
      expect(settings.parkFirst, isFalse);
      await tester.tap(find.text('Pick the closest parking first'));
      await tester.pumpAndSettle();
      await photo(tester, 'set-parking-$name');
      final again = await AppSettings.load();
      expect((again.usualWay, again.parkFirst), (UsualWay.car, true), reason: 'it is remembered');
    });
  }
}

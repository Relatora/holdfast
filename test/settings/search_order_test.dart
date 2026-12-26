import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/placement/search_order.dart';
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
    testWidgets('a search puts your country first until they choose otherwise ($name)', (tester) async {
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
      await tester.scrollUntilVisible(find.text('Update maps on Wi-Fi'), 150, scrollable: page);
      await tester.pumpAndSettle();
      await photo(tester, 'set-wifi-$name');
      expect(settings.searchOrder, SearchOrder.myCountry);
      await tester.scrollUntilVisible(find.text('The closest first'), 150, scrollable: page);
      await tester.pumpAndSettle();
      await photo(tester, 'set-search-$name');
      await tester.tap(find.text('The closest first'));
      await tester.pumpAndSettle();
      expect(settings.searchOrder, SearchOrder.closest);
      expect((await AppSettings.load()).searchOrder, SearchOrder.closest, reason: 'it is remembered');
    });
  }
}

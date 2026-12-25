import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/brand/intro_overlay.dart';
import 'package:holdfast/favorites/favorites_store.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/home/home_screen.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../areas/area_fakes.dart';

/// A place tapped in another app, which opens Holdfast with it.
void main() {
  testWidgets('a place to search for waits until the intro has gone', (tester) async {
    const channel = MethodChannel('holdfast/links');
    String? link = 'geo:0,0?q=Main+Street';
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async {
      final taken = link;
      link = null;
      return taken;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    SharedPreferences.setMockInitialValues({'onboardingDismissed': true});
    final settings = await AppSettings.load();
    final favorites = await FavoritesStore.load();
    final hazards = HazardRepository.sandbox(deviceId: 'me');
    final regions = RegionStore(files: FakeFiles(), client: MockClient((_) async => http.Response('', 503)));
    addTearDown(hazards.dispose);
    addTearDown(regions.dispose);
    await tester.runAsync(regions.load);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<FavoritesStore>.value(value: favorites),
          ChangeNotifierProvider<HazardRepository>.value(value: hazards),
          ChangeNotifierProvider<RegionStore>.value(value: regions),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          builder: (context, child) => IntroOverlay(enabled: true, animate: false, child: child!),
          home: const HomeScreen(),
        ),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    expect(link, isNotNull, reason: 'not taken yet');
    await tester.tap(find.text(IntroText.continueLabel));
    await settle();
    expect(link, isNull);
    // The box on the map, and the open search over it.
    expect(find.widgetWithText(TextField, 'Main Street'), findsNWidgets(2));
    await tester.pumpWidget(const SizedBox());
  });
}

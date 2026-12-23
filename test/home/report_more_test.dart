import 'package:flutter_test/flutter_test.dart';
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

/// The whole map screen, because what goes wrong here is between the panel
/// and what is drawn above it.
void main() {
  testWidgets('More stays open when the panel grows over the zoom buttons', (tester) async {
    SharedPreferences.setMockInitialValues({'zoomButtons': true});
    final settings = await AppSettings.load();
    final hazards = HazardRepository.sandbox(deviceId: 'me');
    final regions = RegionStore(client: MockClient((_) async => http.Response('', 503)));
    addTearDown(hazards.dispose);
    addTearDown(regions.dispose);
    // A height at which the everyday kinds leave room for the zoom buttons
    // and the longer list behind More doesn't.
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(412, 800);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<HazardRepository>.value(value: hazards),
          ChangeNotifierProvider<RegionStore>.value(value: regions),
        ],
        child: MaterialApp(theme: AppTheme.dark(), home: const HomeScreen(training: true)),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    await tester.tap(find.text('Report'));
    await settle();
    expect(find.byTooltip('Zoom in'), findsOneWidget);

    await tester.tap(find.text('More'));
    await settle();
    expect(find.byTooltip('Zoom in'), findsNothing, reason: 'the case this test is about');
    expect(find.text('Tsunami'), findsOneWidget);

    await tester.tap(find.text('Back'));
    await settle();
    expect(find.text('Gas leak'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}

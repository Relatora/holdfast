import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/hazards/hazard_sheets.dart';
import 'package:holdfast/placement/place_flow.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The last step of placing an incident: the report sheet says what was
/// reported, or that nothing was. Training relies on it to tell a placed
/// incident from a pin that was put away.
void main() {
  late HazardRepository repo;
  late AppSettings settings;
  HazardType? result;
  var closed = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await AppSettings.load();
    repo = HazardRepository.sandbox(
      deviceId: 'me',
      wind: const Wind(fromDegrees: 0, speedKmh: 12, source: WindSource.forecast),
    );
    result = null;
    closed = false;
  });
  tearDown(() => repo.dispose());

  Future<void> openSheet(WidgetTester tester) async {
    // Reporting waits for the phone to vibrate; answer that call here.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AppSettings>.value(value: settings),
        ChangeNotifierProvider<HazardRepository>.value(value: repo),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showReportHazardSheet(
                  context,
                  latitude: 45.42,
                  longitude: -75.69,
                  initialType: HazardType.gasLeak,
                  initialWind: repo.sandboxWind,
                );
                closed = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets("reporting returns the type, and the report has the drill's wind", (tester) async {
    await openSheet(tester);
    await tester.tap(find.text('Report gas leak'));
    await tester.pumpAndSettle();
    expect(result, HazardType.gasLeak);
    expect(repo.hazards.single.wind?.fromCompass, 'N');
  });

  testWidgets('closing the sheet returns nothing', (tester) async {
    await openSheet(tester);
    Navigator.of(tester.element(find.text('Report a hazard'))).pop();
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(result, isNull);
    expect(repo.hazards, isEmpty);
  });

  testWidgets('a drill searches only this device, and does not blame offline mode', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PlacementBanner(
          type: HazardType.gasLeak,
          practice: true,
          searchOffline: (_) async => const [],
          searchOnline: null,
          onResult: (_) {},
          onCancel: () {},
        ),
      ),
    ));
    await tester.enterText(find.byType(TextField), 'nowhere road');
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.textContaining('Drills search only the map on this device'), findsOneWidget);
    expect(find.textContaining('Offline mode'), findsNothing);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/account/account_service.dart';
import 'package:holdfast/account/delete_account_page.dart';
import 'package:holdfast/account/sign_in_page.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/settings/settings_screen.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo.dart';

void main() {
  late int answer;
  late List<Uri> opened;
  final service = AccountService(
    Uri.parse('https://accounts.example'),
    client: MockClient((_) async => http.Response(answer == 200 ? '{"ready":true}' : '', answer)),
    somethingElseAnswers: () async => true,
  );

  setUp(() {
    answer = 200;
    opened = [];
  });

  Future<void> show(
    WidgetTester tester, {
    bool opens = true,
    Size size = const Size(400, 860),
    double letters = 1,
    ThemeData? theme,
  }) async {
    await ownLetters(tester);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme ?? AppTheme.dark(),
        builder: (context, child) => MediaQuery.withClampedTextScaling(minScaleFactor: letters, child: child!),
        home: DeleteAccountPage(
          service: service,
          openPage: (page) async {
            opened.add(page);
            return opens;
          },
        ),
      ),
    );
  }

  testWidgets('it goes on in the browser, and nothing is deleted from here', (tester) async {
    await show(tester);
    await tester.tap(find.text('Continue in the browser'));
    await tester.pumpAndSettle();
    expect(opened.single.toString(), 'https://accounts.example/delete');
  });

  testWidgets('nobody is sent to a service that is down', (tester) async {
    answer = 503;
    await show(tester, size: const Size(360, 640), letters: 1.3);
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.tap(find.text('Continue in the browser'));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    expect(find.byType(AccountTroubleCard).hitTestable(), findsOneWidget);
    await photo(tester, 'delete-down');
    answer = 200;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(opened, hasLength(1));
    expect(find.byType(AccountTroubleCard), findsNothing);
  });

  testWidgets('without a browser it gives the address', (tester) async {
    await show(tester, opens: false);
    await tester.tap(find.text('Continue in the browser'));
    await tester.pumpAndSettle();
    expect(find.textContaining('https://accounts.example/delete'), findsOneWidget);
  });

  for (final (name, size, letters, theme) in [
    ('dark', const Size(400, 860), 1.0, AppTheme.dark()),
    ('light', const Size(400, 860), 1.0, AppTheme.light()),
    ('small', const Size(360, 640), 1.3, AppTheme.light()),
    ('wide', const Size(1280, 760), 1.0, AppTheme.dark()),
  ]) {
    testWidgets('fits: $name', (tester) async {
      await show(tester, size: size, letters: letters, theme: theme);
      expect(find.text('Continue in the browser').hitTestable(), findsOneWidget);
      await photo(tester, 'delete-$name');
    });
  }

  for (final online in [false, true]) {
    testWidgets('Settings ${online ? 'has it' : 'says nothing of accounts while there are none'}', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view
        ..physicalSize = const Size(400, 6000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final settings = await AppSettings.load();
      final hazards = HazardRepository.sandbox(deviceId: 'me');
      addTearDown(hazards.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppSettings>.value(value: settings),
            ChangeNotifierProvider<HazardRepository>.value(value: hazards),
            Provider<AccountService?>.value(value: online ? service : null),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: SettingsScreen(mapCenter: () => const LatLng(0, 0), onShowWelcome: () {}, openMap: () async => null),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Privacy'), findsOneWidget);
      expect(find.text('Delete your account'), online ? findsOneWidget : findsNothing);
      if (!online) return;
      await tester.tap(find.text('Delete your account'));
      await tester.pumpAndSettle();
      expect(find.byType(DeleteAccountPage), findsOneWidget);
    });
  }
}

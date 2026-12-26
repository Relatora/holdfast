import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/account/account_service.dart';
import 'package:holdfast/account/sign_in_page.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('what is wrong:', () {
    Future<AccountTrouble?> ask(
      Future<http.Response> Function() answer, {
      Future<bool> Function()? elsewhere,
      bool online = true,
    }) => AccountService(
      Uri.parse('https://accounts.example'),
      client: GatedClient(NetworkGate(online: online), MockClient((request) {
        expect(request.url.toString(), 'https://accounts.example/ready');
        return answer();
      })),
      somethingElseAnswers: elsewhere ?? () async => true,
      patience: const Duration(milliseconds: 30),
    ).trouble();
    Never cut() => throw const SocketException('no way there');

    test('nothing', () async => expect(await ask(() async => http.Response('{"ready":true}', 200)), null));

    test('the service, when it says so or says nothing while the rest answers', () async {
      expect(await ask(() async => http.Response('{"error":"try later"}', 503)), AccountTrouble.down);
      expect(await ask(() async => http.Response('<html>Bad gateway</html>', 502)), AccountTrouble.down);
      expect(await ask(() async => cut()), AccountTrouble.down);
      expect(await ask(() => Completer<http.Response>().future), AccountTrouble.down, reason: 'it never answers');
    });

    test('the internet, when nothing answers', () async {
      expect(await ask(() async => cut(), elsewhere: () async => false), AccountTrouble.noInternet);
      expect(await ask(() async => cut(), elsewhere: () async => cut()), AccountTrouble.noInternet);
      expect(await ask(() async => cut(), elsewhere: () => Completer<bool>().future), AccountTrouble.noInternet);
    });

    test('a Wi-Fi with a login page of its own is not the service', () async {
      expect(await ask(() async => http.Response('<html>Welcome to our hotel</html>', 200)), AccountTrouble.noInternet);
    });

    test('its limit for the day', () async {
      expect(await ask(() async => http.Response('error code: 1027', 503)), AccountTrouble.busy);
      expect(await ask(() async => http.Response('', 429)), AccountTrouble.busy);
    });

    test('offline mode, without asking anybody', () async {
      expect(await ask(() async => fail('asked'), online: false), AccountTrouble.offlineMode);
    });
  });

  testWidgets('down: says what still works, tries again the same way, and never keeps anybody', (tester) async {
    AccountTrouble? trouble = AccountTrouble.down;
    final went = <SignInWay>[];
    var notNow = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: SignInPage(trouble: () async => trouble, onSignIn: went.add, onNotNow: () => notNow++),
      ),
    );
    expect(find.byType(AccountTroubleCard), findsNothing);
    await tester.tap(find.text('Continue with Facebook'));
    await tester.pumpAndSettle();
    expect(find.text(AccountTrouble.down.title), findsOneWidget);
    expect(find.text(AccountTrouble.meanwhile), findsOneWidget);
    expect(find.text(AccountTrouble.danger), findsOneWidget);
    expect(went, isEmpty, reason: 'nobody is sent to a browser that shows an error');

    await tester.ensureVisible(find.text(SignInPage.notNow));
    await tester.tap(find.text(SignInPage.notNow));
    expect(notNow, 1);

    trouble = null;
    await tester.ensureVisible(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(went, [SignInWay.facebook]);
    expect(find.byType(AccountTroubleCard), findsNothing);
  });

  testWidgets('while it waits for an answer, "not now" works and a second press does nothing', (tester) async {
    final answer = Completer<AccountTrouble?>();
    var asked = 0, notNow = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: SignInPage(
          trouble: () {
            asked++;
            return answer.future;
          },
          onSignIn: (_) {},
          onNotNow: () => notNow++,
        ),
      ),
    );
    await tester.tap(find.text('Continue with Google'));
    await tester.pump();
    await tester.tap(find.text('Continue with Facebook'));
    await tester.tap(find.text(SignInPage.notNow));
    expect((asked, notNow), (1, 1));
    await tester.pumpWidget(const SizedBox());
    answer.complete(AccountTrouble.down); // Gone meanwhile: nobody is told.
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  for (final trouble in AccountTrouble.values) {
    testWidgets('fits a small phone with large letters: ${trouble.name}', (tester) async {
      tester.view
        ..physicalSize = const Size(360, 640)
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: SignInPage(trouble: () async => trouble, onSignIn: (_) {}, onNotNow: () {}),
        ),
      );
      await tester.ensureVisible(find.text('Continue with Google'));
      await tester.tap(find.text('Continue with Google'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // Without having to look for them.
      expect(find.text('Try again').hitTestable(), findsOneWidget);
      expect(find.text(SignInPage.notNow).hitTestable(), findsOneWidget);
    });
  }
}

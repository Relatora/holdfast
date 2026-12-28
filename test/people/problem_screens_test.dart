import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/contamination/contaminants.dart';
import 'package:holdfast/contamination/sample.dart';
import 'package:holdfast/contamination/sample_sheet.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/hazards/hazard_repository.dart';
import 'package:holdfast/hazards/hazard_sheets.dart';
import 'package:holdfast/people/blocked_people_screen.dart';
import 'package:holdfast/people/complaints.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo.dart';

final _t0 = DateTime.utc(2026, 12, 28, 12);

HazardEvent _report(String id, String by, {bool official = false}) => HazardEvent.report(
  'e-$id',
  Hazard(
    id: id,
    type: HazardType.flood,
    severity: HazardSeverity.high,
    latitude: 10,
    longitude: 20,
    description: 'All of the town is under water',
    reportedBy: by,
    reportedAt: _t0,
    official: official,
  ),
);

void main() {
  late HazardRepository repo;
  late Complaints complaints;
  late AppSettings settings;
  late List<Map<String, Object?>> got;
  late bool signal, silent;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'batterySaver': true});
    settings = await AppSettings.load();
    got = [];
    signal = true;
    silent = false;
    repo = HazardRepository(deviceId: 'me', clock: () => _t0.add(const Duration(minutes: 5)));
    complaints = Complaints(
      baseUrl: 'http://server',
      deviceId: 'me',
      client: MockClient((request) async {
        if (silent) return Completer<http.Response>().future;
        if (!signal) throw http.ClientException('no signal');
        got.add((jsonDecode(request.body) as Map).cast());
        return http.Response('', 204);
      }),
    );
  });
  tearDown(() {
    complaints.dispose();
    repo.dispose();
  });

  Future<void> open(
    WidgetTester tester, {
    String by = 'liar',
    bool official = false,
    Size size = const Size(400, 860),
    double letters = 1,
    ThemeData? theme,
  }) async {
    await ownLetters(tester);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    repo.receive([_report('h', by, official: official)]);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: repo),
          ChangeNotifierProvider.value(value: settings),
          Provider.value(value: complaints),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme ?? AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(letters)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  TextButton(onPressed: () => showHazardDetailsSheet(context, 'h'), child: const Text('open')),
                  TextButton(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(builder: (_) => const BlockedPeopleScreen()),
                    ),
                    child: const Text('people'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('a problem is told, and the report stays on the map', (tester) async {
    await open(tester);
    await tap(tester, 'Report a problem');
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Send')).onPressed, isNull);
    await tap(tester, 'Insults, threats or hate');
    await tap(tester, 'Send');
    expect(got.single, allOf(containsPair('about', 'h'), containsPair('person', 'liar'), containsPair('reason', 'abuse')));
    expect(find.textContaining('Thank you, it was sent.'), findsOneWidget);
    expect(find.textContaining('The report stays on the map'), findsOneWidget);
    expect(repo.hazards, hasLength(1));
    await photo(tester, 'problem-sent');
  });

  testWidgets('"something else" wants words, and the person can be blocked with it', (tester) async {
    signal = false;
    await open(tester);
    await tap(tester, 'Report a problem');
    await tap(tester, 'Something else');
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Send')).onPressed, isNull);
    await tester.enterText(find.byType(TextField), 'It is my garden pond');
    await tap(tester, 'Block this person too');
    await tap(tester, 'Send');
    expect(find.textContaining('goes out when the server can be reached'), findsOneWidget);
    expect(repo.hazards, isEmpty);
    expect(complaints.waiting, 1);
    complaints.dispose();
  });

  testWidgets('a server that never answers keeps nobody waiting', (tester) async {
    silent = true;
    await open(tester);
    await tap(tester, 'Report a problem');
    await tap(tester, 'Advertising or nonsense');
    await tap(tester, 'Send');
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('goes out when the server can be reached'), findsOneWidget);
    expect(complaints.waiting, 1);
    // The request gives up, and leaves only the timer for the next try.
    await tester.pump(const Duration(seconds: 9));
    complaints.dispose();
  });

  testWidgets('a reading has them too', (tester) async {
    await open(tester);
    Navigator.of(tester.element(find.text('Flood'))).pop();
    final sample = Sample(
      id: 's',
      contaminant: Contaminant.values.first,
      value: 1,
      method: SampleMethod.values.first,
      latitude: 10,
      longitude: 20,
      reportedBy: 'liar',
      reportedAt: _t0,
      note: 'Next to the old mill',
    );
    repo.receive([HazardEvent.sample('s', sampleId: 's', deviceId: 'liar', at: _t0, payload: sample.toJson())]);
    await tester.pumpAndSettle();
    unawaited(showSampleDetailsSheet(tester.element(find.text('open')), 's'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Block this person'));
    await tester.pumpAndSettle();
    await photo(tester, 'problem-reading');
    await tap(tester, 'Block this person');
    await tap(tester, 'Block');
    expect(repo.samples, isEmpty);
    expect(repo.blockedPeople.single.about, endsWith('reading'));
  });

  testWidgets('blocking asks first, can be undone, and is undone in the list too', (tester) async {
    await open(tester);
    await tap(tester, 'Block this person');
    await photo(tester, 'block-ask');
    await tap(tester, 'Cancel');
    expect(repo.hazards, hasLength(1));

    await tap(tester, 'Block this person');
    await tap(tester, 'Block');
    expect(repo.hazards, isEmpty);
    await tap(tester, 'Undo');
    expect(repo.hazards, hasLength(1));

    await tap(tester, 'open');
    await tap(tester, 'Block this person');
    await tap(tester, 'Block');
    await tap(tester, 'people');
    expect(find.text('Flood'), findsOneWidget);
    await photo(tester, 'blocked-people');
    await tap(tester, 'Unblock');
    expect(find.textContaining('You haven\'t blocked anybody'), findsOneWidget);
    expect(repo.hazards, hasLength(1));
  });

  testWidgets('not on your own report, nor on an agency\'s', (tester) async {
    await open(tester, by: 'me');
    expect(find.text('Report a problem'), findsNothing);
    expect(find.text('Block this person'), findsNothing);
  });

  testWidgets('not on an official one', (tester) async {
    await open(tester, by: 'usgs', official: true);
    expect(find.text('Block this person'), findsNothing);
  });

  for (final (name, size, letters, theme) in [
    ('dark', const Size(400, 860), 1.0, AppTheme.dark()),
    ('light', const Size(400, 860), 1.0, AppTheme.light()),
    ('small', const Size(360, 640), 1.3, AppTheme.light()),
    ('night', const Size(400, 860), 1.0, AppTheme.nightVision()),
    ('wide', const Size(1280, 760), 1.0, AppTheme.dark()),
  ]) {
    testWidgets('all of it fits: $name', (tester) async {
      await open(tester, size: size, letters: letters, theme: theme);
      await tester.ensureVisible(find.text('Block this person'));
      await tester.pumpAndSettle();
      await photo(tester, 'problem-$name-1');
      await tap(tester, 'Report a problem');
      await tap(tester, 'It isn\'t true');
      await photo(tester, 'problem-$name-2');
      expect(find.text('Send').hitTestable(), findsOneWidget);
      await tester.ensureVisible(find.text('Block this person too'));
      await tester.pumpAndSettle();
      await photo(tester, 'problem-$name-3');
    });
  }
}

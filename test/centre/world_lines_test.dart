import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/outages_view.dart';
import 'package:holdfast/centre/world_event.dart';
import 'package:holdfast/centre/world_feed.dart';
import 'package:holdfast/centre/world_lines.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo.dart';

/// The lines by the real clock, as the app shows them. What each says is
/// tested beside its own kind; this is about the lines being there, having
/// room, and opening.
void main() {
  Future<WorldFeed> feedWith(List<Map<String, Object?>> events, {List<String>? kinds}) async {
    SharedPreferences.setMockInitialValues({});
    final now = DateTime.now().toUtc();
    final feed = WorldFeed(
      prefs: await SharedPreferences.getInstance(),
      gate: NetworkGate(online: true),
      server: 'http://server',
      client: MockClient((_) async => http.Response('', 503)),
    );
    addTearDown(feed.dispose);
    return feed
      ..picture = WorldPicture.fromJson({
        'now': now.toIso8601String(),
        'from': now.subtract(const Duration(days: 7)).toIso8601String(),
        'sources': [
          for (final kind in kinds ?? ['tsunami', 'weather', 'outage'])
            {
              'name': 'The source of $kind',
              'kinds': [kind],
              'ok': now.subtract(const Duration(minutes: 2, seconds: 5)).toIso8601String(),
            },
        ],
        'events': [
          for (final (i, event) in events.indexed)
            {
              'id': '$i',
              'lat': 44.0,
              'lon': 148.0,
              'level': 3,
              'from': now.subtract(const Duration(hours: 1)).toIso8601String(),
              'at': now.toIso8601String(),
              ...event,
            },
        ],
      });
  }

  Future<void> show(WidgetTester tester, WorldFeed feed, Size size, double letters, ThemeData look) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = letters;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await ownLetters(tester);
    await tester.pumpWidget(
      ChangeNotifierProvider<WorldFeed?>.value(
        value: feed,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: look,
          home: Scaffold(
            body: ListView(children: const [TsunamiTile(), WeatherElsewhereTile(), OutagesTile()]),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  for (final (name, size, letters, look) in [
    ('phone', const Size(400, 860), 1.0, AppTheme.light()),
    ('small', const Size(360, 640), 1.3, AppTheme.dark()),
    ('night', const Size(400, 860), 1.0, AppTheme.nightVision()),
  ]) {
    testWidgets('each line has room and opens its page, $name', (tester) async {
      final feed = await feedWith([
        {
          'kind': 'tsunami',
          'name': 'Kuril Islands',
          'facts': {'state': 'threat', 'magnitude': 7.2},
        },
        {
          'kind': 'weather',
          'name': 'Nunavut',
          'facts': {'what': 'Blizzard warning', 'alerts': 5},
        },
      ]);
      await show(tester, feed, size, letters, look);
      expect(find.textContaining('Tsunami threat, Kuril Islands. Checked 2 minutes ago'), findsOneWidget);
      expect(find.textContaining('One area in the United States or Canada'), findsOneWidget);
      await photo(tester, 'lines-$name');
      for (final (line, inside) in [
        (WorldKind.tsunami.plural, 'go to high ground at once'),
        ('Severe weather elsewhere', 'Every official alert'),
      ]) {
        await tester.tap(find.text(line).first);
        await tester.pumpAndSettle();
        expect(find.textContaining(inside, skipOffstage: false), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
      }
    });
  }

  testWidgets('from a server that knows nothing of them, they say so and open nothing', (tester) async {
    await show(tester, await feedWith([], kinds: ['quake']), const Size(400, 860), 1, AppTheme.light());
    expect(find.text('Not known yet'), findsNWidgets(3));
    await tester.tap(find.text(WorldKind.tsunami.plural));
    await tester.pumpAndSettle();
    expect(find.byType(WorldSheet), findsNothing);
  });
}

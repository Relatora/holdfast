import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/outages_view.dart';
import 'package:holdfast/centre/world_event.dart';
import 'package:holdfast/centre/world_feed.dart';
import 'package:holdfast/credits/ripe_credit.dart';
import 'package:holdfast/home/map_overlays.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'centre_harness.dart' show loadAppFonts;

/// flutter test test/centre/outages_test.dart --dart-define=PICTURES=true
const _pictures = bool.fromEnvironment('PICTURES');

final _now = DateTime.now().toUtc();

Map<String, Object?> _outage(String country, {int hours = 3, int? over, int left = 4, int level = 3}) => {
  'id': 'ris:$country:$hours',
  'kind': 'outage',
  'name': country,
  'lat': 35.0,
  'lon': 38.0,
  'level': level,
  'from': _now.subtract(Duration(hours: hours)).toIso8601String(),
  if (over != null) 'till': _now.subtract(Duration(hours: over)).toIso8601String(),
  'at': _now.toIso8601String(),
  'facts': {'left': left, 'least': left},
  'url': 'https://www.ripe.net/ris',
};

WorldPicture _picture(List<Map<String, Object?>> outages, {bool looked = true, DateTime? at}) => WorldPicture.fromJson({
  'now': (at ?? _now).toIso8601String(),
  'from': _now.subtract(const Duration(days: 7)).toIso8601String(),
  'sources': [
    {
      'name': 'RIPE NCC Routing Information Service',
      'kinds': ['outage'],
      if (looked) 'ok': _now.toIso8601String(),
    },
  ],
  'events': outages,
});

void main() {
  test('says which countries are cut off, and never that none is before it has looked', () {
    String says(List<Map<String, Object?>> outages, {bool looked = true}) =>
        outageStatus(_picture(outages, looked: looked), _now);
    expect(outageStatus(null, _now), 'Not known yet');
    expect(says([], looked: false), 'Not known yet');
    expect(says([]), 'No country is cut off, as far as we know');
    expect(says([_outage('Syria', over: 1)]), 'No country is cut off, as far as we know');
    expect(says([_outage('Syria')]), 'Syria');
    expect(says([_outage('Iraq', level: 1), _outage('Syria')]), 'Syria and Iraq');
    expect(
      says([
        for (final c in ['Syria', 'Iraq', 'Tonga', 'Gabon', 'Chad']) _outage(c),
      ]),
      endsWith('and 3 more'),
    );
    expect(
      outageStatus(_picture([_outage('Syria')], at: _now.subtract(const Duration(hours: 5))), _now),
      'Syria. As it was 5 hours ago',
    );
  });

  test('an outage in words, going on and over', () {
    final on = _picture([_outage('Syria')]).events.single;
    expect(on.kind, WorldKind.outage);
    expect(on.title, 'Internet outage in Syria');
    expect(on.detail, 'Only 4% of its usual networks can be reached');
    expect(on.when(_now), 'Began 3 hours ago');
    expect(_picture([_outage('Syria', over: 1)]).events.single.detail, 'Back again. At worst 4% was reachable');
  });

  Future<void> show(WidgetTester tester, Widget child, {ThemeData? theme}) async {
    await tester.runAsync(loadAppFonts);
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? AppTheme.dark(),
        home: Scaffold(body: SafeArea(child: child)),
      ),
    );
    if (_pictures) {
      await tester.runAsync(
        () => precacheImage(const AssetImage('assets/credits/ripe-ncc.png'), tester.element(find.byType(Scaffold))),
      );
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  for (final (name, theme) in [
    ('dark', AppTheme.dark()),
    ('light', AppTheme.light()),
    ('night', AppTheme.nightVision()),
  ]) {
    testWidgets('the page has the credit the data asks for, $name', (tester) async {
      await show(
        tester,
        OutagesSheet(
          picture: _picture([_outage('Syria'), _outage('Iraq', hours: 30, over: 26, left: 66, level: 1)]),
          now: _now,
        ),
        theme: theme,
      );
      expect(find.text('Syria'), findsOneWidget);
      expect(find.textContaining('lasted 4 h.'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      if (_pictures) {
        await tester.runAsync(() async {
          final view = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
          final image = await view.toImage(Offset.zero & tester.view.physicalSize);
          File('build/outages-$name.png')
              .writeAsBytesSync((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
        });
      }
      await tester.ensureVisible(find.text('What RIPE RIS is'));
      await tester.tap(find.text('What RIPE RIS is'));
      await tester.pumpAndSettle();
      expect(find.text(RipeCredit.description), findsOneWidget);
    });
  }

  testWidgets('it is also under the ©, with the other credits', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    await show(
      tester,
      ChangeNotifierProvider<AppSettings>.value(value: settings, child: const Center(child: AttributionChip())),
    );
    await tester.tap(find.byType(AttributionChip));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(find.byType(RipeCredit), 300, scrollable: find.byType(Scrollable).first);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the line fetches while it is on screen, and stops after', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var asked = 0;
    final feed = WorldFeed(
      prefs: prefs,
      gate: NetworkGate(online: true),
      server: 'http://server',
      client: MockClient((_) async {
        asked++;
        return http.Response('', 503);
      }),
    )..picture = _picture([_outage('Syria')], at: _now.subtract(const Duration(hours: 1)));
    addTearDown(feed.dispose);
    await show(tester, ChangeNotifierProvider<WorldFeed>.value(value: feed, child: const OutagesTile()));
    expect(feed.watched, isTrue);
    expect(asked, 1);
    expect(find.textContaining('Syria. As it was 1 hour ago'), findsOneWidget);
    await tester.tap(find.text('Internet outages'));
    await tester.pumpAndSettle();
    expect(find.byType(RipeCredit), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(feed.watched, isFalse);
  });
}

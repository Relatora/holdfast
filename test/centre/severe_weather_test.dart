import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/world_event.dart';
import 'package:holdfast/centre/world_feed.dart';
import 'package:holdfast/centre/world_lines.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

import '../photo.dart';

final _now = DateTime.utc(2026, 12, 26, 3);
const _services = 'U.S. National Weather Service, and Environment and Climate Change Canada';

Map<String, Object?> _mark(String kind, String what, String places, {int level = 2, int alerts = 3}) => {
  'id': 'alerts:$what:$places',
  'kind': kind,
  'name': places,
  'lat': 44.5,
  'lon': -76.5,
  'level': level,
  'from': _now.subtract(const Duration(hours: 5)).toIso8601String(),
  'at': _now.toIso8601String(),
  'source': _services,
  'facts': {
    'what': what,
    'alerts': alerts,
    'until': _now.add(const Duration(hours: 28)).toIso8601String(),
  },
};

/// [others] is how many minutes ago the warnings of the other countries were
/// checked: null for not yet.
WorldPicture _picture(List<Map<String, Object?>> events, {int? checked = 4, int? others = 1}) => WorldPicture.fromJson({
  'now': _now.toIso8601String(),
  'from': _now.subtract(const Duration(days: 7)).toIso8601String(),
  'sources': [
    {
      'name': 'GDACS',
      'kinds': ['flood'],
      'ok': _now.toIso8601String(),
    },
    {
      'name': _services,
      'kinds': ['weather'],
      if (checked != null) 'ok': _now.subtract(Duration(minutes: checked)).toIso8601String(),
    },
    {
      'name': 'The world\'s national weather services, through the World Meteorological Organization',
      'kinds': ['weather'],
      if (others != null) 'ok': _now.subtract(Duration(minutes: others)).toIso8601String(),
    },
  ],
  'events': events,
});

void main() {
  test('a mark says what, where, how many and until when', () {
    final [snow, wind, fire] = _picture([
      _mark('weather', 'Winter storm warning', 'California, Nevada, Oregon', alerts: 7),
      _mark('weather', 'High wind warning', 'Ontario, New York'),
      _mark('weather', 'Red flag warning', 'Texas', alerts: 1),
    ]).events;
    expect(snow.title, 'Winter storm warnings, California and 2 more');
    expect(snow.detail, '7 official alerts, the last until 27 Dec 07:00 UTC, for California, Nevada and Oregon');
    expect(wind.title, 'High wind warnings, Ontario and New York');
    expect(fire.title, 'Red flag warning, Texas');
    expect(fire.detail, 'One official alert, until 27 Dec 07:00 UTC');
    expect(snow.short, 'Winter storm warnings');
    expect(snow.isPlace, isFalse, reason: 'it is only in the middle of them');
  });

  test('floods keep their kind, and say who told of each', () {
    final events = _picture([
      _mark('flood', 'Flood warning', 'New Jersey, Maine', level: 1, alerts: 63),
      {..._mark('flood', '', 'Indonesia'), 'source': null, 'facts': <String, Object?>{}},
    ]).events;
    expect(events.first.title, 'Flood warnings, New Jersey and Maine');
    expect(events.first.source, _services);
    expect(events.last.title, 'Flood in Indonesia');
    expect(events.last.source, 'GDACS');
    expect(events.last.isPlace, isTrue);
    expect(events.last.rank(_now), greaterThan(events.first.rank(_now)));
  });

  test('more than one watch are watches', () {
    final [two, one] = _picture([
      _mark('flood', 'Flood watch', 'Colombia', alerts: 2),
      _mark('flood', 'Flood watch', 'Peru', alerts: 1),
    ]).events;
    expect(two.title, 'Flood watches, Colombia');
    expect(one.title, 'Flood watch, Peru');
  });

  test('the line in the Hazards list counts the floods as well', () {
    expect(
      elsewhereStatus(
        _picture([
          _mark('flood', 'Flood warning', 'Maine', level: 1),
          _mark('weather', 'Blizzard warning', 'Nunavut', level: 3),
        ]),
        _now,
      ),
      '2 areas around the world, 1 at the highest level. Checked 4 minutes ago',
    );
    expect(
      elsewhereStatus(_picture([], checked: 120), _now),
      'No official warnings that we know of. Last checked 2 hours ago',
    );
    // Half an answer with nothing in it says nothing.
    expect(elsewhereStatus(_picture([], others: null), _now), 'Not known yet');
    expect(elsewhereStatus(_picture([], checked: null), _now), 'Not known yet');
    expect(
      elsewhereStatus(_picture([_mark('weather', 'Heat warning', 'Australia')], checked: null), _now),
      'One area in the world. Checked 1 minute ago',
    );
  });

  for (final (name, size, letters, look) in [
    ('phone', const Size(400, 860), 1.0, AppTheme.light()),
    ('small', const Size(360, 640), 1.3, AppTheme.dark()),
  ]) {
    testWidgets('the page has room on a $name', (tester) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = letters;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await ownLetters(tester);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: look,
          home: Scaffold(
            body: SafeArea(
              child: WorldSheet(
                kind: WorldKind.weather,
                picture: _picture([
                  _mark('weather', 'High wind warning', 'British Columbia, Oregon, Washington, Pacific coast', alerts: 19),
                  _mark('flood', 'Flood warning', 'New Jersey, Maine, Connecticut, Massachusetts', level: 1, alerts: 63),
                  _mark('weather', 'Blizzard warning', 'Nunavut', level: 3, alerts: 1),
                ]),
                now: _now,
              ),
            ),
          ),
        ),
      );
      final gravest = tester.getTopLeft(find.text('Blizzard warning, Nunavut')).dy;
      expect(gravest, lessThan(tester.getTopLeft(find.textContaining('High wind')).dy));
      expect(tester.takeException(), isNull);
      await photo(tester, 'weather-$name');
    });
  }
}

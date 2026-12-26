import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/world_event.dart';
import 'package:holdfast/centre/world_feed.dart';
import 'package:holdfast/centre/world_lines.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

import '../photo.dart';

final _now = DateTime.utc(2026, 12, 18, 14);

/// What the server says of tsunamis, [checked] minutes ago.
WorldPicture _picture(List<Map<String, Object?>> facts, {int? checked = 1}) => WorldPicture.fromJson({
  'now': _now.toIso8601String(),
  'from': _now.subtract(const Duration(days: 7)).toIso8601String(),
  'sources': [
    {
      'name': 'U.S. Tsunami Warning Centers',
      'kinds': ['tsunami'],
      if (checked != null) 'ok': _now.subtract(Duration(minutes: checked)).toIso8601String(),
    },
  ],
  'events': [
    for (final (i, f) in facts.indexed)
      {
        'id': 'tsunami:$i',
        'kind': 'tsunami',
        'name': 'Kuril Islands',
        'lat': 43.8,
        'lon': 147.7,
        'level': f['state'] == 'advisory' ? 2 : 3,
        'from': _now.subtract(const Duration(minutes: 56)).toIso8601String(),
        if (f['ended'] != null) 'till': _now.subtract(const Duration(minutes: 24)).toIso8601String(),
        'at': _now.toIso8601String(),
        'facts': {'magnitude': 7.2, ...f},
      },
  ],
});

WorldEvent _event(Map<String, Object?> facts) => eventsOf(_picture([facts]), WorldKind.tsunami).single;

void main() {
  test('a threat says whose coasts it is for', () {
    final threat = _event({'state': 'threat', 'says': 'Coasts named: Japan.'});
    expect(threat.title, 'Tsunami threat, Kuril Islands');
    expect(threat.detail, 'After a magnitude 7.2 earthquake. Coasts named: Japan');
    expect(threat.isUrgent(_now), isTrue);
    expect(_event({'state': 'open'}).title, 'Possible tsunami, Kuril Islands');
    expect(_event({'state': 'open'}).detail, contains('still working out'));
  });

  test('a tsunami comes before everything else that is as grave', () {
    final threat = _event({'state': 'threat'});
    for (final kind in WorldKind.values) {
      if (kind == WorldKind.tsunami || kind == WorldKind.people) continue;
      final other = WorldEvent(
        id: kind.name,
        kind: kind,
        name: '',
        lat: 0,
        lon: 0,
        level: 3,
        from: threat.from,
        at: threat.at,
        facts: const {'magnitude': 7.2},
      );
      expect(threat.rank(_now), greaterThan(other.rank(_now)), reason: kind.name);
    }
  });

  test('however one ends, Holdfast never says that it is safe', () {
    for (final (ended, words) in [
      ('cancelled', 'Cancelled by the warning centre. Local officials say when it is safe'),
      ('passed', 'The warning centre says the threat has passed. Local officials say when it is safe'),
      ('silent', 'No newer word from the warning centre. Local officials know more'),
    ]) {
      expect(_event({'state': 'threat', 'ended': ended}).detail, contains(words));
    }
  });

  group('the line in the Hazards list', () {
    test('says none only when it has just been checked', () {
      expect(
        tsunamiStatus(_picture([]), _now),
        'No warnings out for the Pacific, the Caribbean or North America. Checked 1 minute ago',
      );
      expect(tsunamiStatus(_picture([], checked: 180), _now), 'There were no warnings out. Last checked 3 hours ago');
      expect(tsunamiStatus(_picture([], checked: null), _now), 'Not known yet');
      expect(tsunamiStatus(null, _now), 'Not known yet');
    });

    test('leads with what is going on, and leaves out what is over', () {
      final both = _picture([
        {'state': 'warning', 'ended': 'cancelled'},
        {'state': 'advisory'},
      ]);
      expect(tsunamiStatus(both, _now), 'Tsunami advisory, Kuril Islands. Checked 1 minute ago');
    });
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
                kind: WorldKind.tsunami,
                picture: _picture([
                  {
                    'state': 'warning',
                    'says':
                        'The Tsunami Warning remains in effect for the coastal areas of Alaska from Attu, Alaska '
                        'to Samalga Pass, Alaska.',
                  },
                  {'state': 'threat', 'ended': 'passed'},
                ]),
                now: _now,
              ),
            ),
          ),
        ),
      );
      expect(find.textContaining('go to high ground at once', skipOffstage: false), findsOneWidget);
      expect(tester.takeException(), isNull);
      await photo(tester, 'tsunami-$name');
    });
  }
}

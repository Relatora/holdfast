import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/outlook/outlook_text.dart';
import 'package:holdfast/weather/weather_alert.dart';
import 'package:latlong2/latlong.dart';

/// Real alerts of 23 December 2026, some texts shortened.
final _samples = jsonDecode(File('test/weather/samples.json').readAsStringSync()) as Map<String, dynamic>;
final _nws = parseNws(_samples['nws'] as Map<String, dynamic>);
final _canada = parseCanada(_samples['canada'] as Map<String, dynamic>);

final _now = DateTime(2026, 12, 23, 9);
String _clock(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';
const _clear = Statement('All clear around you', 'No hazards reported on your map.', OutlookState.clear);

WeatherAlert _alert({
  String name = 'High wind warning',
  AlertLevel level = AlertLevel.serious,
  int from = -1,
  int until = 5,
  String advice = 'Stay away from windows.',
  List<List<LatLng>> rings = const [],
}) => WeatherAlert(
  key: name,
  source: AlertSource.nws,
  name: name,
  level: level,
  from: _now.add(Duration(hours: from)),
  until: _now.add(Duration(hours: until)),
  advice: advice,
  rings: rings,
);

Statement _say(List<WeatherAlert> alerts, {Statement says = _clear, int ahead = 0, bool here = true}) {
  final at = _now.add(Duration(hours: ahead));
  return withWeather(says, leadingAlert(alerts, at), at, now: _now, here: here, clock: _clock);
}

void main() {
  test('grades the US alerts', () {
    final levels = {for (final a in _nws) a.name: a.level};
    expect(levels['Severe thunderstorm warning'], AlertLevel.act, reason: 'the service says: shelter');
    expect(levels['Flood warning'], AlertLevel.serious, reason: 'a river in flood for days is no reason for red');
    expect(levels['Blizzard warning'], AlertLevel.serious);
    expect(levels['Tornado watch'], AlertLevel.serious);
    expect(levels['Winter storm warning'], AlertLevel.serious);
    expect(levels['Freeze warning'], AlertLevel.note, reason: 'it is about plants');
    expect(levels['Flood watch'], AlertLevel.note);
    expect(levels['Wind advisory'], AlertLevel.note);
    expect(levels['Special weather statement'], AlertLevel.note);
  });

  test('a nuclear plant, radiation or an order to get inside outranks every storm', () {
    // What the US service sends when an authority asks: these are graded
    // no higher than "Severe", and some carry no instruction at all.
    List<WeatherAlert> grave(
      String event, {
      String severity = 'Severe',
      String urgency = 'Expected',
      String status = 'Actual',
    }) => parseNws({
      'features': [
        {
          'properties': {
            'event': event,
            'onset': '2026-12-23T08:00:00-05:00',
            'expires': '2026-12-23T14:00:00-05:00',
            'severity': severity,
            'urgency': urgency,
            'status': status,
            'areaDesc': 'Lambton',
            'description': 'A general emergency has been declared.',
          },
          'geometry': null,
        },
      ],
    });

    for (final event in graveAlerts) {
      expect(grave(event).single.level, AlertLevel.act, reason: event);
      expect(
        grave(event, severity: 'Moderate', urgency: 'Future').single.level,
        AlertLevel.act,
        reason: '$event, graded milder',
      );
    }
    expect(graveAlerts, contains('Nuclear Power Plant Warning'));

    // Over, cancelled or all clear still goes, whatever it is about.
    expect(grave('Nuclear Power Plant Warning', urgency: 'Past'), isEmpty);
    // So does a drill: plants and emergency offices run them.
    for (final status in ['Exercise', 'Test', 'Draft', 'System']) {
      expect(grave('Nuclear Power Plant Warning', status: status), isEmpty, reason: status);
    }

    // And it leads, before a storm that the service calls extreme.
    final storm = _alert(name: 'Severe thunderstorm warning', level: AlertLevel.act);
    final plant = grave('Nuclear Power Plant Warning').single;
    expect(
      leadingAlert([storm, plant], plant.from.add(const Duration(minutes: 30)))?.name,
      'Nuclear power plant warning',
    );
  });

  test('leaves out what is over', () {
    final raw = (_samples['nws']['features'] as List).length;
    expect(_nws, hasLength(raw - 1));
    final ended = (_samples['canada']['features'] as List).where((f) => f['properties']['status_en'] == 'ended');
    expect(ended, isNotEmpty);
    expect(_canada, hasLength((_samples['canada']['features'] as List).length - ended.length));
  });

  test('grades the Canadian ones by their colour', () {
    Map<String, dynamic> body(String name, String type, String? colour) => {
      'features': [
        {
          'geometry': null,
          'properties': {
            ...(_samples['canada']['features'] as List).first['properties'] as Map<String, dynamic>,
            'alert_name_en': name,
            'alert_type': type,
            'risk_colour_en': colour,
            'status_en': 'issued',
          },
        },
      ],
    };
    AlertLevel level(String name, String type, String? colour) => parseCanada(body(name, type, colour)).single.level;
    expect(level('snowfall warning', 'warning', 'yellow'), AlertLevel.note);
    expect(level('snowfall warning', 'warning', 'orange'), AlertLevel.serious);
    expect(level('blizzard warning', 'warning', 'red'), AlertLevel.act);
    expect(level('tornado warning', 'warning', 'yellow'), AlertLevel.act, reason: 'whatever its colour');
    expect(level('tornado watch', 'watch', 'yellow'), AlertLevel.serious);
    expect(level('special weather statement', 'statement', null), AlertLevel.note);
  });

  test('an update of an alert keeps its key', () {
    final feature = jsonDecode(jsonEncode((_samples['nws']['features'] as List).first)) as Map<String, dynamic>;
    final before = parseNws({
      'features': [feature],
    }).single;
    final code = (feature['properties']['parameters']['VTEC'] as List).first as String;
    feature['properties']['parameters']['VTEC'] = [code.replaceFirst(RegExp(r'O\.[A-Z]{3}\.'), 'O.CON.')];
    expect(
      parseNws({
        'features': [feature],
      }).single.key,
      before.key,
    );
  });

  test('the bulletin\'s address and sender are left out', () {
    expect(
      unwrapped(
        'FFWMOB\n\nThe National Weather Service in Mobile has extended the\n\n* Flash Flood Warning for...\nBaldwin County',
      ),
      '* Flash Flood Warning for... Baldwin County',
    );
    expect(unwrapped('Heavy snow.\nStay home.'), 'Heavy snow. Stay home.');
  });

  test('a flood without an end says so', () {
    final flood = jsonDecode(
      jsonEncode((_samples['nws']['features'] as List).firstWhere((f) => f['properties']['event'] == 'Flood Warning')),
    ) as Map<String, dynamic>;
    flood['properties']['onset'] = '2026-12-23T08:00:00Z';
    flood['properties']['ends'] = null;
    final alert = parseNws({
      'features': [flood],
    }).single;
    expect(alertHours(alert, _now, _clock), 'until further notice');
    final kept = WeatherAlert.fromJson(jsonDecode(jsonEncode(alert.toJson())) as Map<String, dynamic>);
    expect(_say([kept]).detail, startsWith('Until further notice. '));
    // A statement carries no code, and ends when it expires.
    flood['properties']['parameters'] = <String, dynamic>{};
    expect(
      alertHours(
        parseNws({
          'features': [flood],
        }).single,
        _now,
        _clock,
      ),
      isNot(contains('further')),
    );
  });

  test('reads as text, not as a teleprinter', () {
    expect(
      unwrapped('Turn around, don\'t drown when\nencountering flooded roads.\n\n* Until noon.\n* Later.'),
      'Turn around, don\'t drown when encountering flooded roads.\n\n* Until noon.\n* Later.',
    );
    expect(
      firstSentences('Call 5 1 1 or visit 511mn.org for roads. Stay home. ${'x' * 200}.'),
      'Call 5 1 1 or visit 511mn.org for roads. Stay home.',
    );
    expect(firstSentences('x' * 300), isEmpty, reason: 'never half a sentence');
  });

  test('every real alert survives being kept', () {
    for (final a in [..._nws, ..._canada]) {
      final back = WeatherAlert.fromJson(jsonDecode(jsonEncode(a.toJson())) as Map<String, dynamic>);
      expect(back.toJson(), a.toJson());
    }
  });

  test('holds inside its outline and just past it', () {
    final square = [
      [
        const LatLng(45, -76),
        const LatLng(45, -75),
        const LatLng(46, -75),
        const LatLng(46, -76),
        const LatLng(45, -76),
      ],
    ];
    final alert = _alert(rings: square);
    expect(alert.covers(const LatLng(45.5, -75.5)), isTrue);
    expect(alert.covers(const LatLng(44.995, -75.5)), isTrue, reason: '550 m outside');
    expect(alert.covers(const LatLng(45.5, -74.99)), isTrue, reason: '780 m outside');
    expect(alert.covers(const LatLng(44.98, -75.5)), isFalse, reason: '2.2 km outside');
    expect(_alert().covers(const LatLng(0, 0)), isTrue, reason: 'without an outline it holds where it was asked for');
  });

  group('the panel', () {
    test('only a grave alert changes it', () {
      expect(_say([_alert(level: AlertLevel.note)]).headline, 'All clear around you');
      final says = _say([_alert()]);
      expect(says.headline, 'High wind warning where you are');
      expect(says.detail, 'Until 14:00. Stay away from windows.');
      expect(says.state, OutlookState.soon);
      expect(_say([_alert(level: AlertLevel.act)]).state, OutlookState.now);
      expect(_say([_alert()], here: false).headline, 'High wind warning at this spot');
    });

    test('gives time to get ready, and follows the dial', () {
      final later = [_alert(level: AlertLevel.act, from: 3, until: 30)];
      expect(_say(later).headline, 'High wind warning from 12:00');
      expect(_say(later).state, OutlookState.soon);
      expect(_say(later, ahead: 4).state, OutlookState.now);
      expect(_say(later, ahead: 4).detail, startsWith('Until 15:00 Thursday.'));
      expect(_say([_alert(from: 9, until: 12)]).state, OutlookState.clear, reason: 'too far off for the dial');
      expect(_say([_alert(until: 2)], ahead: 3).state, OutlookState.clear, reason: 'over by then');
    });

    test('the gravest leads', () {
      final says = _say([_alert(), _alert(name: 'Tornado warning', level: AlertLevel.act)]);
      expect(says.headline, 'Tornado warning where you are');
    });

    test('a hazard on the spot is never hidden by the weather', () {
      const cloud = Statement('Smoke reaches you in 2 h', 'Leave.', OutlookState.soon);
      expect(_say([_alert()], says: cloud).headline, cloud.headline, reason: 'the nearer danger goes first');
      final both = _say([_alert(level: AlertLevel.act)], says: cloud);
      expect(both.headline, 'High wind warning where you are');
      expect(both.detail, contains('Also: Smoke reaches you in 2 h.'));
    });

    test('every real alert says something whole', () {
      for (final a in [..._nws, ..._canada].where((a) => a.level.turnsPanel)) {
        final at = a.from.add(const Duration(minutes: 1));
        final says = withWeather(_clear, leadingAlert([a], at), at, now: at, here: true, clock: _clock);
        expect(says.headline, '${a.name} where you are');
        expect(says.detail, matches(RegExp(r'^Until .+\. .+[.!?]$')), reason: a.name);
        expect(says.detail.length, lessThan(230), reason: a.name);
        expect(says.detail, isNot(contains('\n')));
      }
    });
  });
}

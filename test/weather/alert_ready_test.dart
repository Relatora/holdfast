import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/weather/alert_ready.dart';
import 'package:holdfast/weather/weather_alert.dart';
import 'package:holdfast/weather/weather_service.dart';
import 'package:holdfast/weather/weather_view.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo.dart';

const _charlottetown = LatLng(46.24, -63.13), _sarnia = LatLng(42.97, -82.4), _toronto = LatLng(43.7, -79.4);
const _pei = '46.4254,-63.0793 46.5775,-63.6316 46.0031,-63.4 46.0,-62.9 46.4254,-63.0793';
const _lambton = '42.8,-82.6 43.2,-82.6 43.2,-82.0 42.8,-82.0 42.8,-82.6';

/// A file as the NAAD System writes them, with the parts that matter here.
String _file({
  String id = 'A-1',
  String status = 'Actual',
  String type = 'Alert',
  String layer = 'layer:SOREM:1.0',
  List<(String, DateTime)> about = const [],
  String event = 'Civil Emergency',
  String code = 'civilEmerg',
  String headline = 'Landline Phone Disruption',
  String text = 'Some customers have no telephone service. The 9-1-1 network is not affected.',
  String response = 'Prepare',
  String urgency = 'Immediate',
  String severity = 'Extreme',
  String certainty = 'Observed',
  String language = 'en-CA',
  String area = '<polygon>$_pei</polygon>',
  DateTime? sent,
  Duration lasts = const Duration(hours: 8),
}) {
  final at = (sent ?? DateTime.now().subtract(const Duration(minutes: 10))).toUtc();
  String info(String language) =>
      '<info><language>$language</language><category>Security</category>'
      '<event>${language == 'fr-CA' ? 'Urgence civile' : event}</event><responseType>$response</responseType>'
      '<urgency>$urgency</urgency><severity>$severity</severity><certainty>$certainty</certainty>'
      '<eventCode><valueName>profile:CAP-CP:Event:0.4</valueName><value>$code</value></eventCode>'
      '<effective>${at.toIso8601String()}</effective><expires>${at.add(lasts).toIso8601String()}</expires>'
      '<senderName>EMO</senderName><headline>$headline</headline><description>$text</description>'
      '<instruction>Use a mobile phone.</instruction>'
      '<parameter><valueName>layer:SOREM:1.0:Broadcast_Immediately</valueName><value>Yes</value></parameter>'
      '<area><areaDesc>The warned area</areaDesc>$area'
      '<geocode><valueName>profile:CAP-CP:Location:0.3</valueName><value>1102</value></geocode></area></info>';
  return '<?xml version="1.0" encoding="UTF-8"?><alert xmlns="urn:oasis:names:tc:emergency:cap:1.2">'
      '<identifier>$id</identifier><sender>EMO</sender><sent>${at.toIso8601String()}</sent>'
      '<status>$status</status><msgType>$type</msgType><scope>Public</scope>'
      '<code>profile:CAP-CP:0.4</code><code>$layer</code>'
      '<references>${[for (final (id, at) in about) 'EMO,$id,${at.toUtc().toIso8601String()}'].join(' ')}</references>'
      '${language == 'both' ? info('fr-CA') + info('en-CA') : info(language)}</alert>';
}

String _entry(String name, {String status = 'Actual', String author = 'PEI EMO'}) =>
    '<entry><id>tag:$name</id><title>x</title><author><name>$author</name></author>'
    '<link href="http://capcp1.naad-adna.pelmorex.com/2026-12-31/$name.xml" rel="alternate"/>'
    '<category term="status=$status"/><category term="language=en-CA"/></entry>';

String _list(Iterable<String> entries) =>
    '<?xml version="1.0"?><feed xmlns="http://www.w3.org/2005/Atom" xmlns:georss="http://www.georss.org/georss">'
    '<title>NAAD</title>${entries.join()}</feed>';

WeatherAlert? _said(String file) => parseAlertReady(file).alerts.firstOrNull;

void main() {
  group('the list', () {
    test('leads to the files, encrypted, without tests and without the weather', () {
      final files = parseAlertReadyList(
        _list([
          _entry('new'),
          _entry('new'), // the same file again, for its French part
          _entry('test', status: 'Test'),
          _entry('snow', author: 'Environment Canada'),
          _entry('smoke', author: 'Environnement Canada,  Santé Alberta'),
          _entry('old'),
        ]),
      );
      expect(files.map((u) => u.toString()), [
        'https://capcp1.naad-adna.pelmorex.com/2026-12-31/old.xml',
        'https://capcp1.naad-adna.pelmorex.com/2026-12-31/new.xml',
      ]);
    });

    test('leads nowhere else', () {
      final feed = _list([_entry('a')]).replaceFirst('capcp1.naad-adna.pelmorex.com', 'pelmorex.com.example.org');
      expect(parseAlertReadyList(feed), isEmpty);
    });

    test('a page that is no list is not an empty one', () {
      expect(() => parseAlertReadyList('<html><body>Down</body></html>'), throwsFormatException);
      expect(() => parseAlertReadyList(''), throwsA(anything));
    });
  });

  group('one alert', () {
    test('says what it is, where and until when', () {
      final alert = _said(_file())!;
      expect(alert.name, 'Landline Phone Disruption', reason: '"Civil emergency" says nothing');
      expect(alert.advice, 'Use a mobile phone.');
      expect(alert.covers(_charlottetown), isTrue);
      expect(alert.covers(_sarnia), isFalse);
      expect(alert.until.difference(alert.from), const Duration(hours: 8));
      expect(alert.emergency, isTrue);
    });

    test('is graded by what it is about, and not by its sender', () {
      AlertLevel? level(
        String code, {
        String response = 'Prepare',
        String urgency = 'Immediate',
        String sure = 'Observed',
      }) => _said(_file(code: code, response: response, urgency: urgency, certainty: sure))?.level;
      // Both came as extreme and immediate on 31 December 2026.
      expect(level('silver'), AlertLevel.note);
      expect(level('civilEmerg'), AlertLevel.serious);
      expect(level('amber'), AlertLevel.note);
      expect(level('radiological'), AlertLevel.act);
      expect(level('chemical'), AlertLevel.act);
      expect(level('civilEmerg', response: 'Shelter'), AlertLevel.act);
      expect(level('dangerPerson', response: 'Evacuate'), AlertLevel.act);
      expect(level('newlyInvented'), AlertLevel.note, reason: 'a line, and never nothing');
      expect(level('chemical', urgency: 'Future'), AlertLevel.note);
      expect(level('chemical', sure: 'Possible'), AlertLevel.note);
    });

    test('is nothing when it is a test, over, or the weather', () {
      expect(_said(_file(code: 'testMessage')), isNull, reason: 'the public tests are "actual" alerts');
      expect(_said(_file(status: 'Test')), isNull);
      expect(_said(_file(status: 'Exercise')), isNull);
      expect(_said(_file(type: 'Cancel')), isNull);
      expect(_said(_file(urgency: 'Past')), isNull);
      expect(_said(_file(response: 'AllClear')), isNull);
      expect(_said(_file(layer: 'layer:EC-MSC-SMC:1.0')), isNull);
    });

    test('without an outline it is on nobody’s map, instead of on everybody’s', () {
      expect(_said(_file(area: '')), isNull);
      expect(_said(_file(area: '<polygon>nonsense</polygon>')), isNull);
    });

    test('a circle is an outline too', () {
      final alert = _said(_file(area: '<circle>46.24,-63.13 5</circle>'))!;
      expect(alert.covers(_charlottetown), isTrue);
      expect(alert.covers(const LatLng(46.27, -63.13)), isTrue);
      expect(alert.covers(const LatLng(46.32, -63.13)), isFalse);
    });

    test('is read in English once, and in French when there is nothing else', () {
      expect(parseAlertReady(_file(language: 'both')).alerts, hasLength(1));
      expect(_said(_file(language: 'both', code: 'other', headline: ''))!.name, 'Civil emergency');
      final french = _said(_file(language: 'fr-CA', code: 'chemical', headline: 'Fuite de gaz'))!;
      expect(french.name, 'Chemical hazard');
      expect(french.text, startsWith('Fuite de gaz.'));
    });

    test('a nuclear plant in trouble is one, whatever code it gets', () {
      expect(_said(_file(code: 'radiological'))!.nuclear, isTrue);
      final plant = _said(_file(headline: 'Incident at the Nuclear Generating Station', text: 'No action is needed.'))!;
      expect((plant.name, plant.nuclear, plant.emergency), (nuclearStation, true, false));
      expect(plant.level, AlertLevel.serious);
      expect(_said(_file(code: 'other', headline: 'Urgence nucléaire', language: 'fr-CA'))!.level, AlertLevel.serious);
      final truck = _said(_file(code: 'hazmat', text: 'A truck lost radioactive material.'))!;
      expect((truck.name, truck.nuclear), (radiologicalHazard, true));
      expect(plant.level, AlertLevel.serious, reason: 'nobody was told to get inside');
      expect(_said(_file(code: 'silver', text: 'Works at the nuclear plant.'))!.nuclear, isFalse);
    });
  });

  test('a hospital is no nuclear plant, and good news no bad news', () {
    for (final text in [
      'The nuclear medicine and radiology departments are closed.',
      'Le service de médecine nucléaire est fermé.',
      'A loud noise was heard. This is not a nuclear emergency.',
      'There was no radioactive release.',
    ]) {
      expect(
        _said(_file(headline: 'Service notice', text: text))!.nuclear,
        isFalse,
        reason: text,
      );
    }
  });

  group('while the app is open', () {
    late AppSettings settings;
    late SharedPreferences prefs;
    late DateTime now;
    late Map<String, String> files;
    late List<Uri> asked;
    late Set<String> down;

    AlertReady start({NetworkGate? gate}) {
      final ready = AlertReady(
        prefs: prefs,
        settings: settings,
        gate: gate ?? NetworkGate(),
        clock: () => now,
        service: AlertReadyService(
          client: MockClient((r) async {
            asked.add(r.url);
            if (down.any(r.url.toString().contains)) return http.Response('', 503);
            if (r.url.host.startsWith('rss')) return http.Response(_list(files.keys.map(_entry)), 200);
            final file = files[r.url.pathSegments.last.replaceFirst('.xml', '')];
            return file == null ? http.Response('', 404) : http.Response.bytes(file.codeUnits, 200);
          }),
        ),
      );
      addTearDown(ready.dispose);
      return ready;
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      settings = await AppSettings.load();
      now = DateTime.now();
      files = {'one': _file()};
      asked = [];
      down = {};
    });

    test('each file is got once, and the list every five minutes', () async {
      final ready = start();
      await ready.want();
      expect(ready.at(_charlottetown), hasLength(1));
      expect(ready.at(_toronto), isEmpty);
      expect(asked, hasLength(2));
      expect(asked.every((u) => u.query.isEmpty), isTrue, reason: 'it says nothing about where you are');
      await ready.want();
      expect(asked, hasLength(2));
      now = now.add(const Duration(minutes: 6));
      await ready.want();
      expect(asked, hasLength(3), reason: 'the list, and no file again');
    });

    test('an update takes the place of the first, and is the same alert', () async {
      final ready = start(), at = now.subtract(const Duration(minutes: 10));
      await ready.want();
      final key = ready.at(_charlottetown).single.key;
      files = {
        'two': _file(id: 'A-2', type: 'Update', about: [('A-1', at)], headline: 'Phones are back in part', sent: now),
        ...files,
      };
      now = now.add(const Duration(minutes: 6));
      await ready.want();
      expect(ready.at(_charlottetown).single.name, 'Phones are back in part');
      expect(ready.at(_charlottetown).single.key, key);
    });

    test('a third message that only knows the second is still the same alert', () async {
      final ready = start(), at = now.subtract(const Duration(minutes: 10));
      await ready.want();
      final key = ready.at(_charlottetown).single.key;
      files = {
        'two': _file(id: 'A-2', type: 'Update', about: [('A-1', at)], sent: now),
      };
      now = now.add(const Duration(minutes: 6));
      await ready.want();
      now = now.add(const Duration(minutes: 6));
      await ready.want();
      files = {
        'three': _file(id: 'A-3', type: 'Update', about: [('A-2', at)], sent: now),
      };
      now = now.add(const Duration(minutes: 6));
      await ready.want();
      expect(ready.at(_charlottetown).single.key, key);
    });

    test('two in one message are two, each with its own area', () async {
      String part(String file) => file.substring(file.indexOf('<info>'), file.indexOf('</alert>'));
      final gas = _file(code: 'chemical', area: '<polygon>$_lambton</polygon>');
      files = {'both': _file().replaceFirst('</alert>', '${part(gas)}${part(gas)}</alert>')};
      final ready = start();
      await ready.want();
      expect(ready.at(_charlottetown), hasLength(1));
      expect(ready.at(_sarnia).map((a) => a.key).toSet(), hasLength(2));
    });

    test('a slow answer is waited for, instead of asking again', () async {
      final ready = start(), first = ready.want();
      now = now.add(const Duration(minutes: 2));
      await ready.want();
      await first;
      expect(asked, hasLength(2), reason: 'one list and one file');
    });

    test('a first check that missed something is still no check after a restart', () async {
      down = {'capcp'};
      final ready = start();
      await ready.want();
      expect(start().checkedAt, isNull);
    });

    test('called off, it does not come back when that message leaves the list', () async {
      final ready = start(), at = now.subtract(const Duration(minutes: 10));
      await ready.want();
      files = {
        'end': _file(id: 'A-9', type: 'Cancel', about: [('A-1', at)], sent: now),
      };
      for (var i = 0; i < 3; i++) {
        now = now.add(const Duration(minutes: 6));
        await ready.want();
        expect(ready.at(_charlottetown), isEmpty);
        if (i == 0) files = {};
      }
    });

    test('it is gone once it is called off, and when it expires', () async {
      final ready = start(), at = now.subtract(const Duration(minutes: 10));
      await ready.want();
      files = {
        'end': _file(id: 'A-9', type: 'Cancel', about: [('A-1', at)], sent: now),
        ...files,
      };
      now = now.add(const Duration(minutes: 6));
      await ready.want();
      expect(ready.at(_charlottetown), isEmpty);

      files = {'long': _file(id: 'B-1')};
      now = now.add(const Duration(minutes: 6));
      await ready.want();
      expect(ready.at(_charlottetown), hasLength(1));
      now = now.add(const Duration(hours: 9));
      expect(ready.at(_charlottetown), isEmpty);
    });

    test('it outlasts the list, unless its end could have been missed', () async {
      files = {'one': _file(lasts: const Duration(days: 9))};
      final ready = start();
      await ready.want();
      files = {};
      now = now.add(const Duration(hours: 40));
      await ready.want();
      expect(ready.at(_charlottetown), hasLength(1));
      now = now.add(const Duration(hours: 50));
      await ready.want();
      expect(ready.at(_charlottetown), isEmpty);
    });

    test('it is still there after a restart, without a signal', () async {
      await start().want();
      asked.clear();
      final again = start(gate: NetworkGate(online: false));
      await again.want();
      expect(asked, isEmpty);
      expect(again.at(_charlottetown).single.name, 'Landline Phone Disruption');
      expect(again.checkedAt, isNotNull);
    });

    test('the second site stands in for the first', () async {
      down = {'rss1', 'capcp1'};
      final ready = start();
      await ready.want();
      expect(ready.at(_charlottetown), hasLength(1));
      expect(ready.checkedAt, isNotNull);
    });

    test('a file that can’t be had is no all-clear', () async {
      down = {'one.xml'};
      final ready = start();
      await ready.want();
      expect(ready.checkedAt, isNull);
      down = {};
      now = now.add(const Duration(minutes: 2));
      await ready.want();
      expect(ready.checkedAt, isNotNull);
      expect(ready.at(_charlottetown), hasLength(1));
    });

    test('a file that makes no sense doesn’t stand in the way of the rest', () async {
      files = {'broken': '<alert', ...files};
      final ready = start();
      await ready.want();
      expect(ready.at(_charlottetown), hasLength(1));
      expect(ready.checkedAt, isNotNull);
    });

    test('with both switches off nobody is asked', () async {
      settings
        ..weatherAlerts = false
        ..nuclearAlerts = false;
      await start().want();
      expect(asked, isEmpty);
    });

    group('among the others', () {
      late WeatherAlerts weather;

      Future<void> look(WidgetTester tester, LatLng place) async {
        final ready = start();
        // The list is unpacked away from the screen, in real time.
        await tester.runAsync(ready.want);
        weather = WeatherAlerts(
          prefs: prefs,
          settings: settings,
          gate: NetworkGate(),
          alertReady: ready,
          service: WeatherService(client: MockClient((_) async => http.Response('{"features": []}', 200))),
        );
        addTearDown(weather.dispose);
        weather.want(place);
        await tester.pump(const Duration(seconds: 2));
      }

      testWidgets('it leads, is told once, and is neither weather nor nuclear', (tester) async {
        files = {'gas': _file(code: 'chemical', area: '<polygon>$_lambton</polygon>')};
        await look(tester, _sarnia);
        expect(weather.weatherAt(_sarnia), isEmpty);
        expect(weather.nuclearAt(_sarnia), isEmpty);
        expect(weather.emergenciesAt(_sarnia).single.name, 'Chemical hazard');
        expect(shelterNow(weather.at(_sarnia), DateTime.now())?.name, 'Chemical hazard');
        expect(weather.takeNews(_sarnia)?.name, 'Chemical hazard');
        expect(weather.takeNews(_sarnia), isNull);
        expect(emergencyStatus(weather, _sarnia, DateTime.now()), startsWith('Chemical hazard. Checked'));
        expect(nuclearStatus(weather, _sarnia, DateTime.now()), 'None here. Checked just now.');
      });

      testWidgets('radiation in Canada is under nuclear power stations', (tester) async {
        files = {'plant': _file(code: 'radiological', area: '<polygon>$_lambton</polygon>')};
        settings
          ..weatherAlerts = false
          ..nuclearAlerts = true;
        await look(tester, _sarnia);
        expect(weather.nuclearAt(_sarnia).single.name, radiologicalHazard);
        expect(weather.at(_sarnia), hasLength(1));
      });

      testWidgets('when Canada’s list can’t be had, the weather is still known', (tester) async {
        down = {'rss'};
        await look(tester, _toronto);
        final now = DateTime.now();
        expect(weatherStatus(weather, _toronto, now), 'None here. Checked just now.');
        expect(emergencyStatus(weather, _toronto, now), 'Not checked yet.');
        expect(nuclearStatus(weather, _toronto, now), 'Not checked yet.');
      });

      for (final (name, size, letters, look_) in [
        ('phone', const Size(400, 860), 1.0, AppTheme.light()),
        ('small', const Size(360, 640), 1.3, AppTheme.dark()),
        ('wide', const Size(1280, 760), 1.0, AppTheme.dark()),
      ]) {
        testWidgets('the page has a part for them ($name)', (tester) async {
          tester.view
            ..physicalSize = size
            ..devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          tester.platformDispatcher.textScaleFactorTestValue = letters;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await ownLetters(tester);
          files = {
            'gas': _file(
              code: 'chemical',
              headline: 'Chlorine leak in the south of the city',
              text: 'A tank at a plant by the river is leaking. The wind carries the gas to the north-east.',
              response: 'Shelter',
              area: '<polygon>$_lambton</polygon>',
            ),
            if (name == 'phone')
              'silver': _file(id: 'B-1', code: 'silver', event: 'Silver Alert', area: '<polygon>$_lambton</polygon>'),
          };
          await look(tester, _sarnia);
          await tester.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: look_,
              home: Scaffold(
                body: SafeArea(
                  child: WeatherSheet(weather: weather, place: _sarnia, now: DateTime.now()),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('Emergency alerts'), findsOneWidget);
          expect(find.text('Use a mobile phone.'), findsOneWidget, reason: 'the gravest is open');
          expect(tester.takeException(), isNull);
          await photo(tester, 'ready-$name');
        });
      }
    });
  });
}

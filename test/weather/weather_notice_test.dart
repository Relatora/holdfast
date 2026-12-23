import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/notify/notifications.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/weather/weather_notice.dart';
import 'package:holdfast/weather/weather_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Recorder extends NoNotifications {
  final shown = <(NoticeKind, String, String)>[];

  @override
  Future<void> show(NoticeKind kind, {required String title, required String body}) async =>
      shown.add((kind, title, body));
}

const _here = LatLng(30.62, -85.66);
final _now = DateTime.utc(2026, 12, 23, 14);

Map<String, dynamic> _alert(String event, String response, {String severity = 'Severe'}) => {
  'geometry': null,
  'properties': {
    'id': event,
    'event': event,
    'status': 'Actual',
    'messageType': 'Alert',
    'severity': severity,
    'certainty': 'Observed',
    'urgency': 'Immediate',
    'response': response,
    'onset': '2026-12-23T13:00:00Z',
    'expires': '2026-12-23T16:00:00Z',
    'ends': '2026-12-23T16:00:00Z',
    'areaDesc': 'Washington, FL',
    'instruction': 'TAKE COVER NOW! Move to a basement.',
    'description': 'A tornado was seen.',
    'parameters': <String, dynamic>{},
  },
};

void main() {
  late _Recorder recorder;
  late int explained;

  Future<WeatherAlerts> weather(WidgetTester tester, Map<String, dynamic> alert) async {
    SharedPreferences.setMockInitialValues({});
    recorder = _Recorder();
    explained = 0;
    final alerts = WeatherAlerts(
      prefs: await SharedPreferences.getInstance(),
      settings: await AppSettings.load(),
      gate: NetworkGate(),
      clock: () => _now,
      service: WeatherService(
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'features': [alert],
            }),
            200,
          ),
        ),
      ),
    );
    addTearDown(alerts.dispose);
    alerts.want(_here);
    await tester.pump(const Duration(seconds: 2));
    expect(alerts.at(_here), hasLength(1));
    return alerts;
  }

  void tell(WeatherAlerts alerts, AppLifecycleState? state) => tellAboutWeather(
    weather: alerts,
    me: _here,
    notifications: recorder,
    state: state,
    now: _now,
    clock: (t) => '${t.toUtc().hour}:00',
    explain: () => explained++,
  );

  testWidgets('with the screen off a warning is sent once, with what to do', (tester) async {
    final alerts = await weather(tester, _alert('Tornado Warning', 'Shelter', severity: 'Extreme'));
    tell(alerts, AppLifecycleState.paused);
    tell(alerts, AppLifecycleState.paused);
    expect(recorder.shown, hasLength(1));
    final (kind, title, body) = recorder.shown.single;
    expect(kind, NoticeKind.weather);
    expect(title, 'Tornado warning where you are');
    expect(body, 'Until 16:00. TAKE COVER NOW! Move to a basement.');
  });

  testWidgets('in front the panel says it, and only a warning with time asks', (tester) async {
    final storm = await weather(tester, _alert('High Wind Warning', 'Prepare'));
    tell(storm, null);
    expect((recorder.shown.length, explained), (0, 1));
    final tornado = await weather(tester, _alert('Tornado Warning', 'Shelter', severity: 'Extreme'));
    tell(tornado, AppLifecycleState.resumed);
    expect((recorder.shown.length, explained), (0, 0));
  });

  testWidgets('a mild alert is never sent', (tester) async {
    final alerts = await weather(tester, _alert('Wind Advisory', 'Execute', severity: 'Moderate'));
    tell(alerts, AppLifecycleState.paused);
    expect(recorder.shown, isEmpty);
  });
}

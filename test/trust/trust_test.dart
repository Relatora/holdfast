import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/trust/trust.dart';

void main() {
  // The server's tests judge the same examples: see server/trust_test.go.
  final examples = jsonDecode(File('test/fixtures/signed_events.json').readAsStringSync()) as Map<String, Object?>;
  final enrolment = (examples['enrolment']! as List).cast<String>();
  List<HazardEvent> read(Object? events) => [
    for (final e in events! as List) ?HazardEvent.tryFromJson((e as Map).cast<String, Object?>()),
  ];

  group('who may say what:', () {
    for (final example in (examples['cases']! as List).cast<Map<String, Object?>>()) {
      test(example['name']! as String, () async {
        final admitted = await Trust(enrolment: enrolment).admit(read(example['events']));
        expect({for (final e in admitted) e.id}, {...(example['admitted']! as List).cast<String>()});
      });
    }
  });

  final honest = ((examples['cases']! as List).first as Map)['events'] as List;

  // What the sign-in service in accounts/ makes. Its own tests hold it to this file.
  test('a pass as the sign-in service issues it is believed', () async {
    final issued = jsonDecode(File('test/fixtures/issued_pass.json').readAsStringSync()) as Map<String, Object?>;
    final events = read([issued['event']]);
    expect(await Trust(enrolment: [issued['enrolment']! as String]).admit(events), hasLength(1));
    expect(await Trust(enrolment: enrolment).admit(events), isEmpty, reason: 'from another service');
  });

  test('with no sign-in service known, nobody speaks as an account', () async {
    expect(await Trust(enrolment: const []).admit(read(honest)), isEmpty);
    expect(await Trust().admit(read(honest)), isEmpty, reason: 'the app has no key yet');
  });

  test('an event says what was signed, whatever stands beside it', () async {
    final altered = [
      for (final e in honest.cast<Map<String, Object?>>())
        if (e['id'] == 'report') {...e, 'deviceId': 'acct:somebody-else', 'lat': 0, 'payload': {'type': 'fire'}} else e,
    ];
    final report = (await Trust(enrolment: enrolment).admit(read(altered))).firstWhere((e) => e.id == 'report');
    expect(report.payload['type'], 'flood');
    expect(report.latitude, 14.6);
    expect(report.deviceId, startsWith('acct:ann'));
  });

  test('what was signed survives being saved and read again', () async {
    final events = await Trust(enrolment: enrolment).admit(read(honest));
    final again = read(jsonDecode(jsonEncode([for (final e in events) e.toJson()])));
    expect(await Trust(enrolment: enrolment).admit(again), hasLength(events.length));
  });

  test('a pass is remembered for what comes later', () async {
    final trust = Trust(enrolment: enrolment);
    final events = read(honest);
    await trust.admit([events.first]);
    expect(await trust.admit(events.skip(1).toList()), hasLength(events.length - 1));
  });

  test('a crowd of them is checked off the screen\'s own thread, with the same result', () async {
    final trust = Trust(enrolment: enrolment);
    final many = [for (var i = 0; i < 4; i++) ...read(honest)];
    expect(await trust.admit(many), hasLength(many.length));
    expect(await trust.admit([read(honest)[1]]), hasLength(1), reason: 'and the pass came back with it');
  });

  test('junk is left out, and takes nothing else down with it', () async {
    HazardEvent junk(HazardEventKind kind, Map<String, Object?> payload) => HazardEvent(
      id: 'junk',
      kind: kind,
      hazardId: 'h',
      deviceId: 'phone',
      at: DateTime.utc(2026),
      payload: payload,
    );
    expect(
      await Trust().admit([
        junk(HazardEventKind.report, const {}),
        junk(HazardEventKind.report, const {'type': 'flood', 'severity': 7}),
        junk(HazardEventKind.vote, const {'kind': 'maybe'}),
        junk(HazardEventKind.sample, const {'contaminant': 'lead', 'reportedAt': 5}),
      ]),
      isEmpty,
    );
    for (final json in const [
      <String, Object?>{},
      {'kind': 'report'},
      {'signed': '{', 'sig': '', 'key': ''},
      {'signed': '[]', 'sig': '', 'key': ''},
    ]) {
      expect(HazardEvent.tryFromJson(json), isNull);
    }
  });
}

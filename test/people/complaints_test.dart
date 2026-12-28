import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/people/complaints.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _subject = ComplaintSubject(id: 'r1', person: 'liar', kind: 'Flood', words: 'All of town');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late List<Map<String, Object?>> got;
  late int answer;

  Complaints start() {
    final complaints = Complaints(
      baseUrl: 'http://server',
      deviceId: 'me',
      client: MockClient((request) async {
        if (answer == 0) throw http.ClientException('no signal');
        expect(request.url.path, '/v1/complaints');
        if (answer == 204) got.add((jsonDecode(request.body) as Map).cast());
        return http.Response('', answer);
      }),
    );
    addTearDown(complaints.dispose);
    return complaints;
  }

  setUp(() {
    got = [];
    answer = 204;
  });

  test('it says what is wrong with which report', () async {
    expect(await start().file(_subject, ComplaintReason.abuse, note: ' look '), ComplaintState.sent);
    expect(got.single, containsPair('about', 'r1'));
    expect(got.single, containsPair('person', 'liar'));
    expect(got.single, containsPair('reason', 'abuse'));
    expect(got.single, containsPair('note', 'look'));
    expect(got.single, containsPair('by', 'me'));
  });

  test('without a signal it waits, also over a restart', () async {
    answer = 0;
    final first = start();
    expect(await first.file(_subject, ComplaintReason.spam), ComplaintState.waiting);
    expect(first.waiting, 1);

    answer = 204;
    final second = start();
    await second.load();
    await second.flush();
    expect(got, hasLength(1));
    expect(second.waiting, 0);
  });

  test('a server from before complaints doesn\'t lose it', () async {
    answer = 404;
    final complaints = start();
    expect(await complaints.file(_subject, ComplaintReason.spam), ComplaintState.waiting);
    expect(complaints.waiting, 1);
  });

  test('one that is refused is not called sent, and doesn\'t hold up the next', () async {
    answer = 400;
    final complaints = start();
    expect(await complaints.file(_subject, ComplaintReason.spam), ComplaintState.refused);
    answer = 204;
    expect(await complaints.file(_subject, ComplaintReason.spam), ComplaintState.sent);
    expect(got, hasLength(1));
  });

  test('nobody gets out of it by writing too much', () async {
    final long = 'x' * 5000;
    final subject = ComplaintSubject(id: long, person: long, kind: 'Flood', words: long);
    expect(await start().file(subject, ComplaintReason.untrue), ComplaintState.sent);
    expect((got.single['about']! as String).length, 200);
    expect((got.single['person']! as String).length, 200);
    expect((got.single['words']! as String).length, 1000);
  });
}

/// Writes test/fixtures/signed_events.json: signed events, honest and forged,
/// with the ids that may be let in. The app's tests and the server's tests
/// both judge them, so the two can't drift apart.
///
///     dart run tool/make_signed_examples.dart
///
/// The keys below are for these examples only and vouch for nobody.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

typedef Json = Map<String, Object?>;

final _ed25519 = Ed25519();
String _text(List<int> bytes) => base64UrlEncode(bytes).replaceAll('=', '');
String get _now => '2026-12-24T12:00:00.000Z';

class Key {
  Key(this.pair, this.text);
  final SimpleKeyPair pair;
  final String text;

  static Future<Key> of(int number) async {
    final pair = await _ed25519.newKeyPairFromSeed(List.filled(32, number));
    return Key(pair, _text((await pair.extractPublicKey()).bytes));
  }

  Future<String> sign(String context, String text) async =>
      _text((await _ed25519.sign(utf8.encode('$context$text'), keyPair: pair)).bytes);
}

const ann = 'acct:ann0000000000000000001', bob = 'acct:bob0000000000000000002';

Future<Json> pass(
  Key signer,
  Key phone,
  String account, {
  String id = 'pass',
  String until = '2027-12-24T00:00:00.000Z',
  String? broughtBy,
  String context = 'holdfast pass 1\n',
}) async {
  final text = jsonEncode({'key': phone.text, 'account': account, 'since': '2026-12-01T00:00:00.000Z', 'until': until});
  return {
    'id': id,
    'kind': 'credential',
    'hazardId': 'credential:${broughtBy ?? account}',
    'deviceId': broughtBy ?? account,
    'at': _now,
    'payload': {'type': 'pass', 'pass': text, 'sig': await signer.sign(context, text)},
  };
}

Json report(String who, {String id = 'report', String? hazard, String? by, bool official = false, String at = '2026-12-24T12:00:00.000Z'}) {
  hazard ??= '$who:h1';
  return {
    'id': id,
    'kind': 'report',
    'hazardId': hazard,
    'deviceId': who,
    'at': at,
    'lat': 14.6,
    'lon': -90.5,
    'payload': {
      'id': hazard,
      'type': 'flood',
      'severity': 'high',
      'lat': 14.6,
      'lon': -90.5,
      // Characters that JSON writers treat differently.
      'description': 'Río <Motagua> & "bridge" 🌊\u2028\n',
      'reportedBy': by ?? who,
      'reportedAt': at,
      'official': official,
    },
  };
}

Json vote(String who, String hazard, {String id = 'vote', String? by}) => {
  'id': id,
  'kind': 'vote',
  'hazardId': hazard,
  'deviceId': who,
  'at': _now,
  'payload': {'deviceId': by ?? who, 'kind': 'confirm', 'at': _now},
};

Json sample(String who) => {
  'id': 'sample',
  'kind': 'sample',
  'hazardId': '$who:s1',
  'deviceId': who,
  'at': _now,
  'lat': 14.6,
  'lon': -90.5,
  'payload': {
    'id': '$who:s1',
    'contaminant': 'lead',
    'value': 210.5,
    'method': 'xrf',
    'lat': 14.6,
    'lon': -90.5,
    'reportedBy': who,
    'reportedAt': _now,
  },
};

Json sign(String who, {String? by}) => {
  'id': 'sign',
  'kind': 'sign',
  'hazardId': '$who:t1',
  'deviceId': who,
  'at': _now,
  'lat': 14.6,
  'lon': -90.5,
  'payload': {'id': '$who:t1', 'sign': 'stop', 'way': 90, 'lat': 14.6, 'lon': -90.5, 'reportedBy': by ?? who, 'reportedAt': _now},
};

Json training(String who, {String? about}) => {
  'id': 'training',
  'kind': 'credential',
  'hazardId': 'credential:${about ?? who}',
  'deviceId': who,
  'at': _now,
  'payload': {
    'type': 'training',
    'scenarios': ['flood'],
  },
};

Future<Json> signed(Key phone, Json event, {String context = 'holdfast event 1\n'}) async {
  final text = jsonEncode(event);
  return {...event, 'signed': text, 'sig': await phone.sign(context, text), 'key': phone.text};
}

Future<void> main() async {
  final service = await Key.of(1), stranger = await Key.of(2);
  final phone = await Key.of(3), tablet = await Key.of(4), bobs = await Key.of(5);
  final annPass = await pass(service, phone, ann);
  final good = await signed(phone, report(ann));

  final cases = <(String, List<Json>, List<String>)>[
    (
      'everything an account says itself',
      [
        annPass,
        good,
        await signed(phone, vote(ann, 'somebody-elses')),
        await signed(phone, sample(ann)),
        await signed(phone, sign(ann)),
        await signed(phone, training(ann)),
      ],
      ['pass', 'report', 'vote', 'sample', 'sign', 'training'],
    ),
    (
      'two phones of one account, each with its own key',
      [
        annPass,
        await pass(service, tablet, ann, id: 'pass-2'),
        good,
        await signed(tablet, vote(ann, '$ann:h1')),
      ],
      ['pass', 'pass-2', 'report', 'vote'],
    ),
    ('a pass that comes after what it vouches for', [good, annPass], ['pass', 'report']),
    ('no pass', [good], []),
    ('a pass by somebody else', [await pass(stranger, phone, ann), good], []),
    ('a pass signed for another purpose', [await pass(service, phone, ann, context: 'holdfast event 1\n'), good], []),
    ('a pass somebody else brings', [await pass(service, phone, ann, broughtBy: bob), good], []),
    (
      'a pass that had run out',
      [await pass(service, phone, ann, until: '2026-12-24T11:59:59.000Z'), good],
      ['pass'],
    ),
    (
      'a pass that was renewed',
      [await pass(service, phone, ann, id: 'old', until: '2026-12-01T00:00:00.000Z'), annPass, good],
      ['old', 'pass', 'report'],
    ),
    (
      'text that was changed',
      [annPass, {...good, 'signed': (good['signed']! as String).replaceFirst('flood', 'fire')}],
      ['pass'],
    ),
    ('a signature that was changed', [annPass, {...good, 'sig': _text(List.filled(64, 7))}], ['pass']),
    ('a signature that is none', [annPass, {...good, 'sig': 'x'}], ['pass']),
    ('signed for another purpose', [annPass, await signed(phone, report(ann), context: 'holdfast pass 1\n')], ['pass']),
    ('signed with a key that has no pass', [annPass, await signed(bobs, report(ann))], ['pass']),
    (
      'signed by one account in the name of another',
      [annPass, await pass(service, bobs, bob, id: 'pass-2'), await signed(bobs, report(ann))],
      ['pass', 'pass-2'],
    ),
    ('a report under another name inside', [annPass, await signed(phone, report(ann, by: bob))], ['pass']),
    (
      'a report in the place of somebody else\'s',
      [annPass, await signed(phone, report(ann, hazard: '$bob:h1'))],
      ['pass'],
    ),
    ('a report with no owner in its id', [annPass, await signed(phone, report(ann, hazard: 'h1'))], ['pass']),
    (
      'an account whose number could be read as another\'s report',
      [await pass(service, phone, '$ann:h1'), await signed(phone, report('$ann:h1', hazard: '$ann:h1:h1'))],
      [],
    ),
    ('a vote under another name inside', [annPass, await signed(phone, vote(ann, 'h1', by: bob))], ['pass']),
    ('a sign under another name inside', [annPass, await signed(phone, sign(ann, by: bob))], ['pass']),
    ('training of another account', [annPass, await signed(phone, training(ann, about: bob))], ['pass']),
    ('a person who claims to be official', [annPass, await signed(phone, report(ann, official: true))], ['pass']),
    (
      'an ordinary phone, before accounts',
      [report('phone-1', hazard: 'h1'), vote('phone-2', 'h1'), vote('phone-2', '$ann:h1', id: 'vote-2')],
      ['report', 'vote', 'vote-2'],
    ),
    (
      'an account\'s name without a signature',
      [
        report(ann, id: 'a'),
        report('phone-1', id: 'b', hazard: 'h1', by: ann),
        report('phone-1', id: 'c', hazard: '$ann:h1'),
        vote(ann, 'h1', id: 'd'),
        vote('phone-1', 'h1', id: 'e', by: ann),
        training(ann),
      ],
      [],
    ),
  ];

  File('test/fixtures/signed_events.json').writeAsStringSync(
    '${const JsonEncoder.withIndent(' ').convert({
      'enrolment': [service.text],
      'cases': [
        for (final (name, events, admitted) in cases) {'name': name, 'events': events, 'admitted': admitted},
      ],
    })}\n',
  );
}

import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../hazards/hazard_events.dart';

/// Every account number starts with this. A phone without an account goes by
/// a random id, which never looks like it.
const accountPrefix = 'acct:';

/// No colon after the prefix: what an account reports is called
/// `<account>:<something>`, and must not read as another account's.
final _accountNumber = RegExp(r'^acct:[A-Za-z0-9_-]{1,40}$');

/// What is signed starts with one of these, so that a signature made for one
/// purpose is worth nothing for another.
const eventContext = 'holdfast event 1\n';
const passContext = 'holdfast pass 1\n';

final _ed25519 = Ed25519();

/// Keys and signatures travel as base64url without the padding.
String toKeyText(List<int> bytes) => base64UrlEncode(bytes).replaceAll('=', '');

Uint8List fromKeyText(String text) => base64Url.decode(base64Url.normalize(text));

/// Whether [key] signed [text] for the purpose [context] names.
Future<bool> isSignedBy(String key, String context, String text, String sig) async {
  try {
    return await _ed25519.verify(
      utf8.encode('$context$text'),
      signature: Signature(
        fromKeyText(sig),
        publicKey: SimplePublicKey(fromKeyText(key), type: KeyPairType.ed25519),
      ),
    );
  } on Object {
    // Not even a key, or a signature.
    return false;
  }
}

/// Says that a phone's key belongs to an account. The sign-in service signs
/// it; the map server only passes it on.
class Pass {
  const Pass({required this.key, required this.account, required this.since, required this.until});

  final String key;
  final String account;

  /// When the account was opened.
  final DateTime since;
  final DateTime until;

  factory Pass._fromJson(Map<String, Object?> json) => Pass(
    key: json['key']! as String,
    account: json['account']! as String,
    since: DateTime.parse(json['since']! as String),
    until: DateTime.parse(json['until']! as String),
  );

  /// Whether [event] is there to bring a pass, good or not.
  static bool isIn(HazardEvent event) =>
      event.kind == HazardEventKind.credential && event.payload['type'] == 'pass';

  /// The pass in [event], or null unless one of the sign-in service's keys
  /// ([enrolment]) signed it and it is for the account that brings it.
  static Future<Pass?> read(HazardEvent event, List<String> enrolment) async {
    if (!isIn(event)) return null;
    if (event.payload case {'pass': final String text, 'sig': final String sig}) {
      for (final key in enrolment) {
        if (!await isSignedBy(key, passContext, text, sig)) continue;
        try {
          final pass = Pass._fromJson((jsonDecode(text) as Map).cast<String, Object?>());
          return _accountNumber.hasMatch(pass.account) && pass.account == event.deviceId ? pass : null;
        } on Object {
          return null;
        }
      }
    }
    return null;
  }
}

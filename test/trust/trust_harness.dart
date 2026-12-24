import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:holdfast/trust/identity.dart';
import 'package:holdfast/trust/pass.dart';

/// Stands in for the sign-in service: it alone can vouch for accounts.
class TestSignIn {
  TestSignIn._(this._pair, this.key);

  static Future<TestSignIn> open([int seed = 90]) async {
    final pair = await Ed25519().newKeyPairFromSeed(List.filled(32, seed));
    return TestSignIn._(pair, toKeyText((await pair.extractPublicKey()).bytes));
  }

  final SimpleKeyPair _pair;
  final String key;

  /// Signs [account] in on a phone of its own for each [phone] number.
  Future<Identity> signIn(String account, {required int phone, DateTime? until}) async {
    final seed = List.filled(32, phone);
    final pair = await Ed25519().newKeyPairFromSeed(seed);
    final text = jsonEncode({
      'key': toKeyText((await pair.extractPublicKey()).bytes),
      'account': account,
      'since': '2026-01-01T00:00:00Z',
      'until': (until ?? DateTime.utc(2030)).toIso8601String(),
    });
    final sig = await Ed25519().sign(utf8.encode('$passContext$text'), keyPair: _pair);
    return Identity.open(
      seed,
      HazardEvent(
        id: 'pass-$account-$phone',
        kind: HazardEventKind.credential,
        hazardId: 'credential:$account',
        deviceId: account,
        at: DateTime.utc(2026, 12, 24),
        payload: {'type': 'pass', 'pass': text, 'sig': toKeyText(sig.bytes)},
      ),
    );
  }
}

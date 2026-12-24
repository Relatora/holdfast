import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import '../hazards/hazard_events.dart';
import 'pass.dart';

/// Who is signed in on this phone, and the key it signs with.
///
/// The key is made here and never leaves. What others get is its public half
/// and the [pass] that ties it to the [account]. One account can have several
/// phones, each with a key of its own, and is one person on all of them.
class Identity {
  Identity._(this.account, this.key, this._pair, this.pass);

  final String account;

  /// The public half of this phone's key.
  final String key;

  /// Goes out ahead of whatever this phone signed.
  final HazardEvent pass;

  final SimpleKeyPair _pair;

  /// Opens the identity kept as [seed], the private half of the key, and
  /// [pass]. Throws if they don't belong together.
  static Future<Identity> open(List<int> seed, HazardEvent pass) async {
    final pair = await Ed25519().newKeyPairFromSeed(seed);
    final key = toKeyText((await pair.extractPublicKey()).bytes);
    final named = (jsonDecode(pass.payload['pass']! as String) as Map)['key'];
    if (named != key) throw ArgumentError('the pass is for another key');
    return Identity._(pass.deviceId, key, pair, pass);
  }

  /// [event] with this phone's signature on exactly what it says.
  Future<HazardEvent> sign(HazardEvent event) async {
    assert(event.deviceId == account, 'only what this account says itself');
    final text = jsonEncode(event.unsigned);
    final signature = await Ed25519().sign(utf8.encode('$eventContext$text'), keyPair: _pair);
    return event.withProof((signed: text, sig: toKeyText(signature.bytes), key: key));
  }
}

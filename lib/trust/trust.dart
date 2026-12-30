/// Which events from outside this phone may go into its log.
///
/// The map server is trusted with nothing: it stores and passes on. A report
/// or vote made in an account's name counts only with a signature by a key
/// that the sign-in service gave that account a pass for, so whoever breaks
/// into the server can hold things back but can't make them up. The server
/// applies the same rules, in `server/trust.go`; both are held to the
/// examples in `test/fixtures/signed_events.json`.
library;

import 'package:flutter/foundation.dart';

import '../contamination/sample.dart';
import '../hazards/hazard.dart';
import '../hazards/hazard_events.dart';
import '../signs/added_sign.dart';
import 'pass.dart';

/// The sign-in service's public keys. None yet, so for now nobody can speak
/// as an account.
const enrolmentKeys = <String>[];

class Trust {
  Trust({this.enrolment = enrolmentKeys});

  /// More than one while a new key takes over from an old one.
  final List<String> enrolment;

  /// The passes seen so far, by the phone key they are for.
  final _passes = <String, Pass>{};

  /// Checking a signature takes a few milliseconds. More of them than this,
  /// as on a first start, are done away from the screen's own thread.
  static const _few = 8;

  /// The [events] that hold up, in their order. Passes among them are
  /// remembered for later calls, so what a phone has saved goes through here
  /// once at the start.
  ///
  /// Unsigned events are let in until people can sign in, but not if they
  /// claim to be an account's.
  Future<List<HazardEvent>> admit(List<HazardEvent> events) async {
    final work = (events: events, enrolment: enrolment, passes: {..._passes});
    final signed = events.where((e) => e.proof != null || Pass.isIn(e)).length;
    final result = signed > _few ? await compute(_check, work) : await _check(work);
    _passes.addAll(result.passes);
    return [for (final i in result.good) events[i]];
  }

  static Future<({List<int> good, Map<String, Pass> passes})> _check(
    ({List<HazardEvent> events, List<String> enrolment, Map<String, Pass> passes}) work,
  ) async {
    final (:events, :enrolment, :passes) = work;
    final goodPasses = <int>{};
    for (final (i, event) in events.indexed) {
      final pass = await Pass.read(event, enrolment);
      if (pass == null) continue;
      goodPasses.add(i);
      if (passes[pass.key] case final old? when !pass.until.isAfter(old.until)) continue;
      passes[pass.key] = pass;
    }
    return (
      good: [
        for (final (i, event) in events.indexed)
          if (Pass.isIn(event) ? goodPasses.contains(i) : _readable(event) && await _holdsUp(event, passes)) i,
      ],
      passes: passes,
    );
  }

  static Future<bool> _holdsUp(HazardEvent event, Map<String, Pass> passes) async {
    final proof = event.proof;
    if (proof == null) return !_claimsAccount(event);
    final pass = passes[proof.key];
    return pass != null &&
        !event.at.isAfter(pass.until) &&
        _speaksFor(event, pass.account) &&
        await isSignedBy(proof.key, eventContext, proof.signed, proof.sig);
  }

  /// Whether the log can make something of it. One that it can't, from a
  /// broken app or on purpose, must not take the others down with it.
  static bool _readable(HazardEvent event) {
    try {
      switch (event.kind) {
        case HazardEventKind.report:
          Hazard.fromJson({...event.payload, 'votes': const []});
        case HazardEventKind.vote:
          HazardVote.fromJson(event.payload);
        case HazardEventKind.sample:
          Sample.tryFromJson(event.payload);
        case HazardEventKind.sign:
          AddedSign.tryFromJson(event.payload);
        case HazardEventKind.credential:
          break;
      }
      return true;
    } on Object {
      return false;
    }
  }

  /// Whether [event] is something [account] may say: in its own name, about
  /// its own report or somebody else's hazard, and never officially.
  static bool _speaksFor(HazardEvent event, String account) {
    final payload = event.payload;
    if (event.deviceId != account || payload['official'] == true) return false;
    return switch (event.kind) {
      // The id starts with the account, so that nobody can put a report of
      // their own in the place of somebody else's.
      HazardEventKind.report || HazardEventKind.sample || HazardEventKind.sign =>
        payload['reportedBy'] == account && payload['id'] == event.hazardId && event.hazardId.startsWith('$account:'),
      HazardEventKind.vote => payload['deviceId'] == account,
      HazardEventKind.credential => event.hazardId == 'credential:$account',
    };
  }

  /// Whether an unsigned event passes itself off as an account's. Anyone may
  /// vote on an account's report, but not bring one.
  static bool _claimsAccount(HazardEvent event) => [
    event.deviceId,
    event.payload['deviceId'],
    event.payload['reportedBy'],
    if (event.kind != HazardEventKind.vote) event.hazardId,
  ].any((name) => name is String && name.startsWith(accountPrefix));
}

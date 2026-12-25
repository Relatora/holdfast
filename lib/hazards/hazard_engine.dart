/// The rules that turn raw reports and votes into "is this on the map?".
///
/// Pure functions only: give it a hazard and a time, get the same answer on
/// every device. That property is what lets two phones on a mesh network,
/// with no server between them, agree on which hazards are real.
library;

import 'dart:math' as math;

import 'hazard.dart';

/// Where a hazard is in its life.
enum HazardStatus {
  /// Reported, but not enough independent confirmations yet. Hidden unless
  /// it is your own report, or you opt in to unconfirmed ones.
  unverified,

  /// Confirmed by enough independent devices, or from an official feed.
  /// Shown to everyone.
  verified,

  /// Someone says it's gone, but not enough people agree yet.
  disputed,

  /// Enough devices say it's gone.
  cleared,

  /// Its reporter took it back, and nobody else says it's there.
  withdrawn,

  /// Nobody has confirmed it for longer than its type's lifetime.
  expired;

  /// Whether this status belongs on the live map at all.
  bool get isActive => switch (this) {
    unverified || verified || disputed => true,
    cleared || withdrawn || expired => false,
  };
}

/// Tunable thresholds. One shared constant today; per-region policies (a
/// rural area has fewer people to confirm anything) are an obvious next step.
class HazardPolicy {
  const HazardPolicy({
    this.confirmationsToVerify = 2.0,
    this.clearsToRemove = 2.0,
    this.nearbyRadiusMeters = 2000,
    this.fadeOutWindow = const Duration(hours: 1),
  });

  /// Weighted confirmations needed before a report is shown to everyone.
  final double confirmationsToVerify;

  /// Weighted "it's gone" votes needed to clear a hazard early.
  final double clearsToRemove;

  /// Votes cast within this distance count in full; farther votes count half.
  final double nearbyRadiusMeters;

  /// Markers fade out over this final stretch before expiry.
  final Duration fadeOutWindow;

  static const standard = HazardPolicy();
}

/// The engine's verdict on one hazard at one moment.
class HazardAssessment {
  const HazardAssessment({
    required this.status,
    required this.confirmWeight,
    required this.clearWeight,
    required this.witnesses,
    required this.lastActivity,
    required this.expiresAt,
    required this.opacity,
  });

  final HazardStatus status;

  /// Sum of independent, distance-weighted "still there" votes.
  final double confirmWeight;

  /// Sum of independent, distance-weighted "it's gone" votes.
  final double clearWeight;

  /// How many people other than the reporter say it's still there, however
  /// much their votes weigh. One is enough to stop it being taken back.
  final int witnesses;

  /// The report time or the latest confirmation, whichever is later.
  final DateTime lastActivity;

  /// When the hazard expires if nobody confirms it again.
  final DateTime expiresAt;

  /// 1.0 normally; falls towards 0.0 during the policy's fade-out window so
  /// stale hazards visibly age instead of vanishing abruptly.
  final double opacity;

  /// How far along a report is to being confirmed, from 0 to 1.
  double get confirmedShare => status == HazardStatus.verified
      ? 1
      : math.min(1, confirmWeight / HazardPolicy.standard.confirmationsToVerify);

  Duration remaining(DateTime now) {
    final left = expiresAt.difference(now);
    return left.isNegative ? Duration.zero : left;
  }
}

/// How much a single vote counts, based on how close the voter was.
double voteWeight(HazardVote vote, HazardPolicy policy) {
  final distance = vote.distanceMeters;
  if (distance == null) return 0.75; // unknown: some trust, not full trust
  return distance <= policy.nearbyRadiusMeters ? 1.0 : 0.5;
}

/// Whether [hazard] is an official report that nobody but the feed it came
/// from can confirm or clear. An earthquake happened, and no number of people
/// who didn't feel it can make it gone. A wildfire is watched by the agency
/// fighting it, and looks out from most sides long before it is. A volcano has
/// quiet hours in the middle of an eruption.
bool onlyItsFeedDecides(Hazard hazard) =>
    hazard.official &&
    (hazard.type == HazardType.earthquake ||
        hazard.type == HazardType.fire ||
        hazard.type == HazardType.volcanicEruption);

/// Assesses [hazard] at time [now].
///
/// The rules, in order:
/// 1. Each device's **latest** vote is the only one that counts, so nobody
///    can vote a hazard into existence by tapping "confirm" ten times.
/// 2. The reporter's own votes are ignored for the same reason, with one
///    exception: a reporter whose latest word is "it's gone" has taken the
///    report back, unless anyone else says it's still there. The rule looks
///    at who said what, not at what arrived first, so a phone that was
///    offline ends up with the same map. Someone can still confirm a report
///    after it was taken back, and that brings it back: a doubtful hazard on
///    the map is safer than a real one missing from it. An official feed
///    that takes back an earthquake, fire or eruption of its own always gets its way.
/// 3. A hazard expires `type.lifetime` after its last sign of life. Any
///    confirmation restarts that clock.
/// 4. Enough weighted "it's gone" votes, outnumbering confirmations, clear it.
/// 5. Any "it's gone" vote short of that marks it disputed.
/// 6. Official hazards, or enough weighted confirmations, verify it.
/// 7. Nobody but the feed votes on what a feed keeps up to date: see
///    [onlyItsFeedDecides].
///
/// Other people's reports of the same event count as their "still there":
/// `joinReports` has put them among the votes by the time one gets here.
///
/// [reputation], when given, scales each device's votes by its track record
/// (see `reputation.dart`): a reliable reporter's "still there" or "it's
/// gone" counts up to twice, a poor one's half. A reliable reporter's own
/// report also counts for part of a confirmation. Without it, every device
/// weighs the same, which is how outcomes are judged when building the
/// reputation itself (so it can't feed on itself).
HazardAssessment assessHazard(
  Hazard hazard,
  DateTime now, {
  HazardPolicy policy = HazardPolicy.standard,
  double Function(String deviceId)? reputation,
}) {
  // Rule 1 and 2: keep only the most recent vote per independent device.
  final latestByDevice = <String, HazardVote>{};
  final settled = onlyItsFeedDecides(hazard);
  for (final vote in hazard.votes) {
    if (settled && vote.deviceId != hazard.reportedBy) continue; // rule 7
    if (vote.at.isAfter(now)) continue; // ignore clock-skewed future votes
    final previous = latestByDevice[vote.deviceId];
    if (previous == null || vote.at.isAfter(previous.at)) {
      latestByDevice[vote.deviceId] = vote;
    }
  }
  final reportersWord = latestByDevice.remove(hazard.reportedBy)?.kind;
  final witnesses = latestByDevice.values.where((v) => v.kind == VoteKind.confirm).length;
  final withdrawn = reportersWord == VoteKind.clear && (settled || witnesses == 0 && !hazard.official);

  // A trusted reporter's report starts with part of a confirmation.
  var confirmWeight = reputation == null ? 0.0 : math.max(0.0, (reputation(hazard.reportedBy) - 1) * 0.5);
  var clearWeight = 0.0;
  // One that had to wait for a connection is news from when it got through:
  // it may have waited longer than it would have stayed on the map.
  DateTime heard(Hazard report) => switch (report.backAt) {
    final back? when back.isAfter(report.reportedAt) && !back.isAfter(now) => back,
    _ => report.reportedAt,
  };
  var lastActivity = heard(hazard);
  // Reporting it again is news of it, even from the same person.
  for (final report in hazard.others) {
    final at = heard(report);
    if (at.isAfter(lastActivity) && !at.isAfter(now)) lastActivity = at;
  }
  for (final vote in latestByDevice.values) {
    final weight = voteWeight(vote, policy) * (reputation?.call(vote.deviceId) ?? 1.0);
    if (vote.kind == VoteKind.confirm) {
      confirmWeight += weight;
      if (vote.at.isAfter(lastActivity)) lastActivity = vote.at;
    } else {
      clearWeight += weight;
    }
  }

  // Rule 3: lifetime runs from the last sign of life.
  final expiresAt = lastActivity.add(hazard.type.lifetime);
  final remaining = expiresAt.difference(now);
  final fadeMs = policy.fadeOutWindow.inMilliseconds;
  final opacity = remaining.isNegative
      ? 0.0
      : math.min(1.0, remaining.inMilliseconds / fadeMs).clamp(0.15, 1.0).toDouble();

  final HazardStatus status;
  if (!remaining.isNegative && remaining != Duration.zero) {
    if (clearWeight >= policy.clearsToRemove && clearWeight > confirmWeight) {
      status = HazardStatus.cleared; // rule 4
    } else if (withdrawn) {
      status = HazardStatus.withdrawn; // rule 2
    } else if (clearWeight > 0) {
      status = HazardStatus.disputed; // rule 5
    } else if (hazard.official || confirmWeight >= policy.confirmationsToVerify) {
      status = HazardStatus.verified; // rule 6
    } else {
      status = HazardStatus.unverified;
    }
  } else {
    status = withdrawn ? HazardStatus.withdrawn : HazardStatus.expired;
  }

  return HazardAssessment(
    status: status,
    confirmWeight: confirmWeight,
    clearWeight: clearWeight,
    witnesses: witnesses,
    lastActivity: lastActivity,
    expiresAt: expiresAt,
    opacity: status.isActive ? opacity : 0.0,
  );
}

/// Whether a hazard should be drawn for someone with the given preference.
bool isVisible(HazardAssessment assessment, {required bool showUnverified}) {
  return switch (assessment.status) {
    HazardStatus.verified || HazardStatus.disputed => true,
    HazardStatus.unverified => showUnverified,
    HazardStatus.cleared || HazardStatus.withdrawn || HazardStatus.expired => false,
  };
}

/// The votes on a report in words. They are weighted by how close and how
/// reliable each voter is, hence "worth": two far-off votes can be worth one.
String describeVotes(HazardAssessment assessment) {
  String worth(double weight) => weight.toStringAsFixed(weight == weight.roundToDouble() ? 0 : 1);
  final HazardAssessment(confirmWeight: yes, clearWeight: gone) = assessment;
  return switch ((yes > 0, gone > 0)) {
    (false, false) => 'No confirmations yet',
    (true, false) when assessment.status == HazardStatus.unverified =>
      'Confirmations worth ${worth(yes)} of the ${worth(HazardPolicy.standard.confirmationsToVerify)} needed',
    (true, false) => 'Confirmations worth ${worth(yes)}',
    (false, true) => '"It\'s gone" votes worth ${worth(gone)}',
    (true, true) => 'Confirmations worth ${worth(yes)}, "it\'s gone" votes worth ${worth(gone)}',
  };
}

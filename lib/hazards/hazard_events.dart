/// Hazards travel between devices as an append-only log of small events.
///
/// Instead of syncing "the current state of hazard X", every device shares
/// the facts it knows: "device A reported a flood here at 10:02", "device B
/// confirmed it at 10:40". Folding the same set of facts always produces the
/// same hazards, in any order, with duplicates ignored. That makes sync safe
/// over flaky links: the internet, a satellite text channel, or phone-to-phone
/// mesh can each deliver events late, twice, or out of order.
library;

import 'dart:convert';

import 'hazard.dart';
import 'hazard_details.dart' show officialRevision;

enum HazardEventKind {
  report,
  vote,

  /// Something a device claims about itself, e.g. "completed every training
  /// scenario". Not tied to a hazard: `hazardId` is `credential:<deviceId>`.
  credential,

  /// A measured reading (lead in soil, a dose rate). `hazardId` is the
  /// sample's id, so ordinary votes confirm or dispute it. See `Sample`.
  sample,

  /// A traffic light or a stop sign that the map doesn't have. `hazardId` is
  /// the sign's id, and votes say that it is there or isn't. See `AddedSign`.
  sign;

  /// The kinds this version understands, sent to the server so it never
  /// hands an older app a kind that app can't parse.
  static String get supported => values.map((k) => k.name).join(',');
}

/// A phone's signature: the exact text it signed, the signature, and the
/// public key to check it with (see `Trust`).
typedef EventProof = ({String signed, String sig, String key});

/// One fact about one hazard.
class HazardEvent {
  const HazardEvent({
    required this.id,
    required this.kind,
    required this.hazardId,
    required this.deviceId,
    required this.at,
    required this.payload,
    this.proof,
  });

  /// Globally unique (UUID v4). Lets every store de-duplicate cheaply.
  final String id;
  final HazardEventKind kind;
  final String hazardId;
  final String deviceId;
  final DateTime at;

  /// For [HazardEventKind.report]: the hazard's JSON without votes.
  /// For [HazardEventKind.vote]: the vote's JSON.
  /// For [HazardEventKind.credential]: `{"type": "training", ...}`.
  final Map<String, Object?> payload;

  /// Who signed this, if anybody did. An event with a proof was read from
  /// the signed text itself, so it says what was signed and nothing else.
  final EventProof? proof;

  HazardEvent withProof(EventProof proof) => HazardEvent(
        id: id,
        kind: kind,
        hazardId: hazardId,
        deviceId: deviceId,
        at: at,
        payload: payload,
        proof: proof,
      );

  factory HazardEvent.report(String eventId, Hazard hazard) => HazardEvent(
        id: eventId,
        kind: HazardEventKind.report,
        hazardId: hazard.id,
        deviceId: hazard.reportedBy,
        at: hazard.reportedAt,
        payload: hazard.toJson()..remove('votes'),
      );

  /// This event about the same thing, with [details] added to the report.
  /// Only for one that nobody else has yet: an event never changes once it
  /// has been sent. A signature no longer fits, so it goes.
  HazardEvent withDetails(Map<String, Object?> details) => HazardEvent(
        id: id,
        kind: kind,
        hazardId: hazardId,
        deviceId: deviceId,
        at: at,
        payload: {
          ...payload,
          'details': {...?payload['details'] as Map<String, Object?>?, ...details},
        },
      );

  factory HazardEvent.vote(String eventId, String hazardId, HazardVote vote) => HazardEvent(
        id: eventId,
        kind: HazardEventKind.vote,
        hazardId: hazardId,
        deviceId: vote.deviceId,
        at: vote.at,
        payload: vote.toJson(),
      );

  /// A new contamination reading; [payload] is `Sample.toJson()`.
  factory HazardEvent.sample(String eventId, {required String sampleId, required String deviceId, required DateTime at, required Map<String, Object?> payload}) =>
      HazardEvent(
        id: eventId,
        kind: HazardEventKind.sample,
        hazardId: sampleId,
        deviceId: deviceId,
        at: at,
        payload: payload,
      );

  /// A sign that somebody saw; [payload] is `AddedSign.toJson()`.
  factory HazardEvent.sign(String eventId, {required String signId, required String deviceId, required DateTime at, required Map<String, Object?> payload}) =>
      HazardEvent(
        id: eventId,
        kind: HazardEventKind.sign,
        hazardId: signId,
        deviceId: deviceId,
        at: at,
        payload: payload,
      );

  /// "This device completed all [scenarios] of training."
  factory HazardEvent.trainingCredential(String eventId, String deviceId, DateTime at, List<String> scenarios) =>
      HazardEvent(
        id: eventId,
        kind: HazardEventKind.credential,
        hazardId: 'credential:$deviceId',
        deviceId: deviceId,
        at: at,
        payload: {'type': 'training', 'scenarios': scenarios},
      );

  /// Latitude and longitude ride along at the top level so the server can
  /// answer "events inside this map area" without understanding payloads.
  double? get latitude => (payload['lat'] as num?)?.toDouble();
  double? get longitude => (payload['lon'] as num?)?.toDouble();

  Map<String, Object?> toJson() => {
        ...unsigned,
        // The fields above are only for servers and apps from before signing.
        if (proof case (:final signed, :final sig, :final key)?) ...{'signed': signed, 'sig': sig, 'key': key},
      };

  /// What a phone signs.
  Map<String, Object?> get unsigned => {
        'id': id,
        'kind': kind.name,
        'hazardId': hazardId,
        'deviceId': deviceId,
        'at': at.toUtc().toIso8601String(),
        if (latitude != null) 'lat': latitude,
        if (longitude != null) 'lon': longitude,
        'payload': payload,
      };

  /// Parses an event, or returns null for one this version can't read (a
  /// kind from a newer app, or junk), so it can't break a whole sync.
  static HazardEvent? tryFromJson(Map<String, Object?> json) {
    try {
      return HazardEvent.fromJson(json);
    } on Object {
      return null;
    }
  }

  factory HazardEvent.fromJson(Map<String, Object?> json) => switch (json) {
        {'signed': final String signed, 'sig': final String sig, 'key': final String key} =>
          HazardEvent._fromJson((jsonDecode(signed) as Map).cast<String, Object?>())
              .withProof((signed: signed, sig: sig, key: key)),
        _ => HazardEvent._fromJson(json),
      };

  factory HazardEvent._fromJson(Map<String, Object?> json) => HazardEvent(
        id: json['id']! as String,
        kind: HazardEventKind.values.byName(json['kind']! as String),
        hazardId: json['hazardId']! as String,
        deviceId: json['deviceId']! as String,
        at: DateTime.parse(json['at']! as String),
        payload: (json['payload']! as Map).cast<String, Object?>(),
      );
}

/// Rebuilds hazards from an unordered, possibly duplicated set of events.
///
/// * Duplicate event ids are applied once.
/// * Votes that arrive before their report are kept and attached once the
///   report shows up (common on mesh links).
/// * An official report replaces an earlier version of itself.
/// * The result is independent of input order.
Map<String, Hazard> foldHazardEvents(Iterable<HazardEvent> events) {
  final seen = <String>{};
  final reports = <String, Hazard>{};
  final votes = <String, List<HazardVote>>{};

  for (final event in events) {
    if (!seen.add(event.id)) continue;
    switch (event.kind) {
      case HazardEventKind.report:
        final candidate = Hazard.fromJson({...event.payload, 'votes': const []});
        final existing = reports[event.hazardId];
        if (existing == null || _replaces(candidate, existing)) reports[event.hazardId] = candidate;
      case HazardEventKind.vote:
        votes.putIfAbsent(event.hazardId, () => []).add(HazardVote.fromJson(event.payload));
      case HazardEventKind.credential || HazardEventKind.sample || HazardEventKind.sign:
        break; // not about a hazard; see trainedDevices, foldSamples and foldSigns
    }
  }

  return {
    for (final entry in reports.entries)
      entry.key: (votes[entry.key] ?? const <HazardVote>[])
          .fold(entry.value, (hazard, vote) => hazard.withVote(vote)),
  };
}

/// Which of two reports that claim one id stands, the same on every device:
/// an official one over any other, then its latest version, then the
/// earliest.
bool _replaces(Hazard candidate, Hazard existing) {
  int version(Hazard h) => officialRevision(h.toJson()) ?? -1;
  final a = version(candidate), b = version(existing);
  return a != b ? a > b : candidate.reportedAt.isBefore(existing.reportedAt);
}

/// Whether [event] is an official report that a later version, the one in
/// [hazards], has replaced. Nothing needs it any more.
bool isSuperseded(HazardEvent event, Map<String, Hazard> hazards) {
  if (event.kind != HazardEventKind.report) return false;
  final standing = hazards[event.hazardId];
  return standing != null &&
      standing.official &&
      (officialRevision(event.payload) ?? -1) < officialRevision(standing.toJson())!;
}

/// Devices that published a training credential.
Set<String> trainedDevices(Iterable<HazardEvent> events) => {
      for (final e in events)
        if (e.kind == HazardEventKind.credential && e.payload['type'] == 'training') e.deviceId,
    };

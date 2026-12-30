/// Traffic lights and stop signs that the map doesn't have, added by the
/// people who drive past them.
///
/// What one person adds is theirs at once: they saw it. Everybody else gets it
/// when a second person has added the same one. It works the other way round
/// too: a sign that is gone, or never was there, goes when two people say so.
///
/// They travel in the log of reports (lib/hazards/hazard_events.dart) as a
/// kind of their own. A sign isn't a hazard: it is no danger, it doesn't run
/// out after some hours, and an app that doesn't know the kind is never sent
/// it. Like reports, they are put together when they are read, as a pure
/// function of what was said, so every phone comes to the same signs in
/// whatever order the news got there.
///
/// Plain Dart.
library;

import 'package:latlong2/latlong.dart';

import '../hazards/hazard.dart' show HazardVote, VoteKind;
import '../hazards/hazard_events.dart';
import '../routing/road_signs.dart';

/// Between two directions, 0 to 180 degrees.
double turnBetween(num a, num b) {
  final turn = (a - b).abs() % 360;
  return (turn > 180 ? 360 - turn : turn).toDouble();
}

/// One sign, as one person added it.
class AddedSign {
  const AddedSign({
    required this.id,
    required this.sign,
    required this.at,
    required this.by,
    required this.when,
    this.way,
    this.also = const [],
  });

  final String id;

  /// A stop sign or a traffic light.
  final RoadSign sign;

  /// The junction, and not where somebody happened to press.
  final LatLng at;

  /// The other corners of a junction that is more than one point, as where a
  /// divided road crosses another: whoever comes by one of them meets the same
  /// lights.
  final List<LatLng> also;

  /// For a stop sign: which way you are going when you come to it, in degrees.
  /// The road that has right of way there must hear nothing of it. Lights are
  /// for everybody.
  final int? way;

  /// Who added it, and when.
  final String by;
  final DateTime when;

  static const kinds = {RoadSign.light, RoadSign.stop};

  Map<String, Object?> toJson() => {
    'id': id,
    'sign': sign.name,
    'lat': at.latitude,
    'lon': at.longitude,
    if (way != null) 'way': way,
    if (also.isNotEmpty)
      'also': [
        for (final corner in also) [corner.latitude, corner.longitude],
      ],
    'reportedBy': by,
    'reportedAt': when.toUtc().toIso8601String(),
  };

  /// Null for a sign that this version doesn't know, or that makes no sense: a
  /// stop sign without a side of the road would stop everybody.
  static AddedSign? tryFromJson(Map<String, Object?> json) {
    final sign = kinds.where((s) => s.name == json['sign']).firstOrNull;
    final when = DateTime.tryParse('${json['reportedAt']}');
    if (sign == null || when == null) return null;
    if (json case {'id': final String id, 'reportedBy': final String by, 'lat': final num lat, 'lon': final num lon}
        when lat.abs() <= 90 && lon.abs() <= 180) {
      final way = switch (json['way']) {
        final num way when way.isFinite => way.round() % 360,
        _ => null,
      };
      if (sign == RoadSign.stop && way == null) return null;
      final at = LatLng(lat.toDouble(), lon.toDouble());
      return AddedSign(
        id: id,
        sign: sign,
        at: at,
        also: [
          if (json['also'] case final List<Object?> corners)
            for (final corner in corners.take(mostCorners))
              if (corner case [final num lat, final num lon] when lat.abs() <= 90 && lon.abs() <= 180)
                // A junction is one place, whatever somebody sends.
                if (LatLng(lat.toDouble(), lon.toDouble()) case final point
                    when const Distance().distance(at, point) <= sameMeters)
                  point,
        ],
        way: sign == RoadSign.stop ? way : null,
        by: by,
        when: when,
      );
    }
    return null;
  }

  /// More corners than any junction has.
  static const mostCorners = 12;

  /// How close together two people put the same sign: from one corner of a wide
  /// junction to the other.
  static const sameMeters = 45.0;

  /// How much two directions may differ to be the same way into a junction.
  static const sameWay = 50.0;

  /// Whether [other] can be this very sign.
  bool isLike(AddedSign other) => sign == other.sign && isAt(other.at, other.way);

  /// Whether this is the sign at [place], for those going [way].
  bool isAt(LatLng place, num? way) =>
      const Distance().distance(at, place) <= sameMeters && isFor(way);

  /// Whether it is for somebody who goes [way].
  bool isFor(num? way) => this.way == null || way != null && turnBetween(this.way!, way) <= sameWay;
}

/// A sign with everything people have said of it.
class SignSpot {
  SignSpot._(this.first, this.ids, this.corners, this._words);

  /// The first to add it, which says where it stands.
  final AddedSign first;

  /// The ids it goes by: each of those who added it gave it one.
  final Set<String> ids;

  /// Every point of the road that it stands at.
  final List<LatLng> corners;

  /// The last thing each person said.
  final Map<String, _Word> _words;

  String get id => first.id;
  RoadSign get sign => first.sign;
  LatLng get at => first.at;
  int? get way => first.way;

  /// How many people say that it is there.
  late final int people = _words.values.where((w) => w.there).length;

  /// Two people have said that it isn't there since anybody last said it is.
  /// Whoever took back what they added themselves only made a mistake.
  late final bool isGone = () {
    DateTime? there;
    for (final word in _words.values) {
      if (word.there && (there == null || word.when.isAfter(there))) there = word.when;
    }
    return _words.values.where((w) => !w.there && !w.takesBack && (there == null || w.when.isAfter(there))).length >=
        enough;
  }();

  /// How many people it takes, to add one for everybody and to take one away.
  static const enough = 2;

  /// Whether everybody has it.
  bool get isShared => people >= enough && !isGone;

  /// Whether [person] says that it is there.
  bool isFrom(String person) => _words[person]?.there ?? false;

  /// Whether it is on the map of [person], who is believed about what they saw.
  bool isFor(String person) => switch (_words[person]) {
    null => isShared,
    final word => word.there && !isGone,
  };
}

class _Word {
  const _Word(this.when, {required this.there, this.takesBack = false});
  final DateTime when;
  final bool there, takesBack;
}

/// Puts together what [events] say about signs. What claims to be from after
/// [now], give or take a clock that is wrong, waits until then.
List<SignSpot> foldSigns(Iterable<HazardEvent> events, {required DateTime now}) {
  final seen = <String>{};
  final added = <String, AddedSign>{};
  final votes = <String, List<HazardVote>>{};
  final latest = now.add(const Duration(minutes: 10));
  for (final event in events) {
    if (event.kind != HazardEventKind.sign && event.kind != HazardEventKind.vote) continue;
    if (event.at.isAfter(latest) || !seen.add(event.id)) continue;
    if (event.kind == HazardEventKind.vote) {
      votes.putIfAbsent(event.hazardId, () => []).add(HazardVote.fromJson(event.payload));
    } else if (AddedSign.tryFromJson({...event.payload, 'id': event.hazardId}) case final sign?) {
      final before = added[sign.id];
      if (before == null || sign.when.isBefore(before.when)) added[sign.id] = sign;
    }
  }

  // Each is held against the first of its spot, and never against the others:
  // a row of junctions must not grow together.
  final inOrder = added.values.toList()
    ..sort((a, b) {
      final byTime = a.when.compareTo(b.when);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
  final spots = <List<AddedSign>>[];
  for (final sign in inOrder) {
    List<AddedSign>? nearest;
    var least = double.infinity;
    for (final spot in spots) {
      // Quicker than the real distance, and enough to rule out most.
      if ((spot.first.at.latitude - sign.at.latitude).abs() > 0.001 || !spot.first.isLike(sign)) continue;
      final meters = const Distance().distance(spot.first.at, sign.at);
      if (meters < least) (nearest, least) = (spot, meters);
    }
    nearest == null ? spots.add([sign]) : nearest.add(sign);
  }

  return [
    for (final spot in spots)
      () {
        final words = <String, _Word>{};
        void say(String person, _Word word) {
          final before = words[person];
          if (before == null || !word.when.isBefore(before.when)) words[person] = word;
        }

        final adders = {for (final sign in spot) sign.by};
        for (final sign in spot) {
          say(sign.by, _Word(sign.when, there: true));
        }
        for (final sign in spot) {
          for (final vote in votes[sign.id] ?? const <HazardVote>[]) {
            final there = vote.kind == VoteKind.confirm;
            say(vote.deviceId, _Word(vote.at, there: there, takesBack: !there && adders.contains(vote.deviceId)));
          }
        }
        return SignSpot._(
          spot.first,
          {for (final sign in spot) sign.id},
          {for (final sign in spot) ...[sign.at, ...sign.also]}.toList(),
          words,
        );
      }(),
  ].where((spot) => spot.people > 0).toList();
}

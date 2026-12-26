/// Which reports are about the same event.
///
/// Three drivers pass one crash and each reports it: that is one crash with
/// three people who saw it, not three unconfirmed ones. The reports stay as
/// they were sent, for that is what travels between phones. This puts them
/// together when they are read, as a pure function of the reports and votes
/// alone: neither the clock nor anybody's track record plays a part, so every
/// phone gets the same events, in whatever order the reports reached it, and
/// a mark never splits or merges just because time went by.
///
/// When it can't tell, it keeps two marks. And whatever it joins, no ground
/// is lost: every place that was reported stays in [Hazard.alsoAt], for
/// directions and warnings to keep clear of.
library;

import 'dart:math' as math;

import '../pois/poi.dart' show distanceMeters;
import 'hazard.dart';
import 'hazard_details.dart';
import 'hazard_engine.dart';

/// How close together two reports of [type] are the same event. 0 for a kind
/// that never is: of two "other" hazards nobody knows what they are.
///
/// Something on a road is reported some seconds after it was passed, and at
/// motorway speed ten of those are 300 metres. A flood or a wildfire is seen
/// from many sides of it.
double sameEventMeters(HazardType type) => switch (type) {
  HazardType.other => 0,
  HazardType.roadBlocked || HazardType.peopleHurt || HazardType.powerLines || HazardType.structuralCollapse => 200,
  HazardType.crash || HazardType.stoppedVehicle || HazardType.roadObject || HazardType.police => 400,
  HazardType.roadworks || HazardType.unrest || HazardType.gasLeak => 500,
  HazardType.trafficJam || HazardType.chemicalSpill || HazardType.contaminatedWater => 1000,
  HazardType.fire || HazardType.flood || HazardType.radiation || HazardType.leadDust => 2000,
  HazardType.roadWeather || HazardType.lava => 3000,
  HazardType.nuclearDetonation || HazardType.noInternet => 5000,
  HazardType.volcanicAsh || HazardType.volcanicEruption => 10000,
  HazardType.tsunami => 25000,
  HazardType.earthquake || HazardType.emp => 100000,
};

/// For what is over in a moment: how long after the first report another can
/// still be about it. An hour later it is an aftershock, or a second bomb.
/// Null for what lasts, where another report counts for as long as the first
/// is on the map.
Duration? _momentary(HazardType type) => switch (type) {
  HazardType.earthquake => const Duration(minutes: 15),
  HazardType.nuclearDetonation || HazardType.emp => const Duration(minutes: 30),
  _ => null,
};

/// Under this key in a report made while driving on a one-way road: which way
/// it goes, in degrees to the nearest ten. The halves of a divided highway are
/// two such roads, metres apart, and a crash on one is nothing to the other.
///
/// In a report of a traffic jam it is there on every road, as the way the
/// queue is facing: on a street with two directions the other one may be empty.
const roadDirectionKey = 'roadDirection';

int? _roadDirection(Hazard h) => switch (h.details[roadDirectionKey]) {
  final num degrees => degrees.round() % 360,
  _ => null,
};

/// Whether both are known to be about opposite sides of the road.
/// Not knowing is no reason to think so.
bool _oppositeSides(Hazard a, Hazard b) {
  final x = _roadDirection(a), y = _roadDirection(b);
  if (x == null || y == null) return false;
  return _between(x.toDouble(), y.toDouble()) > 120;
}

/// Between two directions, 0 to 180 degrees.
double _between(double a, double b) {
  final turn = (a - b).abs() % 360;
  return turn > 180 ? 360 - turn : turn;
}

/// Whether [report] is about the side of the road that leads to [bearing].
/// One that doesn't say which way it was going may be.
bool isYourSide(Hazard report, double bearing) => switch (_roadDirection(report)) {
  final way? => _between(way.toDouble(), bearing) <= 60,
  null => true,
};

/// Whether [report] may be put together with others at all. An official one
/// is kept up to date by its feed, a planned one is about its own hour, and a
/// demo must never vouch for anything real.
bool _joins(Hazard report) =>
    !report.official && !report.isDemo && report.startsAt == null && sameEventMeters(report.type) > 0;

/// How far [b] is from [a] if by kind and place they could be one event.
double? _apart(Hazard a, Hazard b) {
  if (a.type != b.type || _oppositeSides(a, b)) return null;
  // "It was out" and "it is out" are different news.
  if ((a.backAt == null) != (b.backAt == null)) return null;
  final meters = distanceMeters(a.latitude, a.longitude, b.latitude, b.longitude);
  return meters <= sameEventMeters(a.type) ? meters : null;
}

/// The last thing its own reporter said of [report].
VoteKind? _reportersWord(Hazard report) {
  HazardVote? latest;
  for (final v in report.votes) {
    if (v.deviceId == report.reportedBy && (latest == null || v.at.isAfter(latest.at))) latest = v;
  }
  return latest?.kind;
}

/// Whether its reporter took [report] back and nobody else stands by it.
bool _takenBack(Hazard report) {
  if (_reportersWord(report) != VoteKind.clear) return false;
  final latest = <String, HazardVote>{};
  for (final v in report.votes) {
    if (v.deviceId == report.reportedBy) continue;
    final before = latest[v.deviceId];
    if (before == null || v.at.isAfter(before.at)) latest[v.deviceId] = v;
  }
  return latest.values.every((v) => v.kind == VoteKind.clear);
}

/// What the reports come to: the [events] by the id of the first report of
/// each, and for every report the id of the event it is part of.
typedef JoinedReports = ({Map<String, Hazard> events, Map<String, String> eventOf});

/// Puts [reports], as `foldHazardEvents` returns them, together into events.
///
/// The earliest report of an event leads it: the mark is where that one is.
/// The others are measured against it and never against each other, or a row
/// of small floods would join up into one along a whole river. Each has to
/// have been made while the event was still on: after a crash was cleared
/// away, the next report there is a new crash.
JoinedReports joinReports(Map<String, Hazard> reports) {
  final events = <String, Hazard>{};
  final eventOf = {for (final id in reports.keys) id: id};
  final open = <HazardType, List<_Event>>{};
  final withdrawn = <Hazard>[];

  final standing = <Hazard>[];
  for (final report in reports.values) {
    if (!_joins(report)) {
      events[report.id] = report;
    } else if (_takenBack(report)) {
      withdrawn.add(report);
      events[report.id] = report;
    } else {
      standing.add(report);
    }
  }
  standing.sort((a, b) {
    final byTime = a.reportedAt.compareTo(b.reportedAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  });

  for (final report in standing) {
    final candidates = open.putIfAbsent(report.type, () => []);
    _Event? nearest;
    var least = double.infinity;
    for (final event in candidates) {
      final meters = _apart(event.lead, report);
      if (meters == null || meters >= least || !event.onAt(report.reportedAt)) continue;
      (nearest, least) = (event, meters);
    }
    if (nearest == null) {
      candidates.add(_Event(report));
    } else {
      nearest.add(report);
      eventOf[report.id] = nearest.lead.id;
    }
  }

  // Somebody who takes a report back takes back their own word. That others
  // had said "it's gone" of the same thing, on that report, still holds.
  for (final report in withdrawn) {
    _Event? nearest;
    var least = double.infinity;
    for (final event in open[report.type] ?? const <_Event>[]) {
      final meters = _apart(event.lead, report);
      final between = event.lead.reportedAt.difference(report.reportedAt).abs();
      if (meters == null || meters >= least || between > report.type.lifetime) continue;
      (nearest, least) = (event, meters);
    }
    nearest?.hear(report.votes.where((v) => v.deviceId != report.reportedBy));
  }

  for (final list in open.values) {
    for (final event in list) {
      events[event.lead.id] = event.joined;
    }
  }
  return (events: events, eventOf: eventOf);
}

class _Event {
  _Event(this.lead);

  final Hazard lead;
  final _others = <Hazard>[];
  final _heard = <HazardVote>[];
  Hazard? _joined;

  void add(Hazard report) {
    _others.add(report);
    _joined = null;
  }

  /// Votes cast on another report of this, since it was first reported.
  void hear(Iterable<HazardVote> votes) {
    _heard.addAll(votes.where((v) => v.deviceId != lead.reportedBy && v.at.isAfter(lead.reportedAt)));
    _joined = null;
  }

  /// Whether a report made at [time] can be about this.
  bool onAt(DateTime time) => switch (_momentary(lead.type)) {
    final window? => time.difference(lead.reportedAt) <= window,
    // By the votes alone: with track records, which depend on what became of
    // the events, one would hang on the other.
    null => assessHazard(joined, time).status.isActive,
  };

  Hazard get joined => _joined ??= _others.isEmpty && _heard.isEmpty ? lead : _join();

  Hazard _join() {
    final votes = [...lead.votes, ..._heard];
    for (final other in _others) {
      // Its reporter's own votes on it only take it back or put it back.
      votes.addAll(other.votes.where((v) => v.deviceId != other.reportedBy && v.deviceId != lead.reportedBy));
      // Having seen it too is as good as saying "still there". Seeing it
      // twice is not.
      if (other.reportedBy == lead.reportedBy || _reportersWord(other) == VoteKind.clear) continue;
      votes.add(
        HazardVote(
          deviceId: other.reportedBy,
          kind: VoteKind.confirm,
          at: other.reportedAt,
          distanceMeters: reporterDistance(other),
        ),
      );
    }
    final all = [lead, ..._others];
    // What the first one left out, somebody else may have known: the wind, or
    // how large the bomb was.
    final details = <String, Object?>{
      for (final other in _others.reversed)
        for (final MapEntry(:key, :value) in other.details.entries)
          if (!_aboutTheReport.contains(key)) key: value,
      ...lead.details,
    };
    return lead.copyWith(
      // The worse of two opinions is the one to be ready for.
      severity: all.map((r) => r.severity).reduce((a, b) => b.index > a.index ? b : a),
      description: all.map((r) => r.description).firstWhere((d) => d.isNotEmpty, orElse: () => ''),
      details: details,
      votes: votes,
      others: List.unmodifiable(_others),
      alsoAt: _elsewhere(details['wind']),
    );
  }

  /// Details that say something of one report and not of the event.
  static const _aboutTheReport = {reporterDistanceKey, roadDirectionKey, Hazard.backAtKey, 'source'};

  /// Nearer than this, two reported places are one.
  static const _samePlaceMeters = 100.0;

  /// The other places it was reported at. What drivers tell each other of has
  /// no ground to keep clear of, so there only the mark matters.
  List<Hazard> _elsewhere(Object? wind) {
    if (lead.type.isTraffic) return const [];
    final places = [lead];
    for (final other in _others) {
      if (places.any((p) => distanceMeters(p.latitude, p.longitude, other.latitude, other.longitude) < _samePlaceMeters)) {
        continue;
      }
      places.add(other.copyWith(details: {'wind': ?wind, ...other.details}));
    }
    return List.unmodifiable(places.skip(1));
  }
}

/// How far it is to the nearest place [hazard] was reported at.
double metersToNearest(Hazard hazard, double latitude, double longitude) => hazard.everywhere
    .map((h) => distanceMeters(latitude, longitude, h.latitude, h.longitude))
    .reduce(math.min);

/// Everybody who backed up [report], one of the reports [event] is made of:
/// those who saw it after its reporter did. Joining something that others
/// had already seen earns nobody their thanks.
Set<String> backersOf(Hazard event, Hazard report) => {
  for (final v in event.votes)
    if (v.kind == VoteKind.confirm &&
        v.deviceId != report.reportedBy &&
        (report.id == event.id || v.at.isAfter(report.reportedAt)))
      v.deviceId,
};

/// Whether [report] told people something: it was made before [event] had
/// been confirmed without it. After that it is worth a vote, no more, or
/// repeating what is on the map would be the easy way to a good name.
bool wasNews(Hazard event, Hazard report) =>
    report.id == event.id ||
    assessHazard(event, report.reportedAt.subtract(const Duration(milliseconds: 1))).status != HazardStatus.verified;

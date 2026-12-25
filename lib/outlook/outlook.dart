/// Where you stand, and for how long: for one place, when each hazard on
/// the map reaches it, and what that makes of any moment in the next six
/// hours.
///
/// Plain Dart. It adds no sums of its own: when a cloud arrives comes from
/// the shape the map draws (spread.dart), how far a hazard's own ground
/// reaches from what routes stay out of (danger_zone.dart), so the
/// sentence, the picture and the directions never disagree. All of it is an
/// estimate, and outlook_text.dart words it as one.
library;

import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../hazards/effects/danger_zone.dart';
import '../hazards/effects/pulse.dart';
import '../hazards/effects/distant.dart';
import '../hazards/effects/shaking.dart';
import '../hazards/effects/spread.dart';
import '../hazards/hazard.dart';
import '../hazards/hazard_details.dart';

/// How far ahead the outlook looks: as far as the clouds are drawn.
const outlookHorizon = Duration(hours: 6);

/// The answer, and the colour of the panel that gives it.
enum OutlookState {
  /// Nothing on the map reaches here in the time looked at.
  clear,

  /// Something is on its way, or may be: there is time to act.
  soon,

  /// Inside it.
  now,
}

/// What one hazard means for the place asked about.
class Threat {
  const Threat({
    required this.hazard,
    required this.metersAway,
    this.arrives,
    this.driftUnknown = false,
    this.confirmed = true,
    this.shaken,
    this.pulsedUntil,
  });

  final Hazard hazard;

  /// From the hazard's own position, not from the edge of its cloud.
  final double metersAway;

  /// When it gets here; in the past when it already has. Null when it
  /// isn't expected to, within the horizon.
  final DateTime? arrives;

  /// It drifts with the wind and nobody has said what the wind is: it could
  /// reach here, and there is no telling.
  final bool driftUnknown;

  /// Confirmed by people nearby, rather than one person's report.
  final bool confirmed;

  /// How it shook the place, for an earthquake that was felt there.
  final Shaken? shaken;

  /// For an electromagnetic pulse that reached the place: until when that is
  /// worth speaking of.
  final DateTime? pulsedUntil;

  bool reachedBy(DateTime at) => arrives != null && !arrives!.isAfter(at);
}

/// Everything there is to say about one place.
class Outlook {
  Outlook({required this.now, required List<Threat> threats})
    : threats = List.unmodifiable(threats..sort(_soonestFirst));

  final DateTime now;

  /// Soonest first; then those that might come, then the rest by distance.
  final List<Threat> threats;

  /// The first thing to get here, now or later.
  Threat? get first => threats.where((t) => t.arrives != null).firstOrNull;

  /// The nearest thing that might get here, for all anyone knows.
  Threat? get uncertain => threats.where((t) => t.driftUnknown && t.arrives == null).firstOrNull;

  /// The earthquake that shook here hardest, while it is worth speaking of
  /// at [at]: more may follow it.
  Threat? quake(DateTime at) {
    Threat? hardest;
    for (final t in threats) {
      if (t.shaken case final s? when s.until.isAfter(at)) {
        final best = hardest?.shaken;
        if (best == null || (s.intensity ?? 0) > (best.intensity ?? 0)) hardest = t;
      }
    }
    return hardest;
  }

  /// The nearest electromagnetic pulse that reached here, while it is worth
  /// speaking of at [at].
  Threat? pulse(DateTime at) {
    Threat? nearest;
    for (final t in threats) {
      if (!(t.pulsedUntil?.isAfter(at) ?? false)) continue;
      if (nearest == null || t.metersAway < nearest.metersAway) nearest = t;
    }
    return nearest;
  }

  /// Until when something that is already over still matters here.
  DateTime? get aftermathUntil {
    final until = [quake(now)?.shaken?.until, pulse(now)?.pulsedUntil].nonNulls;
    return until.isEmpty ? null : until.reduce((a, b) => a.isAfter(b) ? a : b);
  }

  /// The nearest hazard of any kind.
  Threat? get nearest => threats.isEmpty ? null : threats.reduce((a, b) => b.metersAway < a.metersAway ? b : a);

  /// What has reached here by [at].
  List<Threat> here(DateTime at) => [
    for (final t in threats)
      if (t.reachedBy(at)) t,
  ];

  OutlookState stateAt(DateTime at) {
    final arrives = first?.arrives;
    if (arrives != null) return arrives.isAfter(at) ? OutlookState.soon : OutlookState.now;
    return uncertain != null || quake(at) != null || pulse(at) != null ? OutlookState.soon : OutlookState.clear;
  }

  /// Everything the panel may speak of: what reaches here, might, or did and
  /// still matters. The rest is only close by, or not even that.
  Iterable<Threat> get warnings => threats.where(
    (t) =>
        t.arrives != null ||
        t.driftUnknown ||
        (t.shaken?.until.isAfter(now) ?? false) ||
        (t.pulsedUntil?.isAfter(now) ?? false),
  );

  /// The ids of the hazards in [warnings].
  late final Set<String> warnedOf = {for (final t in warnings) t.hazard.id};

  static int _soonestFirst(Threat a, Threat b) {
    final x = a.arrives, y = b.arrives;
    if (x != null && y != null) return x.compareTo(y);
    if (x != null) return -1;
    if (y != null) return 1;
    if (a.driftUnknown != b.driftUnknown) return a.driftUnknown ? -1 : 1;
    return a.metersAway.compareTo(b.metersAway);
  }
}

/// When a hazard's clock starts: at the planned time of a planned release,
/// otherwise when it was reported. A cloud reported two hours ago has two
/// hours' travel behind it.
DateTime hazardStart(Hazard hazard) => hazard.startsAt ?? hazard.reportedAt;

/// Hours since [hazard] started, at [at]; negative before a planned one.
double hoursSinceStart(Hazard hazard, DateTime at) =>
    at.difference(hazardStart(hazard)).inMilliseconds / Duration.millisecondsPerHour;

/// How far from its edge a hazard with no known wind is worth a warning: as
/// far as a moderate breeze would carry it in an hour.
const _unknownDriftMeters = 15000.0;

/// The same downwind of an eruption whose ash gets higher than this. No
/// volcano is higher than 7 km, so it is a tall column however tall the
/// mountain, and that is what buries towns a day's drive away.
const _tallAshMeters = 9000.0, _tallAshReachMeters = 200000.0;

/// Whether [hazard] could drift to [place], [meters] away, for all anyone
/// knows.
bool _mayDriftTo(Hazard hazard, LatLng place, double meters) {
  if (!driftUnknown(hazard)) return false;
  final beyond = meters - dangerZoneMeters(hazard);
  final eruption = hazard.type == HazardType.volcanicEruption ? hazard.eruption : null;
  if (eruption == null) return beyond <= _unknownDriftMeters;
  // Which way its ash goes is known, though not where it comes down.
  final top = eruption.ashTopMeters, toward = eruption.ashTowardDegrees;
  if (top == null) return false;
  if (beyond > (top > _tallAshMeters ? _tallAshReachMeters : _unknownDriftMeters)) return false;
  if (toward == null) return true;
  final bearing = const Distance().bearing(LatLng(hazard.latitude, hazard.longitude), place);
  final off = (bearing - toward).abs() % 360;
  return math.min(off, 360 - off) <= _ashSpreadDegrees;
}

/// How far to either side of where ash is said to go it may come down: the
/// wind differs from one height to the next, and turns.
const _ashSpreadDegrees = 45.0;

/// When [hazard] reaches [place], or null if it isn't expected to.
DateTime? arrivalAt(Hazard hazard, LatLng place) {
  final start = hazardStart(hazard);
  DateTime after(double hours) => start.add(Duration(milliseconds: (hours * Duration.millisecondsPerHour).round()));
  final meters = metersBetween(hazard, place);

  // Its own ground: a fire's edge, a detonation's rings.
  if (dangerZoneMeters(hazard) case final zone when zone > 0 && meters <= zone) return start;

  // The first wave. It is taken to slow down for nothing, so it is early
  // rather than late; and only the coast is in its way, which the map can't
  // tell: the sentence says so.
  if (hazard.tsunami case final tsunami?) {
    final hours = meters / tsunami.depth.speedMetersPerSecond / 3600;
    return hours <= outlookHorizon.inHours ? after(hours) : null;
  }

  final hours = plumeReachesAfter(hazard, place);
  return hours == null ? null : after(hours);
}

/// How fast the front of [hazard] moves, in metres an hour; null for one
/// that stays where it is.
double? frontMetersPerHour(Hazard hazard) =>
    hazard.tsunami == null ? plumeFrontMetersPerHour(hazard) : hazard.tsunami!.depth.speedKmh * 1000;

double metersBetween(Hazard hazard, LatLng place) =>
    const Distance().as(LengthUnit.Millimeter, LatLng(hazard.latitude, hazard.longitude), place) / 1000;

Threat _threatFrom(Hazard hazard, LatLng place, DateTime horizon, bool sure) {
  final arrives = arrivalAt(hazard, place);
  final meters = metersBetween(hazard, place);
  return Threat(
    hazard: hazard,
    metersAway: meters,
    arrives: arrives != null && !arrives.isAfter(horizon) ? arrives : null,
    driftUnknown: _mayDriftTo(hazard, place, meters),
    confirmed: sure,
    shaken: shakenBy(hazard, meters),
    pulsedUntil: pulsedUntil(hazard, meters, confirmed: sure),
  );
}

/// The outlook for [place] at [now], from the live hazards on the map.
/// [confirmed] says whether a report has been confirmed by people nearby.
Outlook outlookFor(
  LatLng place,
  Iterable<Hazard> hazards, {
  required DateTime now,
  bool Function(Hazard hazard)? confirmed,
}) {
  final horizon = now.add(outlookHorizon);
  return Outlook(
    now: now,
    threats: [
      for (final hazard in hazards)
        // A crash down the road is news for drivers, not for this place.
        if (hazard.type.isDanger && !hazard.type.isTraffic && !isDistant(hazard, place.latitude, place.longitude))
          // Of the places it was reported at, the one that matters most here.
          (hazard.everywhere.map((at) => _threatFrom(at, place, horizon, confirmed?.call(hazard) ?? true)).toList()
                ..sort(Outlook._soonestFirst))
              .first,
    ],
  );
}

/// How close a hazard that doesn't reach you is still worth knowing about.
/// Smoke is seen and smelt from much further off than a fallen wire.
double vicinityMeters(HazardType type) => type.spreadsWithWind ? 10000 : 3000;

/// Whether [threat] is that close, counted from its edge: a wildfire can be
/// 10 km across.
bool isNearby(Threat threat) =>
    threat.metersAway - (threat.hazard.wildfire?.radiusMeters ?? 0) <= vicinityMeters(threat.hazard.type);

/// Drifts with the wind, and the wind is anyone's guess.
bool driftUnknown(Hazard hazard) => hazard.wind == null && plumeDrifts(hazard);

/// The last moment to set out along [route] and still pass every point of
/// it before a hazard gets there.
///
/// [route] is points with the time each takes to reach. A point a hazard
/// already covers can't be passed in time, except at the start of a route
/// that leads out: ground you are standing in is ground you are leaving, so
/// points up to the first clear one don't count.
///
/// [LeaveBy.never] when nothing comes near the route.
LeaveBy leaveBy(Iterable<({LatLng at, Duration after})> route, Iterable<Hazard> hazards, {required DateTime now}) {
  DateTime? latest;
  Hazard? because, startsIn;
  var leftDanger = false, first = true;
  for (final point in route) {
    DateTime? arrives;
    Hazard? by;
    for (final hazard in hazards) {
      final at = arrivalAt(hazard, point.at);
      if (at != null && (arrives == null || at.isBefore(arrives))) {
        arrives = at;
        by = hazard;
      }
    }
    if (arrives == null || arrives.isAfter(now)) leftDanger = true;
    if (first && !leftDanger) startsIn = by;
    first = false;
    if (arrives == null || !leftDanger) continue;
    final leave = arrives.subtract(point.after);
    if (latest == null || leave.isBefore(latest)) {
      latest = leave;
      because = by;
    }
  }
  return LeaveBy(latest, because, startsIn: startsIn, leadsOut: leftDanger);
}

class LeaveBy {
  const LeaveBy(this.at, this.because, {this.startsIn, this.leadsOut = true});
  static const never = LeaveBy(null, null);

  /// Null when the route stays clear however late you leave.
  final DateTime? at;

  /// The hazard that sets the time.
  final Hazard? because;

  /// The hazard you are standing in as you set out, if any, and whether the
  /// route ever gets out of it.
  final Hazard? startsIn;
  final bool leadsOut;

  bool tooLate(DateTime now) => at != null && at!.isBefore(now);
}

/// Where the dial puts a time: a quarter of the way round is the first
/// twenty minutes or so and the end is six hours, so the near future, which matters
/// most, gets the most room. [turn] runs 0 to 1.
Duration dialTime(double turn) =>
    Duration(seconds: (outlookHorizon.inSeconds * math.pow(turn.clamp(0.0, 1.0), 2)).round());

/// The inverse of [dialTime].
double dialTurn(Duration ahead) => math.sqrt((ahead.inMilliseconds / outlookHorizon.inMilliseconds).clamp(0.0, 1.0));

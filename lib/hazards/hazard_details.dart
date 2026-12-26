/// Typed views over [Hazard.details]: the extra facts some hazard types
/// carry. Plain Dart (no Flutter), like the rest of the hazard model.
///
/// Each class reads itself from the details map and writes itself back, so
/// a report from a newer app with extra keys round-trips through an older
/// one without losing them.
library;

import 'dart:math' as math;
import 'effects/pulse.dart';

import 'hazard.dart';

/// Wind at the hazard: where it blows *from* and how hard. Meteorological
/// convention: a north wind (0°) blows *from* the north, carrying smoke
/// south.
class Wind {
  const Wind({required this.fromDegrees, required this.speedKmh, this.source = WindSource.manual});

  final double fromDegrees;
  final double speedKmh;
  final WindSource source;

  /// Below this, in km/h, the air carries nothing anywhere: a cloud creeps
  /// outward a little on every side, and there is no way it "drifts".
  static const stillKmh = 3.0;
  bool get isStill => speedKmh < stillKmh;

  /// Where the wind carries things, 0–360°.
  double get towardDegrees => (fromDegrees + 180) % 360;

  /// Where it blows to, in words: a wind from the north goes "south".
  String get towardWords => const [
    'north', 'north-east', 'east', 'south-east', 'south', 'south-west', 'west', 'north-west', //
  ][((towardDegrees + 22.5) ~/ 45) % 8];

  static const _compass = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];

  /// "NW", the 8-point compass direction it blows from.
  String get fromCompass => _compass[((fromDegrees % 360 + 22.5) ~/ 45) % 8];

  /// Plain-language strength, after the Beaufort scale.
  String get strength => switch (speedKmh) {
        < 6 => 'calm',
        < 20 => 'light',
        < 39 => 'moderate',
        < 62 => 'strong',
        _ => 'gale',
      };

  String get summary => '${speedKmh.round()} km/h from $fromCompass';

  Map<String, Object?> toJson() => {'from': fromDegrees, 'kmh': speedKmh, 'source': source.name};

  static Wind? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final from = raw['from'], kmh = raw['kmh'];
    if (from is! num || kmh is! num) return null;
    return Wind(
      fromDegrees: from.toDouble(),
      speedKmh: kmh.toDouble(),
      source: WindSource.values.asNameMap()[raw['source']] ?? WindSource.manual,
    );
  }
}

enum WindSource {
  /// Entered by the reporter.
  manual,

  /// A weather forecast for the hazard's position (online only).
  forecast,

  /// Looked up by the app for a hazard that came with no wind at all. It is
  /// Holdfast's estimate and nobody's report, so it draws the cloud and
  /// warns of it but never takes a choice away (see `RealHazards.firm`).
  /// Held on the device only: it is never sent to anyone.
  estimate,
}

/// Radiation, in levels a non-specialist can act on. Each maps to a dose
/// rate range and one instruction; the numbers are for people with a meter,
/// the advice is for everyone.
enum RadiationLevel {
  normal('Normal', '< 0.3 µSv/h', 'Natural background. No action needed.', 0, 0.3),
  elevated('Elevated', '0.3–10 µSv/h', 'Limit time outdoors. Stay informed.', 0.3, 10),
  high('High', '10 µSv/h – 1 mSv/h', 'Shelter indoors, away from windows. Close vents.', 10, 1000),
  veryHigh(
    'Very high',
    '1–100 mSv/h',
    'Shelter in a basement or the middle of a large building. Follow evacuation orders.',
    1000,
    100000,
  ),
  dangerous('Dangerous', '> 100 mSv/h', 'Leave the area now, or take the deepest shelter you can reach.', 100000, double.infinity);

  const RadiationLevel(this.label, this.range, this.advice, this.minUSvH, this.maxUSvH);

  final String label;

  /// Dose rate band, for people with a meter.
  final String range;
  final String advice;
  final double minUSvH, maxUSvH;

  /// The level a meter reading (µSv/h) falls in.
  static RadiationLevel forReading(double microSievertPerHour) =>
      values.lastWhere((l) => microSievertPerHour >= l.minUSvH, orElse: () => normal);

  /// The report severity a level implies, so the map's marker matches.
  HazardSeverity get severity => switch (this) {
        RadiationLevel.normal || RadiationLevel.elevated => HazardSeverity.low,
        RadiationLevel.high => HazardSeverity.moderate,
        RadiationLevel.veryHigh => HazardSeverity.high,
        RadiationLevel.dangerous => HazardSeverity.extreme,
      };
}

class RadiationDetails {
  const RadiationDetails({required this.level, this.reading});

  final RadiationLevel level;

  /// A meter reading in µSv/h, when the reporter has one.
  final double? reading;

  Map<String, Object?> toJson() => {'level': level.name, if (reading != null) 'uSvH': reading};

  static RadiationDetails? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final level = RadiationLevel.values.asNameMap()[raw['level']];
    if (level == null) return null;
    return RadiationDetails(level: level, reading: (raw['uSvH'] as num?)?.toDouble());
  }
}

/// Air burst (detonated above ground: widest blast damage, little fallout)
/// or surface burst (smaller blast radius, heavy local fallout downwind).
enum BurstType {
  air('Air burst'),
  surface('Ground burst');

  const BurstType(this.label);
  final String label;
}

/// Representative weapons by yield, for people who know what was reported
/// ("it was a big one") better than a number. Publicly documented yields.
enum NuclearPreset {
  davyCrockett('Davy Crockett, 1960s', 0.02),
  tactical('Small tactical', 0.3),
  hiroshima('Hiroshima-class', 15),
  nagasaki('Nagasaki-class', 21),
  w76('Submarine warhead', 100),
  w87('ICBM warhead', 300),
  b83('Large bomb', 1200),
  bravo('Largest US test', 15000),
  tsar('Largest ever tested', 50000);

  const NuclearPreset(this.label, this.yieldKt);
  final String label;
  final double yieldKt;
}

class NuclearDetails {
  const NuclearDetails({required this.yieldKt, this.preset, this.burst = BurstType.air});

  /// Yield in kilotons of TNT.
  final double yieldKt;

  /// The preset picked, if the yield came from one.
  final NuclearPreset? preset;
  final BurstType burst;

  /// "300 t" / "15 kt" / "1.2 Mt": the weight of TNT it equals.
  String get yieldLabel {
    if (yieldKt < 0.95) return '${(yieldKt * 1000).round()} t';
    if (yieldKt >= 1000) {
      final mt = yieldKt / 1000;
      return '${mt == mt.roundToDouble() ? mt.toStringAsFixed(0) : mt.toStringAsFixed(1)} Mt';
    }
    return '${yieldKt.toStringAsFixed(yieldKt < 9.5 && yieldKt.toStringAsFixed(1).endsWith('.0') == false ? 1 : 0)} kt';
  }

  Map<String, Object?> toJson() => {'kt': yieldKt, if (preset != null) 'preset': preset!.name, 'burst': burst.name};

  static NuclearDetails? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kt = raw['kt'];
    if (kt is! num || kt <= 0) return null;
    return NuclearDetails(
      yieldKt: kt.toDouble(),
      preset: NuclearPreset.values.asNameMap()[raw['preset']],
      burst: BurstType.values.asNameMap()[raw['burst']] ?? BurstType.air,
    );
  }
}

/// How deep the water is where a tsunami travels, which sets its speed:
/// a wave moves at about the square root of (gravity × depth), so the same
/// wave crosses deep ocean at jet speed and slows to a run near shore.
enum TsunamiDepth {
  deepOcean('Deep ocean', 4000),
  shelf('Continental shelf', 200),
  shallow('Lake or shallow coast', 50);

  const TsunamiDepth(this.label, this.meters);
  final String label;
  final double meters;

  /// Wave speed in m/s (shallow-water wave speed, √(g·d)).
  double get speedMetersPerSecond => math.sqrt(9.81 * meters);
  double get speedKmh => speedMetersPerSecond * 3.6;
}

/// A tsunami report placed at the wave's origin (an undersea earthquake or
/// landslide), with the water depth its speed depends on. Reports without
/// it are about the wave arriving somewhere, and draw no arrival rings.
class TsunamiDetails {
  const TsunamiDetails({required this.depth});
  final TsunamiDepth depth;

  /// Minutes after the event that the arrival rings show.
  static const ringMinutes = [10, 30, 60, 120];

  /// How far the first wave has travelled after [minutes].
  double reachMeters(int minutes) => depth.speedMetersPerSecond * minutes * 60;

  Map<String, Object?> toJson() => {'depth': depth.name};

  static TsunamiDetails? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final depth = TsunamiDepth.values.asNameMap()[raw['depth']];
    return depth == null ? null : TsunamiDetails(depth: depth);
  }
}

/// How high up a pulse came from, as far as anybody knows. Its height is all
/// that says how far it reached.
enum BurstHeight {
  upperAir('30 km', 'The upper air', 30000),
  edgeOfSpace('100 km', 'The edge of space', 100000),
  space('400 km', 'Space, as high as the space station', 400000);

  const BurstHeight(this.label, this.where, this.meters);
  final String label, where;
  final double meters;
}

/// An electromagnetic pulse whose height is known. Without it a report is
/// about electronics failing where it was made.
class EmpDetails {
  const EmpDetails({required this.height});
  final BurstHeight height;

  double get reachMeters => horizonMeters(height.meters);

  /// "1120 km": to the nearest ten, which is more than anyone knows.
  String get reachLabel => '${(reachMeters / 10000).round() * 10} km';

  Map<String, Object?> toJson() => {'height': height.name};

  static EmpDetails? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final height = BurstHeight.values.asNameMap()[raw['height']];
    return height == null ? null : EmpDetails(height: height);
  }
}

/// An earthquake as a seismological service measured it. A report from
/// someone who felt one has none of this.
class QuakeDetails {
  const QuakeDetails({required this.magnitude, required this.depthKm, this.place = '', this.tsunami = false});

  final double magnitude;

  /// How far under the ground it started. The deeper, the weaker the
  /// shaking above it.
  final double depthKm;

  /// Where, in the service's words: "29 km SW of Ferndale, CA".
  final String place;

  /// The service's own flag for an earthquake its tsunami centres look at.
  /// It is set for many that are far too small or too deep to raise a wave:
  /// ask [mayRaiseTsunami].
  final bool tsunami;

  /// Whether to send people on the coast to high ground. Below about
  /// magnitude 6.5, or deeper than 100 km, an earthquake hardly ever moves
  /// the sea floor enough, and a false alarm costs the next true one.
  bool get mayRaiseTsunami => tsunami && magnitude >= 6.5 && depthKm <= 100;

  /// "Magnitude 6.1".
  String get label => 'Magnitude ${magnitude.toStringAsFixed(1)}';

  Map<String, Object?> toJson() => {
    'mag': magnitude,
    'depthKm': depthKm,
    if (place.isNotEmpty) 'place': place,
    if (tsunami) 'tsunami': true,
  };

  static QuakeDetails? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final mag = raw['mag'], depth = raw['depthKm'], place = raw['place'];
    if (mag is! num || mag < 0 || mag > 10 || depth is! num) return null;
    return QuakeDetails(
      magnitude: mag.toDouble(),
      // Above sea level, in a volcano, it can be negative.
      depthKm: math.max(0, depth.toDouble()),
      place: place is String ? place.trim() : '',
      tsunami: raw['tsunami'] == true,
    );
  }
}

/// A wildfire as the agency fighting it describes it. A report from someone
/// who saw smoke has none of this.
class FireDetails {
  const FireDetails({
    required this.name,
    required this.hectares,
    this.place = '',
    this.contained,
    this.held = false,
  });

  /// What the agency calls it: "Greene Mountain", or "Fire 26LA-BOURNE"
  /// where fires only get a number.
  final String name;

  /// How much has burned so far, still alight or not. A rounded figure.
  final double hectares;

  /// Where, as far as the agency says: "Greene, TN", "Saskatchewan".
  final String place;

  /// How much of its edge is behind a line it isn't expected to cross, in
  /// percent; null when nobody said.
  final double? contained;

  /// Not expected to grow, in the agency's judgement.
  final bool held;

  /// The radius of a circle as large as what has burned. The feeds give the
  /// spot where a fire began and never its shape, so this is a guess at how
  /// far it reaches: a real one runs with the wind and up the slopes.
  double get radiusMeters => math.sqrt(hectares * 10000 / math.pi);

  /// "Greene Mountain fire". Some names say what they are already.
  String get label => name.isEmpty
      ? 'Wildfire'
      : RegExp(r'\b(fire|complex)\b', caseSensitive: false).hasMatch(name)
      ? name
      : '$name fire';

  /// "about 12 ha", "about 41,000 ha".
  String get size => 'about ${_thousands(hectares)} ha';

  /// "20% contained", "being held"; null when there is nothing to say.
  String? get control => switch (contained) {
    final share? => '${share.round()}% contained',
    null => held ? 'being held' : null,
  };

  Map<String, Object?> toJson() => {
    'name': name,
    'hectares': hectares,
    if (place.isNotEmpty) 'place': place,
    if (contained != null) 'contained': contained,
    if (held) 'held': true,
  };

  static FireDetails? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'], hectares = raw['hectares'], place = raw['place'], contained = raw['contained'];
    // The largest wildfire on record burned some 20 million hectares.
    if (hectares is! num || hectares < 0 || hectares > 5e7) return null;
    return FireDetails(
      name: name is String ? name.trim() : '',
      hectares: hectares.toDouble(),
      place: place is String ? place.trim() : '',
      contained: contained is num && contained >= 0 && contained <= 100 ? contained.toDouble() : null,
      held: raw['held'] == true,
    );
  }
}

/// What an official eruption is like: a volcano with ash in the sky, from the
/// warnings to aircraft, or an American one on alert, from the USGS.
class EruptionDetails {
  const EruptionDetails({required this.name, this.ashTopMeters, this.ashMoves, this.alert});

  /// Of the volcano.
  final String name;

  /// How high the ash gets, from sea level; null when there is none.
  final double? ashTopMeters;

  /// Which way the ash goes, as a compass point: "NE", "NNW".
  final String? ashMoves;

  /// The USGS's alert: "orange" or "red".
  final String? alert;

  static const _points = [
    'N', 'NNE', 'NE', 'ENE', 'E', 'ESE', 'SE', 'SSE', 'S', 'SSW', 'SW', 'WSW', 'W', 'WNW', 'NW', 'NNW', //
  ];
  static const _words = [
    'north', 'north-east', 'east', 'south-east', 'south', 'south-west', 'west', 'north-west', //
  ];

  /// Where the ash goes, 0–360°.
  double? get ashTowardDegrees => ashMoves == null ? null : _points.indexOf(ashMoves!) * 22.5;

  /// It is erupting, as far as anybody has said, and not only expected to.
  bool get erupting => ashTopMeters != null || alert == 'red';

  /// "Semeru eruption", "Great Sitkin volcano".
  String get label => '$name ${erupting ? 'eruption' : 'volcano'}';

  /// "ash up to 4,600 m, moving north-east"; null when there is none.
  String? get ash {
    final top = ashTopMeters, toward = ashTowardDegrees;
    if (top == null) return null;
    return [
      'ash up to ${_thousands(top)} m',
      if (toward != null) 'moving ${_words[(toward / 45).round() % 8]}',
    ].join(', ');
  }

  Map<String, Object?> toJson() => {
    'name': name,
    if (ashTopMeters != null) 'ashTopM': ashTopMeters,
    if (ashMoves != null) 'ashMoves': ashMoves,
    if (alert != null) 'alert': alert,
  };

  static EruptionDetails? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'], top = raw['ashTopM'], moves = raw['ashMoves'], alert = raw['alert'];
    if (name is! String || name.trim().isEmpty) return null;
    return EruptionDetails(
      name: name.trim(),
      // The highest ever measured reached 57 km.
      ashTopMeters: top is num && top > 0 && top <= 60000 ? top.toDouble() : null,
      ashMoves: _points.contains(moves) ? moves as String : null,
      alert: alert == 'orange' || alert == 'red' ? alert as String : null,
    );
  }
}

/// "41,000".
String _thousands(double n) => n.round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');

/// Under this key, which version of an official report this is: feeds put
/// their first numbers right for hours. See `foldHazardEvents`.
const revisionKey = 'revision';

/// The version of the official report [payload] (a hazard's JSON), or null
/// for one that isn't official and so is never revised.
int? officialRevision(Map<String, Object?> payload) {
  if (payload['official'] != true) return null;
  final details = payload['details'];
  final revision = details is Map ? details[revisionKey] : null;
  return revision is int ? revision : 0;
}

/// Where a report's facts come from when it isn't a first-hand sighting:
/// an official advisory, a news report. Shown with a link so people can
/// read the original. A source is a citation, not a verification: sourced
/// reports are confirmed or cleared by people nearby like any other.
class ReportSource {
  const ReportSource({required this.name, required this.url});

  /// Who published it: "U.S. Army".
  final String name;

  /// Only web links are kept: anything else (a `file:` or `intent:` link
  /// from a malicious report) is dropped before it reaches a button.
  final Uri url;

  /// The site, for a glance at who is talking: "army.mil".
  String get site => url.host.startsWith('www.') ? url.host.substring(4) : url.host;

  Map<String, Object?> toJson() => {'name': name, 'url': url.toString()};

  static ReportSource? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'], link = raw['url'];
    if (name is! String || name.trim().isEmpty || link is! String) return null;
    final url = Uri.tryParse(link);
    if (url == null || !(url.isScheme('https') || url.isScheme('http')) || url.host.isEmpty) return null;
    return ReportSource(name: name.trim(), url: url);
  }
}

/// Typed access to a hazard's details.
extension HazardDetailsX on Hazard {
  /// What to call it: a wildfire or a volcano by its name.
  String get label => wildfire?.label ?? eruption?.label ?? kindLabel;

  Wind? get wind => Wind.fromJson(details['wind']);

  /// When a planned release happens (a controlled detonation, a burn), if
  /// the report is about one. Ignored when missing or unreadable.
  DateTime? get startsAt => switch (details['startsAt']) {
        final String raw => DateTime.tryParse(raw),
        _ => null,
      };

  /// True while a planned release is still ahead.
  bool plannedAt(DateTime now) => startsAt?.isAfter(now) ?? false;
  RadiationDetails? get radiation => RadiationDetails.fromJson(details['radiation']);
  NuclearDetails? get nuclear => NuclearDetails.fromJson(details['nuclear']);
  ReportSource? get source => ReportSource.fromJson(details['source']);
  QuakeDetails? get quake => QuakeDetails.fromJson(details['quake']);
  TsunamiDetails? get tsunami => TsunamiDetails.fromJson(details['tsunami']);
  FireDetails? get wildfire => FireDetails.fromJson(details['fire']);
  EruptionDetails? get eruption => EruptionDetails.fromJson(details['eruption']);
  EmpDetails? get emp => EmpDetails.fromJson(details['emp']);
}

/// Builds the details map for a new report.
Map<String, Object?> hazardDetails({
  Wind? wind,
  RadiationDetails? radiation,
  NuclearDetails? nuclear,
  DateTime? startsAt,
  ReportSource? source,
  TsunamiDetails? tsunami,
  QuakeDetails? quake,
  FireDetails? wildfire,
  EmpDetails? emp,
}) =>
    {
      if (wind != null) 'wind': wind.toJson(),
      if (startsAt != null) 'startsAt': startsAt.toUtc().toIso8601String(),
      if (radiation != null) 'radiation': radiation.toJson(),
      if (nuclear != null) 'nuclear': nuclear.toJson(),
      if (source != null) 'source': source.toJson(),
      if (tsunami != null) 'tsunami': tsunami.toJson(),
      if (quake != null) 'quake': quake.toJson(),
      if (wildfire != null) 'fire': wildfire.toJson(),
      if (emp != null) 'emp': emp.toJson(),
    };

/// How far from the hazard its reporter was, in metres: under this key in
/// the report's details. A distance, never a position.
const reporterDistanceKey = 'reporterMeters';

/// [meters] made rough before it is shared: up to the next 100 m near by,
/// to the next kilometre beyond. Enough to weigh a report by, and too coarse
/// to find anybody with. Always up: rounding must never bring a voter near
/// enough to count as a witness when they weren't.
double roughDistance(double meters) =>
    meters < 1000 ? math.max(100, (meters / 100).ceil() * 100).toDouble() : (meters / 1000).ceil() * 1000.0;

/// How far away the reporter of [hazard] was, when their device knew.
double? reporterDistance(Hazard hazard) => switch (hazard.details[reporterDistanceKey]) {
  final num meters when meters >= 0 => meters.toDouble(),
  _ => null,
};

/// [text] with its first letter as a sentence starts.
String sentenceCase(String text) => text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);

/// How far a cloud gets, in a sentence: "Could drift 10 km south within an
/// hour", or "Could drift south: 20 km in 1 h, 60 km in 3 h, 120 km in 6 h".
/// Many clouds thin out before the last hour and stop, and a list of the
/// same distance three times reads like a mistake. In still air it goes no
/// way in particular: "Could spread all around: 0.6 km in 1 h, …".
String spreadInWords(List<({double hours, double meters})> reach, Wind? wind) {
  String km(double meters) => '${(meters / 1000).toStringAsFixed(meters < 10000 ? 1 : 0)} km'.replaceFirst('.0 ', ' ');
  String hours(double h) => h < 1 ? '${(h * 60).round()} min' : '${h.round()} h';
  final (verb, way) = switch (wind) {
    null => ('drift', 'downwind'),
    Wind(isStill: true) => ('spread', 'all around'),
    _ => ('drift', wind.towardWords),
  };
  final steps = <({double hours, double meters})>[];
  for (final step in reach) {
    if (steps.isEmpty || km(step.meters) != km(steps.last.meters)) steps.add(step);
  }
  if (steps.length == 1) {
    final within = steps.single.hours == 1 ? 'an hour' : hours(steps.single.hours);
    return 'Could $verb ${km(steps.single.meters)} $way within $within';
  }
  return 'Could $verb $way: ${[for (final s in steps) '${km(s.meters)} in ${hours(s.hours)}'].join(', ')}';
}

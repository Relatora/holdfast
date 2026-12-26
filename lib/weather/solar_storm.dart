/// Solar storms: what the sun is doing to the Earth, and whether it matters
/// where you are.
///
/// Plain Dart. When the sun throws off a cloud of charged gas, a coronal
/// mass ejection (CME), and it hits the Earth, the magnetic field shakes.
/// That drives currents through long power lines. In March 1989 one of these
/// storms blacked out Quebec for nine hours.
///
/// NOAA's Space Weather Prediction Center watches for them and grades them
/// G1 to G5, free and with no key. A storm has no spot on the map: it is
/// about how near the magnetic pole you are. So it isn't a pin that anybody
/// reports, but an official alert, like those about the weather, for
/// wherever on Earth it reaches.
library;

import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'weather_alert.dart';

/// One level of NOAA's scale for geomagnetic storms.
///
/// [reaches] is the geomagnetic latitude NOAA gives in its own warnings:
/// "area of impact primarily poleward of 60 degrees".
enum StormLevel {
  g1('Minor', 60),
  g2('Moderate', 55),
  g3('Strong', 50),
  g4('Severe', 45),
  g5('Extreme', 40);

  const StormLevel(this.word, this.reaches);
  final String word;
  final double reaches;

  /// "G4".
  String get code => name.toUpperCase();

  /// Null for 0, which is no storm, and for what isn't on the scale.
  static StormLevel? of(int g) => g >= 1 && g <= values.length ? values[g - 1] : null;

  /// Whether the power, and not only the northern lights, is at stake.
  bool get grave => index >= g4.index;
}

/// The magnetic pole that the whole field turns about, which is not where a
/// compass points (IGRF, 2025).
const _pole = LatLng(80.8, -72.8);

/// How far [place] is from the magnetic equator, in degrees north or south.
/// The pole leans towards America, so Sarnia at 43 north counts as 52, about
/// as far up as London, which is at 51.
double geomagneticLatitude(LatLng place) {
  double rad(double degrees) => degrees * math.pi / 180;
  final a = rad(place.latitude), b = rad(_pole.latitude), apart = rad(place.longitude - _pole.longitude);
  final sine = math.sin(a) * math.sin(b) + math.cos(a) * math.cos(b) * math.cos(apart);
  return (math.asin(sine.clamp(-1.0, 1.0)) * 180 / math.pi).abs();
}

/// The place that is [latitude] degrees from the magnetic equator, negative in
/// the south, and [round] degrees around the pole: the other way about.
LatLng placeAtGeomagnetic(double latitude, double round) {
  double rad(double degrees) => degrees * math.pi / 180;
  final a = rad(_pole.latitude), far = rad(90 - latitude), b = rad(round);
  final sine = math.sin(a) * math.cos(far) + math.cos(a) * math.sin(far) * math.cos(b);
  final east = math.atan2(math.sin(b) * math.sin(far) * math.cos(a), math.cos(far) - math.sin(a) * sine);
  return LatLng(
    math.asin(sine.clamp(-1.0, 1.0)) * 180 / math.pi,
    (_pole.longitude + east * 180 / math.pi + 540) % 360 - 180,
  );
}

/// What NOAA says of the storm now, and of the worst of each of the coming
/// days.
class SolarForecast {
  const SolarForecast({required this.at, this.now, this.days = const [], this.until, this.cause = ''});

  /// When NOAA drew it up.
  final DateTime at;

  /// The storm going on, or null while there is none, which can be so on a
  /// day that has one.
  final StormLevel? now;

  /// By UTC day, today first; a null level is a quiet day.
  final List<({DateTime day, StormLevel? level})> days;

  /// When the warning that is out for the storm now runs to.
  final DateTime? until;

  /// NOAA's own remark: "Anticipated arrival of a CME".
  final String cause;

  bool get stormy => now != null || days.any((d) => d.level != null);

  /// Reads products/noaa-scales.json: "0" is now, "1" to "3" are today and
  /// the two days after it. Null when it isn't what it should be: never a
  /// quiet forecast made of nonsense.
  static SolarForecast? parse(Object? body) {
    if (body is! Map) return null;
    int? scale(Object? entry) => switch (entry) {
      {'G': {'Scale': final String g}} => int.tryParse(g),
      _ => null,
    };
    DateTime? stamp(Object? entry) => switch (entry) {
      {'DateStamp': final String d, 'TimeStamp': final String t} => DateTime.tryParse('${d}T${t}Z'),
      _ => null,
    };
    final at = stamp(body['0']), g = scale(body['0']);
    if (at == null || g == null) return null;
    return SolarForecast(
      at: at,
      now: StormLevel.of(g),
      days: [
        for (final key in const ['1', '2', '3'])
          if ((stamp(body[key]), scale(body[key])) case (final day?, final g?))
            (day: DateTime.utc(day.year, day.month, day.day), level: StormLevel.of(g)),
      ],
    );
  }

  /// This, with what products/alerts.json knows besides: how long the
  /// warning runs and what the storm comes from. Without that it stands.
  SolarForecast withMessages(Object? body) {
    if (body is! List) return this;
    DateTime? until;
    String? cause;
    for (final entry in body) {
      if (entry is! Map || entry['message'] is! String) continue;
      final message = (entry['message'] as String).replaceAll('\r', '');
      // Newest first. Most are about radio bursts and electrons, or about
      // unrest too weak to be a storm.
      if (!message.contains('Geomagnetic')) continue;
      if (message.contains('WARNING:') && RegExp(r'Scale: G[1-5]').hasMatch(message)) {
        final to = _utc(RegExp(r'(?:Now Valid Until|Valid To): (.+) UTC').firstMatch(message)?[1]);
        if (to != null && (until == null || to.isAfter(until))) until = to;
      }
      if (cause == null && message.contains('WATCH:') && message.contains('Predicted')) {
        cause = RegExp(r'Comment: *([^\n]+)').firstMatch(message)?[1]?.trim() ?? '';
      }
    }
    return SolarForecast(
      at: at,
      now: now,
      days: days,
      until: until != null && until.isAfter(at) ? until : null,
      cause: cause ?? '',
    );
  }

  Map<String, Object?> toJson() => {
    'at': at.millisecondsSinceEpoch,
    'now': now?.name,
    'days': [
      for (final d in days) {'day': d.day.millisecondsSinceEpoch, 'level': d.level?.name},
    ],
    'until': until?.millisecondsSinceEpoch,
    'cause': cause,
  };

  static SolarForecast fromJson(Map<String, dynamic> j) {
    DateTime time(Object? ms) => DateTime.fromMillisecondsSinceEpoch(ms as int, isUtc: true);
    StormLevel? level(Object? name) => name == null ? null : StormLevel.values.byName(name as String);
    return SolarForecast(
      at: time(j['at']),
      now: level(j['now']),
      days: [for (final d in j['days'] as List) (day: time((d as Map)['day']), level: level(d['level']))],
      until: j['until'] == null ? null : time(j['until']),
      cause: j['cause'] as String,
    );
  }
}

/// "2026 Dec 24 0300".
DateTime? _utc(String? text) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final m = RegExp(r'^(\d{4}) (\w{3}) (\d{1,2}) (\d{2})(\d{2})').firstMatch(text ?? '');
  final month = m == null ? 0 : months.indexOf(m[2]!) + 1;
  return month == 0
      ? null
      : DateTime.utc(int.parse(m![1]!), month, int.parse(m[3]!), int.parse(m[4]!), int.parse(m[5]!));
}

/// How long a storm goes on for at least: it is graded in blocks of three
/// hours.
const _block = Duration(hours: 3);

/// The alerts that [forecast] comes to at [place], gravest first: the storm
/// now, and each one that is coming, days on end counted as one.
///
/// Where a storm doesn't reach there is nothing to say, but for the two
/// gravest: those upset satellites, and so finding your way, everywhere.
List<WeatherAlert> solarAlerts(SolarForecast forecast, LatLng place, DateTime now) {
  final storms = <({StormLevel level, DateTime from, DateTime until, bool on})>[];
  if (forecast.now case final level?) {
    final until = forecast.until ?? forecast.at.add(_block);
    storms.add((level: level, from: forecast.at, until: until, on: true));
  }
  for (final (:day, :level) in forecast.days) {
    if (level == null) continue;
    final end = day.add(const Duration(days: 1));
    final same = storms.indexWhere((s) => s.level == level && !s.until.isBefore(day));
    if (same >= 0) {
      final s = storms[same];
      // Going on now and expected all day: until the day is out.
      if (end.isAfter(s.until)) storms[same] = (level: level, from: s.from, until: end, on: s.on);
    } else if (!storms.any((s) => s.level.index >= level.index && s.from.isBefore(end) && s.until.isAfter(day))) {
      storms.add((level: level, from: day, until: end, on: false));
    }
  }
  final latitude = geomagneticLatitude(place);
  // One of each level: it is told of, and remembered, by that.
  final said = <StormLevel>{};
  return [
    for (final (:level, :from, :until, :on) in storms)
      if (until.isAfter(now) && (latitude >= level.reaches || level.grave) && said.add(level))
        stormAlert(level, from: from, until: until, near: latitude >= level.reaches, on: on, cause: forecast.cause),
  ]..sort((a, b) => b.level.index.compareTo(a.level.index));
}

/// The alert about one storm. [near] enough to the pole it is about the
/// power, and elsewhere only about satellites and radio. Not [on] yet is
/// "expected". [cause] is the forecasters' own remark.
WeatherAlert stormAlert(
  StormLevel level, {
  required DateTime from,
  required DateTime until,
  bool near = true,
  bool on = true,
  String cause = '',
}) => WeatherAlert(
  key: 'swpc:${level.code}',
  source: AlertSource.swpc,
  // A day is all a forecast is good for: that day has come is no sign that
  // the storm has.
  name: '${level.word} solar storm (${level.code})${on ? '' : ' expected'}',
  // Never "act": that is for taking shelter, and nobody has to from this.
  level: near && level.grave ? AlertLevel.serious : AlertLevel.note,
  from: from,
  until: until,
  area: near ? 'Everywhere this far from the equator' : 'Satellites and radio, everywhere',
  advice: switch (level) {
    _ when !near =>
      'GPS can be off by a lot, so check the road signs. Satellite phones and long-range radio may cut out.',
    StormLevel.g4 || StormLevel.g5 =>
      'Get ready for a power cut. Charge phones and power banks, fill containers with water, and download the maps '
          'you need.\n\nIf the lights go out, unplug electronics until the power is steady again. If someone at home '
          'depends on a medical device, arrange backup power now. GPS can be off by a lot, so check the road signs.',
    StormLevel.g3 =>
      'Nothing to do but keep your phone charged. The lights may flicker, and GPS and long-range radio may be less '
          'reliable for some hours.',
    _ => 'Nothing to do. Look for the northern lights if the sky is clear and dark.',
  },
  text: [
    'A stream of charged gas from the sun is shaking the Earth\'s magnetic field. It can\'t hurt you: the air above '
        'takes the brunt. It is long power lines, satellites and radio that feel it.',
    if (level.grave)
      'In March 1989 a solar storm blacked out Quebec for nine hours. The grid has better protection today, but a '
          'storm this strong is what that protection is for.',
    if (cause.isNotEmpty) 'From the forecasters: $cause',
    'Forecasts are for whole days and are often off by some hours. How strong a storm is, is only certain once it '
        'has started.',
  ].join('\n\n'),
);

/// "Quiet", or what there is: for the line in the list of hazards.
String solarStatus(SolarForecast? forecast, List<WeatherAlert> here) {
  if (forecast == null) return 'Not checked yet.';
  if (here.isNotEmpty) return '${here.first.name}${here.length > 1 ? ', and ${here.length - 1} more' : ''}.';
  if (!forecast.stormy) return 'The sun is quiet for the next three days.';
  final worst = [
    forecast.now,
    for (final d in forecast.days) d.level,
  ].nonNulls.reduce((a, b) => a.index > b.index ? a : b);
  return '${worst.word} storm (${worst.code}), too weak to matter here.';
}

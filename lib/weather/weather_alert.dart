/// An official weather alert: what it says, where and when it holds, and
/// what it makes of the panel's answer.
///
/// Plain Dart. The alerts come from the US National Weather Service and from
/// Environment Canada (weather_service.dart), and from Canada's authorities
/// (alert_ready.dart), who grade them in different ways; [AlertLevel] is the
/// one scale the app uses. Two things it never
/// does: block a route, because an alert covers a county and not a street,
/// and stay quiet about its age, because an old alert is no all-clear.
library;

import 'package:latlong2/latlong.dart';

import '../hazards/hazard_details.dart' show sentenceCase;
import '../outlook/outlook.dart';
import '../outlook/outlook_text.dart';

/// How much an alert asks of you.
///
/// About half of all alerts on a winter's day are advisories and statements.
/// If each one coloured the panel, nobody would look when it mattered.
enum AlertLevel {
  /// Worth a line on the panel: advisories, watches, statements and the
  /// milder warnings.
  note,

  /// Turns the panel amber: a dangerous warning, or a tornado watch.
  serious,

  /// Turns it red: take shelter or get out, now.
  act;

  bool get turnsPanel => this != note;
}

/// Who issued it.
enum AlertSource {
  nws('the US National Weather Service', 'weather.gov', 'https://www.weather.gov/alerts'),
  canada('Environment and Climate Change Canada', 'weather.gc.ca', 'https://weather.gc.ca/index_e.html'),

  /// Canada's emergencies that aren't the weather (alert_ready.dart).
  alertReady(
    'Canada’s authorities, through the NAAD System of Pelmorex (Alert Ready)',
    'alertready.ca',
    'https://www.alertready.ca/',
  ),

  /// Storms from the sun (solar_storm.dart), for the whole planet.
  swpc(
    'the NOAA Space Weather Prediction Center',
    'swpc.noaa.gov',
    'https://www.swpc.noaa.gov/communities/space-weather-enthusiasts-dashboard',
  );

  const AlertSource(this.credit, this.site, this.url);

  /// What it asks to be called where its data is shown.
  final String credit;
  final String site, url;
}

class WeatherAlert {
  const WeatherAlert({
    required this.key,
    required this.source,
    required this.name,
    required this.level,
    required this.from,
    required this.until,
    this.openEnded = false,
    this.area = '',
    this.advice = '',
    this.text = '',
    this.rings = const [],
  });

  /// The same for every update of one alert, so nobody is told twice.
  final String key;
  final AlertSource source;

  /// "Winter storm warning".
  final String name;
  final AlertLevel level;
  final DateTime from, until;

  /// Nobody can say when it ends: a river in flood. [until] is then only when
  /// the service means to have looked again.
  final bool openEnded;

  /// The places it names.
  final String area;

  /// What to do and what is coming, in the service's own words.
  final String advice, text;

  /// The outlines of where it holds. Empty for the many US alerts that name
  /// zones instead: those hold for the place that was asked about.
  final List<List<LatLng>> rings;

  /// From the sun, and not about the weather.
  bool get solar => source == AlertSource.swpc;

  /// A nuclear plant in trouble, or radiation: a category of its own.
  bool get nuclear => _isOneOf(nuclearAlerts, name);

  /// An emergency in Canada that is neither the weather nor a nuclear plant.
  /// The American ones come with the weather, from one service.
  bool get emergency => source == AlertSource.alertReady && !nuclear;

  /// The same alert, known by [key].
  WeatherAlert named(String key) => WeatherAlert(
    key: key,
    source: source,
    name: name,
    level: level,
    from: from,
    until: until,
    openEnded: openEnded,
    area: area,
    advice: advice,
    text: text,
    rings: rings,
  );

  bool activeAt(DateTime at) => !from.isAfter(at) && until.isAfter(at);

  /// Whether it holds at [place], or so near its edge that it may as well:
  /// the outlines are drawn along county lines, and storms don't read maps.
  bool covers(LatLng place) => rings.isEmpty || rings.any((r) => _inside(r, place) || _nearEdge(r, place));

  Map<String, Object?> toJson() => {
    'key': key,
    'source': source.name,
    'name': name,
    'level': level.name,
    'from': from.millisecondsSinceEpoch,
    'until': until.millisecondsSinceEpoch,
    'openEnded': openEnded,
    'area': area,
    'advice': advice,
    'text': text,
    'rings': [
      for (final r in rings)
        [
          for (final p in r) ...[p.longitude, p.latitude],
        ],
    ],
  };

  static WeatherAlert fromJson(Map<String, dynamic> j) => WeatherAlert(
    key: j['key'] as String,
    source: AlertSource.values.byName(j['source'] as String),
    name: j['name'] as String,
    level: AlertLevel.values.byName(j['level'] as String),
    from: DateTime.fromMillisecondsSinceEpoch(j['from'] as int),
    until: DateTime.fromMillisecondsSinceEpoch(j['until'] as int),
    openEnded: j['openEnded'] == true,
    area: j['area'] as String,
    advice: j['advice'] as String,
    text: j['text'] as String,
    rings: [
      for (final r in j['rings'] as List)
        [
          for (var i = 0; i + 1 < (r as List).length; i += 2)
            LatLng((r[i + 1] as num).toDouble(), (r[i] as num).toDouble()),
        ],
    ],
  );
}

// ---- Where -------------------------------------------------------------------

const _edgeMeters = 1000.0;
const _metersPerDegree = 111320.0;

bool _inside(List<LatLng> ring, LatLng p) {
  var inside = false;
  for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    final a = ring[i], b = ring[j];
    if ((a.latitude > p.latitude) != (b.latitude > p.latitude) &&
        p.longitude <
            (b.longitude - a.longitude) * (p.latitude - a.latitude) / (b.latitude - a.latitude) + a.longitude) {
      inside = !inside;
    }
  }
  return inside;
}

bool _nearEdge(List<LatLng> ring, LatLng p) {
  // Flat-earth metres around [p]: exact enough for one kilometre.
  final east = _metersPerDegree * const Distance().distance(p, LatLng(p.latitude, p.longitude + 0.01)) / 1113.2;
  double x(LatLng q) => (q.longitude - p.longitude) * east;
  double y(LatLng q) => (q.latitude - p.latitude) * _metersPerDegree;
  for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    final ax = x(ring[j]), ay = y(ring[j]), dx = x(ring[i]) - ax, dy = y(ring[i]) - ay;
    final length = dx * dx + dy * dy;
    final t = length == 0 ? 0.0 : (-(ax * dx + ay * dy) / length).clamp(0.0, 1.0);
    final cx = ax + t * dx, cy = ay + t * dy;
    if (cx * cx + cy * cy <= _edgeMeters * _edgeMeters) return true;
  }
  return false;
}

// ---- Reading the feeds -------------------------------------------------------

/// Warnings about gardens. Graded "severe" by the US service all the same.
const _aboutCrops = {'Freeze Warning', 'Frost Advisory', 'Hard Freeze Warning'};

const _civil = {'Civil Emergency Message', 'Local Area Emergency', '911 Telephone Outage'};

/// The warnings nothing outranks, by the names the US service gives them
/// (api.weather.gov/alerts/types). An authority asks for these when people
/// have to get inside or get out: an accident at a nuclear plant, radiation
/// loose, a chemical cloud, an attack. The service grades some of them no
/// higher than a thunderstorm, so Holdfast decides their grade itself.
///
/// They reach this feed only where the authority sends them through the
/// National Weather Service, which is the United States. The last ones are
/// Canada's words for the same, and Canada's grades: see alert_ready.dart.
const graveAlerts = {
  ...nuclearAlerts,
  'Hazardous Materials Warning',
  'Civil Danger Warning',
  'Shelter In Place Warning',
  'Evacuation Immediate',
  'Chemical hazard',
  'Biological hazard',
  'Explosive hazard',
  'Terrorism',
};

/// Those of them about a nuclear power station. Radiation is among them: that
/// may be the only name what comes out of one is given.
const nuclearAlerts = {
  'Nuclear Power Plant Warning',
  'Radiological Hazard Warning',
  nuclearStation,
  radiologicalHazard,
};

/// What Holdfast calls the two in Canada, which has a code for the second only.
const nuclearStation = 'Nuclear power station alert', radiologicalHazard = 'Radiological hazard';

/// Whether [events] has [name], as the service writes it or as the app does.
bool _isOneOf(Set<String> events, String name) => events.any((e) => e.toLowerCase() == name.toLowerCase());

/// The alerts in an answer of the US service, leaving out what is over.
List<WeatherAlert> parseNws(Map<String, dynamic> body) => [
  for (final feature in body['features'] as List) ?_nws(feature as Map<String, dynamic>),
];

WeatherAlert? _nws(Map<String, dynamic> feature) {
  final p = feature['properties'] as Map<String, dynamic>;
  final event = p['event'] as String?;
  final from = _time(p['onset']) ?? _time(p['effective']);
  // "expires" is when this message goes stale; "ends" is when the weather
  // does, and is missing where nobody can say.
  final until = _time(p['ends']) ?? _time(p['expires']);
  if (event == null || from == null || until == null) return null;
  if (p['urgency'] == 'Past' || p['messageType'] == 'Cancel' || p['response'] == 'AllClear') return null;
  // A drill is not a warning. The feed is asked for actual messages only
  // (weather_service.dart), and this makes sure of it: nuclear plants and
  // emergency offices run exercises, and one must never turn the panel red.
  if (p['status'] case final String status when status != 'Actual') return null;

  final parameters = p['parameters'] is Map ? p['parameters'] as Map : const {};
  String first(String name) => switch (parameters[name]) {
    [final String value, ...] => value,
    _ => '',
  };
  final severity = p['severity'], immediate = p['urgency'] == 'Immediate';
  final warning = RegExp(r'(Warning|Emergency|Immediate)$').hasMatch(event);
  final flood = first('flashFloodDamageThreat');
  final level = switch (null) {
    // Before everything: these are the few that nothing outranks.
    _ when graveAlerts.contains(event) => AlertLevel.act,
    _
        when warning &&
            immediate &&
            (p['response'] == 'Shelter' ||
                p['response'] == 'Evacuate' ||
                severity == 'Extreme' ||
                // The two grades of flash flood that also set phones off.
                flood == 'CONSIDERABLE' ||
                flood == 'CATASTROPHIC') =>
      AlertLevel.act,
    _ when _aboutCrops.contains(event) => AlertLevel.note,
    _ when warning && (severity == 'Severe' || severity == 'Extreme') => AlertLevel.serious,
    _ when event == 'Tornado Watch' => AlertLevel.serious,
    // Not about the weather at all: how the authorities would speak of an
    // attack, a blackout or an electromagnetic pulse. No "warning" in its
    // name, and more grave than most that have it.
    _ when _civil.contains(event) && (severity == 'Severe' || severity == 'Extreme') => AlertLevel.serious,
    _ => AlertLevel.note,
  };

  // "/O.NEW.KTAE.FF.W.0062.…/": the office, the kind and the number stay the
  // same through every update; the message's own id doesn't.
  final code = first('VTEC').split('.');
  return WeatherAlert(
    key: code.length > 5 ? 'nws:${code.sublist(2, 6).join('.')}' : 'nws:$event:${from.millisecondsSinceEpoch}',
    source: AlertSource.nws,
    name: sentenceCase(event.toLowerCase()),
    level: level,
    from: from,
    until: until,
    // A statement without a code has no end but its expiry, and means it.
    openEnded: p['ends'] == null && code.length > 5,
    area: (p['areaDesc'] as String? ?? '').replaceAll(';', ','),
    advice: unwrapped(p['instruction'] as String? ?? ''),
    text: unwrapped(p['description'] as String? ?? ''),
    rings: _rings(feature['geometry']),
  );
}

/// The alerts in an answer of Environment Canada, leaving out what is over.
List<WeatherAlert> parseCanada(Map<String, dynamic> body) => [
  for (final feature in body['features'] as List) ?_canada(feature as Map<String, dynamic>),
];

WeatherAlert? _canada(Map<String, dynamic> feature) {
  final p = feature['properties'] as Map<String, dynamic>;
  final name = p['alert_name_en'] as String?;
  final from = _time(p['validity_datetime']) ?? _time(p['publication_datetime']);
  final ends = _time(p['event_end_datetime']);
  final until = ends != null && from != null && ends.isAfter(from) ? ends : _time(p['expiration_datetime']);
  if (name == null || from == null || until == null || p['status_en'] == 'ended') return null;
  final warning = p['alert_type'] == 'warning';
  return WeatherAlert(
    key: 'canada:${p['alert_code']}:${p['feature_id']}',
    source: AlertSource.canada,
    name: sentenceCase(name),
    // Yellow is the everyday warning here: most of them, all winter.
    level: switch (p['risk_colour_en']) {
      'red' => AlertLevel.act,
      _ when warning && name.contains('tornado') => AlertLevel.act,
      'orange' => AlertLevel.serious,
      _ when warning && name.contains('thunderstorm') => AlertLevel.serious,
      _ when name.contains('tornado') => AlertLevel.serious,
      _ => AlertLevel.note,
    },
    from: from,
    until: until,
    area: p['feature_name_en'] as String? ?? '',
    text: unwrapped((p['alert_text_en'] as String? ?? '').split('Please continue to monitor alerts').first),
    rings: _rings(feature['geometry']),
  );
}

DateTime? _time(Object? value) => value is String ? DateTime.tryParse(value) : null;

/// The outer rings of a shape. Holes are left in: a hole in a warning is a
/// lake or a neighbouring zone, and erring towards warned is the safe side.
List<List<LatLng>> _rings(Object? geometry) {
  if (geometry is! Map) return const [];
  final shapes = switch (geometry['type']) {
    'Polygon' => [geometry['coordinates'] as List],
    'MultiPolygon' => [for (final shape in geometry['coordinates'] as List) shape as List],
    _ => const <List<dynamic>>[],
  };
  return [
    for (final shape in shapes)
      if (shape.isNotEmpty)
        [for (final c in shape.first as List) LatLng(((c as List)[1] as num).toDouble(), (c[0] as num).toDouble())],
  ];
}

/// [raw] without the line breaks of a teleprinter: the US texts are wrapped
/// at 69 letters. Paragraphs and lists keep theirs.
String unwrapped(String raw) => raw
    .replaceAll('\r', '')
    // The bulletin's own address, "FFWTAE", and who sent it: said elsewhere.
    .replaceFirst(RegExp(r'^\s*[A-Z]{3}[A-Z0-9]{3}\s*\n'), '')
    .replaceFirst(
      RegExp(
        r'^\s*The National Weather Service in [^*]{1,80}? has (?:issued|extended|continued) (?:an?|the)\s*\n(?=\s*\*)',
      ),
      '',
    )
    .trim()
    .replaceAllMapped(RegExp(r'([^\n:])\n(?![\n*\-•])'), (m) => '${m[1]} ')
    .replaceAll(RegExp(' {2,}'), ' ');

// ---- In words ----------------------------------------------------------------

/// The hour, with the day when it isn't today: "6:00 AM Thursday".
String clockAndDay(DateTime at, DateTime now, String Function(DateTime) clock) {
  const days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
  final a = at.toLocal(), b = now.toLocal();
  final today = a.year == b.year && a.month == b.month && a.day == b.day;
  return today ? clock(at) : '${clock(at)} ${days[a.weekday - 1]}';
}

/// "until 6:00 AM Thursday", or "from 4:00 PM" before it starts.
String alertHours(WeatherAlert alert, DateTime now, String Function(DateTime) clock) =>
    alert.from.isAfter(now) ? 'from ${clockAndDay(alert.from, now, clock)}' : _untilWhen(alert, now, clock);

String _untilWhen(WeatherAlert alert, DateTime now, String Function(DateTime) clock) =>
    alert.openEnded ? 'until further notice' : 'until ${clockAndDay(alert.until, now, clock)}';

/// The first sentences of [text] that fit in [room] letters. Whole ones
/// only: half an instruction is worse than none.
String firstSentences(String text, {int room = 170}) {
  final paragraph = text.split('\n').firstWhere((l) => l.trim().isNotEmpty, orElse: () => '');
  final out = StringBuffer();
  for (final m in RegExp(r'[^.!?]+(?:[.!?](?!\s|$)[^.!?]*)*[.!?]+(?=\s|$)').allMatches(paragraph)) {
    final sentence = m[0]!.trim();
    if (out.length + 1 + sentence.length > room) break;
    if (out.isNotEmpty) out.write(' ');
    out.write(sentence);
  }
  return out.toString();
}

/// The alert to lead with at [at]: the gravest, then the few that nothing
/// outranks ([graveAlerts]), then the one that starts first. Null when none
/// of [alerts] is grave enough to turn the panel.
///
/// One that starts later, within the six hours the dial covers, counts as
/// well: that is the time to get ready in.
WeatherAlert? leadingAlert(Iterable<WeatherAlert> alerts, DateTime at) {
  WeatherAlert? lead;
  final horizon = at.add(outlookHorizon);
  for (final a in alerts) {
    if (!a.level.turnsPanel || !a.until.isAfter(at) || a.from.isAfter(horizon)) continue;
    if (lead == null) {
      lead = a;
      continue;
    }
    var graver = alertState(a, at).index.compareTo(alertState(lead, at).index);
    // Of two red ones, radiation or an attack comes before a thunderstorm.
    if (graver == 0) graver = _grave(a).compareTo(_grave(lead));
    if (graver > 0 || (graver == 0 && a.from.isBefore(lead.from))) lead = a;
  }
  return lead;
}

/// Whether this is one of [graveAlerts], by the name the app gives it.
int _grave(WeatherAlert alert) => _isOneOf(graveAlerts, alert.name) ? 1 : 0;

/// The alert that says to take shelter or leave at [now], if there is one.
WeatherAlert? shelterNow(Iterable<WeatherAlert> alerts, DateTime now) =>
    leadingAlert(alerts.where((a) => a.level == AlertLevel.act && a.activeAt(now)), now);

/// The panel's colour for [alert] at [at].
OutlookState alertState(WeatherAlert alert, DateTime at) {
  if (!alert.level.turnsPanel || !alert.until.isAfter(at) || alert.from.isAfter(at.add(outlookHorizon))) {
    return OutlookState.clear;
  }
  return alert.level == AlertLevel.act && alert.activeAt(at) ? OutlookState.now : OutlookState.soon;
}

/// Whether [lead] speaks louder than [says]. A hazard somebody reported on
/// this very spot outranks a county-wide warning of the same colour.
bool alertLeads(WeatherAlert? lead, Statement says, DateTime at) =>
    lead != null && alertState(lead, at).index > says.state.index;

/// [says], or what the weather makes of it at [at]. What was going to be
/// said is still mentioned when it was more than "all clear".
Statement withWeather(
  Statement says,
  WeatherAlert? lead,
  DateTime at, {
  required DateTime now,
  required bool here,
  required String Function(DateTime) clock,
}) {
  if (lead == null || !alertLeads(lead, says, at)) return says;
  final where = here ? 'where you are' : 'at this spot';
  final started = lead.activeAt(at);
  final advice = firstSentences(lead.advice.isNotEmpty ? lead.advice : lead.text);
  return Statement(
    started ? '${lead.name} $where' : '${lead.name} from ${clockAndDay(lead.from, now, clock)}',
    [
      if (started) '${sentenceCase(_untilWhen(lead, now, clock))}.',
      if (advice.isNotEmpty) advice else 'Tap for the details.',
      if (says.state != OutlookState.clear) 'Also: ${says.headline}.',
    ].join(' '),
    alertState(lead, at),
  );
}

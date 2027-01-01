/// Canada's emergency alerts: a chemical cloud, radiation, a dam giving way,
/// an order to get inside. Its authorities send them through one system,
/// known to the public as Alert Ready and run by Pelmorex.
///
/// It keeps a public list of the past two days, free and without an account,
/// where each entry leads to the alert itself: a CAP file in the country's own
/// profile, CAP-CP. The list only says which files to get. What people are
/// shown always comes from the file, as Pelmorex asks.
///
/// Four things make it unlike the two weather services:
///
/// - The list is the whole country's, so asking tells nobody where you are.
/// - An alert is over when a later message says so, or it expires. It can
///   outlast the list, so alerts are kept here until then.
/// - Senders grade generously. On one day in 2026 a missing person and a fault
///   in the telephones both came as an extreme and immediate threat. So the
///   grade is worked out from what the alert is about ([alertReadyLevel]).
/// - It carries tests every hour, and Environment Canada's weather, which
///   Holdfast has from Environment Canada itself. Both are left out.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

import '../config.dart';
import '../hazards/hazard_details.dart' show sentenceCase;
import '../net/network_gate.dart';
import '../settings/app_settings.dart';
import 'weather_alert.dart';

// ---- What an alert is about ---------------------------------------------------

/// The events by their codes (CAP-CP Event References 0.4, Public Safety
/// Canada), for the ones that ask something of people at once. Any other goes
/// by the name its sender gives it, and is a line on the panel at most.
const _events = <String, (String, AlertLevel)>{
  // Nothing to look at first: get in, get out, or get up high.
  'radiological': (radiologicalHazard, AlertLevel.act),
  'chemical': ('Chemical hazard', AlertLevel.act),
  'biological': ('Biological hazard', AlertLevel.act),
  'explosive': ('Explosive hazard', AlertLevel.act),
  'explosives': ('Explosive hazard', AlertLevel.act), // as Pelmorex's guide has it
  'terrorism': ('Terrorism', AlertLevel.act),
  'tornado': ('Tornado', AlertLevel.act),
  'tsunami': ('Tsunami', AlertLevel.act),
  'lahar': ('Lahar', AlertLevel.act),
  'pyroclasFlow': ('Pyroclastic flow', AlertLevel.act),
  'pyroclaSurge': ('Pyroclastic surge', AlertLevel.act),

  // Dangerous near by, and the same alert covers those far from it.
  'civilEmerg': ('Civil emergency', AlertLevel.serious),
  'dangerPerson': ('Dangerous person', AlertLevel.serious),
  'animalDang': ('Dangerous animal', AlertLevel.serious),
  'hazmat': ('Hazardous materials', AlertLevel.serious),
  'fallObject': ('Falling object', AlertLevel.serious),
  'fire': ('Fire', AlertLevel.serious),
  'wildFire': ('Wildfire', AlertLevel.serious),
  'forestFire': ('Forest fire', AlertLevel.serious),
  'industryFire': ('Industrial fire', AlertLevel.serious),
  'urbanFire': ('Urban fire', AlertLevel.serious),
  'flood': ('Flood', AlertLevel.serious),
  'flashFlood': ('Flash flood', AlertLevel.serious),
  'overflood': ('Overland flood', AlertLevel.serious),
  'damOverflow': ('Dam overflow', AlertLevel.serious),
  'stormSurge': ('Storm surge', AlertLevel.serious),
  'avalanche': ('Avalanche', AlertLevel.serious),
  'earthquake': ('Earthquake', AlertLevel.serious),
  'landslide': ('Landslide', AlertLevel.serious),
  'lavaFlow': ('Lava flow', AlertLevel.serious),
  'volcano': ('Volcano', AlertLevel.serious),
  'volcanicAsh': ('Volcanic ash cloud', AlertLevel.serious),
  'magnetStorm': ('Magnetic storm', AlertLevel.serious),
  'meteor': ('Meteorite', AlertLevel.serious),
  'hurricane': ('Hurricane', AlertLevel.serious),
  'thunderstorm': ('Thunderstorm', AlertLevel.serious),
  'airQuality': ('Air quality', AlertLevel.serious),
  'drinkingWate': ('Drinking water', AlertLevel.serious),
  '911Service': ('911 service', AlertLevel.serious),

  // To look out for, and no danger to you.
  'amber': ('AMBER alert', AlertLevel.note),
  'silver': ('Silver alert', AlertLevel.note),
  'missingPer': ('Missing person', AlertLevel.note),
  'missingVPer': ('Missing vulnerable person', AlertLevel.note),
};

/// Codes that say next to nothing, where the headline says it better.
const _vague = {'civil', 'civilEmerg', 'other'};

/// There is no code for a nuclear power station. Trouble in one comes as
/// radiation, or as an emergency that says so in its text. Only what is said of
/// a plant or a release counts: a hospital's "nuclear medicine" is closed on
/// some days as well, and "this is not a nuclear emergency" is good news.
final _aboutPlant = RegExp(
  '$_unless(?:nuclear (?:power|generating|plant|station|facility|reactor|emergency|incident|accident)'
  '|(?:centrale|réacteur|urgence|accident|incident|installation) nucléaire)',
  caseSensitive: false,
);
final _aboutRadiation = RegExp(
  '$_unless(?:radioactive (?:material|substance|release|leak|cloud)|radiological (?:emergency|incident|accident|release)'
  '|radiation (?:emergency|leak|release)|(?:matières?|substances?|rejets?|nuage) radioacti|(?:urgence|incident|accident) radiologique)',
  caseSensitive: false,
);
const _unless = r"(?<!\b(?:no|not an?|non|pas d.|pas d.une|aucune?) )";

/// The name for an alert that turns out to be about either, or null.
String? _nuclear(String says) => _aboutPlant.hasMatch(says)
    ? nuclearStation
    : _aboutRadiation.hasMatch(says)
    ? radiologicalHazard
    : null;

/// How much an alert asks of people. [immediate] is Canada's own bar for
/// breaking into broadcasts: immediate, severe and seen or likely. Below it,
/// everything is a note.
AlertLevel alertReadyLevel(String code, {required bool immediate, String response = ''}) {
  final usual = _events[code]?.$2 ?? AlertLevel.note;
  if (!immediate) return AlertLevel.note;
  // Whatever it is about, an order is an order.
  return response == 'Shelter' || response == 'Evacuate' ? AlertLevel.act : usual;
}

// ---- Reading the list and the files --------------------------------------------

/// The files behind the entries of [feed] that could be somebody's alert, the
/// oldest first. A list that can't be read throws: it is not an empty one.
List<Uri> parseAlertReadyList(String feed) {
  final root = XmlDocument.parse(feed).rootElement;
  if (root.name.local != 'feed') throw const FormatException('not a list of alerts');
  final files = <Uri>{};
  for (final entry in root.childElements.where((e) => e.name.local == 'entry')) {
    final marks = {for (final c in _all(entry, 'category')) c.getAttribute('term')};
    // The weather comes from Environment Canada itself. The file says so as
    // well (see below); this saves getting a hundred of them.
    final weather = _all(entry, 'author').any((a) => a.innerText.trim().startsWith(RegExp('Environ[a-z]+ Canada')));
    if (weather || !marks.contains('status=Actual')) continue;
    for (final link in _all(entry, 'link')) {
      final file = _fileAt(link.getAttribute('href') ?? '');
      if (file != null) files.add(file);
    }
  }
  return files.toList().reversed.toList();
}

/// The list names its files without encryption. They are asked for with it,
/// and from Pelmorex only.
Uri? _fileAt(String href) {
  final uri = Uri.tryParse(href);
  if (uri == null || !uri.host.endsWith('.naad-adna.pelmorex.com') || !uri.path.endsWith('.xml')) return null;
  return Uri.https(uri.host, uri.path);
}

/// One message: an alert, more about an earlier one, or its end.
class AlertReadyMessage {
  AlertReadyMessage({required this.id, required this.sent, this.about = const [], this.alerts = const [], this.first});

  final String id;
  final DateTime sent;

  /// The earlier messages this one takes the place of, the first of them first.
  final List<String> about;

  /// Nothing for a test, for the weather, and when it only says that it's over.
  final List<WeatherAlert> alerts;

  /// The message that started it all, once that is known. Kept, as the ones in
  /// between may be long gone by the next update.
  String? first;

  Map<String, Object?> toJson() => {
    'id': id,
    'sent': sent.millisecondsSinceEpoch,
    'about': about,
    'first': first,
    'alerts': [for (final a in alerts) a.toJson()],
  };

  static AlertReadyMessage fromJson(Map<String, dynamic> j) => AlertReadyMessage(
    id: j['id'] as String,
    sent: DateTime.fromMillisecondsSinceEpoch(j['sent'] as int),
    about: [for (final a in j['about'] as List) a as String],
    first: j['first'] as String?,
    alerts: [for (final a in j['alerts'] as List) WeatherAlert.fromJson(a as Map<String, dynamic>)],
  );
}

/// What a CAP file says. Throws when it isn't one.
AlertReadyMessage parseAlertReady(String file) {
  final root = XmlDocument.parse(file).rootElement;
  final id = _text(root, 'identifier'), sent = DateTime.tryParse(_text(root, 'sent'));
  if (root.name.local != 'alert' || id.isEmpty || sent == null) throw const FormatException('not an alert');
  // "sender,identifier,sent", with a space between them.
  final about = [
    for (final reference in _text(root, 'references').split(RegExp(r'\s+')))
      if (reference.split(',') case [_, final earlier, final at]) (id: earlier, at: DateTime.tryParse(at) ?? sent),
  ]..sort((a, b) => a.at.compareTo(b.at));
  final type = _text(root, 'msgType');
  final over =
      _text(root, 'status') != 'Actual' ||
      !(type == 'Alert' || type == 'Update') ||
      _all(root, 'code').any((c) => c.innerText.trim().startsWith('layer:EC-MSC-SMC'));
  final infos = _all(root, 'info').toList();
  Iterable<XmlElement> inLanguage(String language) =>
      infos.where((i) => _text(i, 'language').toLowerCase().startsWith(language));
  // The same twice, once in each language. Some come in French only.
  final read = inLanguage('en').isNotEmpty ? inLanguage('en') : infos;
  return AlertReadyMessage(
    id: id,
    sent: sent,
    about: [for (final a in about) a.id],
    alerts: over ? const [] : [for (final info in read) ?_alert(info, id, sent)],
  );
}

WeatherAlert? _alert(XmlElement info, String id, DateTime sent) {
  var code = '';
  for (final c in _all(info, 'eventCode')) {
    if (_text(c, 'valueName').startsWith('profile:CAP-CP:Event')) code = _text(c, 'value');
  }
  final urgency = _text(info, 'urgency'), response = _text(info, 'responseType');
  // Tests meant for the public are sent as actual alerts, with a code of
  // their own.
  if (code == 'testMessage' || urgency == 'Past' || response == 'AllClear') return null;
  final from = DateTime.tryParse(_text(info, 'onset')) ?? DateTime.tryParse(_text(info, 'effective')) ?? sent;
  final until = DateTime.tryParse(_text(info, 'expires'));
  final areas = _all(info, 'area').toList();
  final rings = [
    for (final area in areas) ...[
      for (final p in _all(area, 'polygon')) ?_ring(p.innerText),
      for (final c in _all(area, 'circle')) ?_round(c.innerText),
    ],
  ];
  // Without an outline there is no telling whom it is for, and on
  // everybody's map it would be wrong for nearly all of them.
  if (until == null || rings.isEmpty) return null;

  final headline = _text(info, 'headline').replaceFirst(RegExp(r'\.$'), '');
  final text = unwrapped(_text(info, 'description'));
  final immediate =
      urgency == 'Immediate' &&
      const {'Severe', 'Extreme'}.contains(_text(info, 'severity')) &&
      const {'Observed', 'Likely'}.contains(_text(info, 'certainty'));
  final nuclear = _vague.contains(code) || code == 'hazmat' ? _nuclear('$headline. $text') : null;
  final name = switch (null) {
    _ when nuclear != null => nuclear,
    // "Landline phone disruption" says more than "Civil emergency".
    _ when _vague.contains(code) && headline.isNotEmpty && headline.length <= 48 => headline,
    _ => _events[code]?.$1 ?? sentenceCase(_text(info, 'event').toLowerCase()),
  };
  return WeatherAlert(
    // Until it is known which one it goes on from: [AlertReady] sees to that.
    key: 'alertReady:$id',
    source: AlertSource.alertReady,
    name: name.isEmpty ? 'Emergency alert' : name,
    // Without a code of its own, what is known is that something is wrong.
    level: alertReadyLevel(nuclear == null ? code : 'civilEmerg', immediate: immediate, response: response),
    from: from,
    until: until,
    area: areas.map((a) => _text(a, 'areaDesc')).where((a) => a.isNotEmpty).join(', '),
    advice: unwrapped(_text(info, 'instruction')),
    text: [
      if (headline.isNotEmpty && headline != name && !text.startsWith(headline)) '$headline.',
      if (text.isNotEmpty) text,
    ].join('\n\n'),
    rings: rings,
  );
}

Iterable<XmlElement> _all(XmlElement of, String name) => of.childElements.where((e) => e.name.local == name);

String _text(XmlElement of, String name) => _all(of, name).firstOrNull?.innerText.trim() ?? '';

LatLng? _point(String pair) {
  if (pair.split(',') case [final a, final b]) {
    final lat = double.tryParse(a), lon = double.tryParse(b);
    if (lat != null && lon != null && lat.abs() <= 90 && lon.abs() <= 180) return LatLng(lat, lon);
  }
  return null;
}

List<LatLng>? _ring(String pairs) {
  final ring = [for (final pair in pairs.trim().split(RegExp(r'\s+'))) ?_point(pair)];
  return ring.length < 3 ? null : ring;
}

/// "45.42,-75.70 12.5": a middle, and how far from it in kilometres.
List<LatLng>? _round(String circle) {
  if (circle.trim().split(RegExp(r'\s+')) case [final middle, final km]) {
    final at = _point(middle), reach = double.tryParse(km);
    if (at == null || reach == null || reach < 0) return null;
    // A spot is still somewhere: whoever is within a kilometre is meant.
    final meters = math.max(reach, 1.0) * 1000;
    return [for (var i = 0; i < 48; i++) const Distance().offset(at, meters, i * 7.5)];
  }
  return null;
}

// ---- Asking --------------------------------------------------------------------

/// Gets the list and the files. There are two sites, one to stand in for the
/// other.
class AlertReadyService {
  AlertReadyService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// The files to read, or null when the list couldn't be had.
  Future<List<Uri>?> list() async {
    for (final site in const ['rss1', 'rss2']) {
      try {
        final body = await _get(Uri.https('$site.naad-adna.pelmorex.com', '/'));
        // Close to a megabyte once unpacked: not between two frames.
        if (body != null) return await compute(parseAlertReadyList, body);
      } catch (_) {
        // The other one, then.
      }
    }
    return null;
  }

  /// What [file] says. Null when it couldn't be had; [unreadable] when it could
  /// and makes no sense, which asking again won't change.
  Future<AlertReadyMessage?> message(Uri file) async {
    for (final host in {file.host, file.host.replaceFirst('capcp1', 'capcp2')}) {
      try {
        final body = await _get(file.replace(host: host));
        if (body == null) continue;
        try {
          return parseAlertReady(body);
        } catch (_) {
          return unreadable;
        }
      } catch (_) {
        // The other one, then.
      }
    }
    return null;
  }

  /// Where a browser gets [url]: these sites answer no web page, so the map
  /// server passes them on.
  static Uri relayed(Uri url) =>
      Uri.parse('${Config.serverUrl}/v1/alert-ready/${url.host.split('.').first}${url.path}');

  static final unreadable = AlertReadyMessage(id: '', sent: DateTime.fromMillisecondsSinceEpoch(0));

  Future<String?> _get(Uri url) async {
    final response = await _client
        .get(kIsWeb ? relayed(url) : url, headers: kIsWeb ? null : const {'User-Agent': 'Holdfast'})
        .timeout(const Duration(seconds: 15));
    return response.statusCode == 200 ? utf8.decode(response.bodyBytes, allowMalformed: true) : null;
  }
}

/// The alerts in force across Canada. Asked for every five minutes while the
/// app is open on somewhere in or near Canada, never in offline mode, and
/// kept between launches.
class AlertReady extends ChangeNotifier {
  AlertReady({
    required this._prefs,
    required this.settings,
    required this.gate,
    AlertReadyService? service,
    DateTime Function()? clock,
  }) : _service = service ?? AlertReadyService(client: GatedClient(gate)),
       _clock = clock ?? DateTime.now {
    try {
      if (_prefs.getString(_key) case final saved?) {
        final json = jsonDecode(saved) as Map<String, dynamic>;
        for (final MapEntry(:key, :value) in (json['read'] as Map<String, dynamic>).entries) {
          _read[key] = AlertReadyMessage.fromJson(value as Map<String, dynamic>);
        }
        if (json['checked'] case final int at) checkedAt = DateTime.fromMillisecondsSinceEpoch(at);
        _sort();
      }
    } catch (_) {
      _read.clear(); // Unreadable: the next answer replaces it.
      checkedAt = null;
    }
  }

  static const _key = 'alertReady';
  static const _fresh = Duration(minutes: 5), _retry = Duration(minutes: 1);

  /// How far back the list goes.
  static const _listed = Duration(hours: 48);

  final SharedPreferences _prefs;
  final AppSettings settings;
  final NetworkGate gate;
  final AlertReadyService _service;
  final DateTime Function() _clock;

  /// Every message that still matters, by its file.
  final _read = <String, AlertReadyMessage>{};
  List<WeatherAlert> _alerts = const [];
  DateTime? _tried;
  bool _busy = false, _disposed = false;

  /// When the whole list was last read, with everything in it.
  DateTime? checkedAt;

  /// What holds at [place] now or later.
  List<WeatherAlert> at(LatLng place) {
    final now = _clock();
    return [
      for (final alert in _alerts)
        if (alert.until.isAfter(now) && alert.covers(place)) alert,
    ];
  }

  /// Asks again if what is known is old. Cheap to call as often as you like.
  Future<void> want() async {
    final now = _clock();
    bool within(DateTime? at, Duration time) => at != null && now.difference(at) < time;
    if (!settings.weatherAlerts && !settings.nuclearAlerts || !gate.online) return;
    if (_busy || within(_tried, _retry) || within(checkedAt, _fresh)) return;
    _tried = now;
    _busy = true;
    try {
      await _ask(now);
    } finally {
      _busy = false;
    }
  }

  Future<void> _ask(DateTime now) async {
    final files = await _service.list();
    if (files == null || _disposed) return;

    final before = checkedAt;
    final listed = {for (final f in files) f.path};
    // Closed for longer than the list goes back: an end to one of these may
    // have come and gone unseen.
    final missedSome = before == null || now.difference(before) > _listed;
    // What was replaced or called off goes along with the message that did so.
    // Left behind, it would be back as soon as that one leaves the list.
    final replaced = {for (final m in _read.values) ...m.about};
    _read.removeWhere(
      (file, m) =>
          !listed.contains(file) &&
          (missedSome || replaced.contains(m.id) || m.alerts.every((a) => !a.until.isAfter(now))),
    );

    // A few at a time. On most days there are only a handful.
    final todo = [
      for (final f in files)
        if (!_read.containsKey(f.path)) f,
    ];
    var complete = true;
    for (var i = 0; i < todo.length; i += 4) {
      final some = todo.sublist(i, math.min(i + 4, todo.length));
      final found = await Future.wait(some.map(_service.message));
      if (_disposed) return;
      for (final (n, message) in found.indexed) {
        if (message == null) {
          complete = false; // and it is asked for again in a minute
        } else {
          _read[some[n].path] = message;
        }
      }
    }
    _sort();
    // One that couldn't be read may be the one that matters. Then this was no
    // full check, and nobody is told "none".
    if (complete) checkedAt = now;
    unawaited(
      _prefs.setString(
        _key,
        jsonEncode({
          'checked': checkedAt?.millisecondsSinceEpoch,
          'read': {for (final MapEntry(:key, :value) in _read.entries) key: value.toJson()},
        }),
      ),
    );
    notifyListeners();
  }

  /// Works out which messages stand. One that an update took the place of, or
  /// that was called off, doesn't; and an update goes by the name of the first,
  /// so that nobody is told of one alert twice.
  void _sort() {
    final messages = _read.values.toList()..sort((a, b) => a.sent.compareTo(b.sent));
    final byId = {for (final m in messages) m.id: m}, replaced = <String>{};
    for (final m in messages) {
      m.first ??= m.about.map((id) => byId[id]?.first).nonNulls.firstOrNull ?? m.about.firstOrNull ?? m.id;
      replaced.addAll(m.about);
    }
    _alerts = [
      for (final m in messages)
        if (!replaced.contains(m.id))
          // One message can hold several, each for its own area.
          for (final (i, a) in m.alerts.indexed) a.named('alertReady:${m.first}${i == 0 ? '' : '#$i'}'),
    ];
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

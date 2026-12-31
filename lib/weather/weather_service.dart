import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../net/network_gate.dart';
import '../settings/app_settings.dart';
import 'alert_ready.dart';
import 'solar_service.dart';
import 'weather_alert.dart';

/// Asks the two services about one place: free, with no account and no key.
///
/// The place is rounded to a hundredth of a degree, about a kilometre,
/// before it is sent. Coarser would be more private, but a storm warning is
/// a narrow shape, and the wrong side of its edge is the wrong answer.
class WeatherService {
  WeatherService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static LatLng rounded(LatLng p) => LatLng((p.latitude * 100).round() / 100, (p.longitude * 100).round() / 100);

  /// Rough boxes around where each service issues alerts (south, west,
  /// north, east), so that neither hears from the rest of the world. Along
  /// the border both are asked.
  static const _boxes = {
    AlertSource.canada: [(41.6, -141.1, 84.0, -52.5)],
    AlertSource.nws: [
      (24.3, -125.0, 49.5, -66.8), // the 48 states
      (51.0, -180.0, 71.6, -129.9), (51.0, 172.0, 54.0, 180.0), // Alaska
      (18.8, -160.6, 22.4, -154.7), // Hawaii
      (17.6, -67.4, 18.6, -64.5), // Puerto Rico and the US Virgin Islands
      (13.1, 144.5, 20.7, 146.2), // Guam and the Northern Marianas
      (-14.7, -171.2, -11.0, -168.1), // American Samoa
    ],
  };

  /// Who issues alerts for [p]. Empty where neither does.
  static Set<AlertSource> sourcesFor(LatLng p) => {
    for (final MapEntry(key: source, value: boxes) in _boxes.entries)
      if (boxes.any((b) => p.latitude >= b.$1 && p.longitude >= b.$2 && p.latitude <= b.$3 && p.longitude <= b.$4))
        source,
  };

  /// Whether [p] is in Canada, or near enough for its alerts to matter.
  static bool nearCanada(LatLng p) => sourcesFor(p).contains(AlertSource.canada);

  /// Of those, who passes on warnings about nuclear power stations.
  static Set<AlertSource> stationSourcesFor(LatLng p) => sourcesFor(p).intersection(const {AlertSource.nws});

  /// The alerts at [place], or null when that couldn't be found out: never
  /// an empty list, which would read as "no alerts".
  Future<List<WeatherAlert>?> fetch(AlertSource source, LatLng place) async {
    final at = rounded(place);
    final lat = at.latitude.toStringAsFixed(2), lon = at.longitude.toStringAsFixed(2);
    String off(double v, double by) => (v + by).toStringAsFixed(2);
    final url = switch (source) {
      // The sun and Canada's emergencies have their own: solar_service.dart and
      // alert_ready.dart.
      AlertSource.swpc || AlertSource.alertReady => throw ArgumentError.value(source),
      AlertSource.nws => Uri.https('api.weather.gov', '/alerts/active', {'status': 'actual', 'point': '$lat,$lon'}),
      AlertSource.canada => Uri.https('api.weather.gc.ca', '/collections/weather-alerts/items', {
        'f': 'json',
        'limit': '100',
        'bbox': [
          off(at.longitude, -0.02),
          off(at.latitude, -0.02),
          off(at.longitude, 0.02),
          off(at.latitude, 0.02),
        ].join(','),
      }),
    };
    try {
      final response = await _client
          // The US service turns away callers who don't say what they are.
          .get(url, headers: kIsWeb ? null : const {'User-Agent': 'Holdfast'})
          .timeout(const Duration(seconds: 12));
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is! Map<String, dynamic>) return null;
      // Inside the rough box, but over the border or out at sea.
      if (response.statusCode == 400 && source == AlertSource.nws && '${body['detail']}'.contains('out of bounds')) {
        return const [];
      }
      if (response.statusCode != 200) return null;
      return source == AlertSource.nws ? parseNws(body) : parseCanada(body);
    } catch (_) {
      return null;
    }
  }
}

/// One service's last answer.
class _Answer {
  const _Answer(this.place, this.at, this.alerts);
  final LatLng place;
  final DateTime at;
  final List<WeatherAlert> alerts;
}

/// What is known about the alerts at a place.
enum AlertCheck {
  /// Neither service covers it.
  outside,

  /// Covered, and not asked yet, or not lately enough to go by.
  unknown,

  known,
}

/// The weather alerts where the panel is looking. Asked for every five
/// minutes while the app is open, never in offline mode, and kept between
/// launches: a warning that runs until morning still does without a signal.
class WeatherAlerts extends ChangeNotifier {
  WeatherAlerts({
    required this._prefs,
    required this.settings,
    required this.gate,
    this.solar,
    this.alertReady,
    WeatherService? service,
    DateTime Function()? clock,
  }) : _service = service ?? WeatherService(client: GatedClient(gate)),
       _clock = clock ?? DateTime.now {
    solar?.addListener(notifyListeners);
    alertReady?.addListener(notifyListeners);
    try {
      if (_prefs.getString(_key) case final saved?) {
        for (final MapEntry(:key, :value) in (jsonDecode(saved) as Map<String, dynamic>).entries) {
          _answers[AlertSource.values.byName(key)] = _Answer(
            LatLng((value['lat'] as num).toDouble(), (value['lon'] as num).toDouble()),
            DateTime.fromMillisecondsSinceEpoch(value['at'] as int),
            [for (final a in value['alerts'] as List) WeatherAlert.fromJson(a as Map<String, dynamic>)],
          );
        }
      }
      for (final MapEntry(:key, :value) in (jsonDecode(_prefs.getString(_toldKey) ?? '{}') as Map).entries) {
        _told[key as String] = DateTime.fromMillisecondsSinceEpoch(value as int);
      }
    } catch (_) {
      // Unreadable: the next answer replaces it.
      _answers.clear();
    }
  }

  static const _key = 'weatherAlerts', _toldKey = 'weatherAlertsTold';
  static const _fresh = Duration(minutes: 5);
  static const _retry = Duration(minutes: 1);

  /// How far an answer reaches from the place it was asked for, and how far
  /// you can go before asking again.
  static const _reachMeters = 5000.0, _askAgainMeters = 2000.0;

  final SharedPreferences _prefs;
  final AppSettings settings;
  final NetworkGate gate;

  /// The storms from the sun, told of along with those from the sky.
  final SolarStorms? solar;

  /// Canada's emergencies, told of along with the weather.
  final AlertReady? alertReady;
  final WeatherService _service;
  final DateTime Function() _clock;

  final _answers = <AlertSource, _Answer>{};
  final _tried = <AlertSource, ({LatLng at, DateTime when})>{};
  final _told = <String, DateTime>{};
  Timer? _settle;
  LatLng? _wanted;
  bool _busy = false, _disposed = false;

  static double _apart(LatLng a, LatLng b) => const Distance().distance(a, b);

  Iterable<_Answer> _answersFor(LatLng place) => [
    for (final source in WeatherService.sourcesFor(place))
      if (_answers[source] case final a? when _apart(a.place, place) <= _reachMeters) a,
  ];

  /// Everything official that holds at [place] now or later, gravest first.
  List<WeatherAlert> at(LatLng place) =>
      [...nuclearAt(place), ...weatherAt(place), ...emergenciesAt(place), ...?solar?.at(place)]..sort(_gravestFirst);

  /// The part of it about the weather.
  List<WeatherAlert> weatherAt(LatLng place) =>
      settings.weatherAlerts ? [..._heldAt(place).where((a) => !a.nuclear)] : const [];

  /// The part of it about nuclear power stations.
  List<WeatherAlert> nuclearAt(LatLng place) => settings.nuclearAlerts
      ? ([..._heldAt(place), ...?alertReady?.at(place)].where((a) => a.nuclear).toList()..sort(_gravestFirst))
      : const [];

  /// Canada's emergencies that are neither. They go with the weather's switch,
  /// as the American ones do.
  List<WeatherAlert> emergenciesAt(LatLng place) => settings.weatherAlerts
      ? ([...?alertReady?.at(place)]
          ..removeWhere((a) => !a.emergency)
          ..sort(_gravestFirst))
      : const [];

  List<WeatherAlert> _heldAt(LatLng place) {
    final now = _clock();
    // Two forecast offices, or two updates, can say the same thing.
    final seen = <String>{};
    return [
        for (final answer in _answersFor(place))
          for (final alert in answer.alerts)
            if (alert.until.isAfter(now) && alert.covers(place)) alert,
      ]
      ..sort(_gravestFirst)
      ..retainWhere((a) => seen.add('${a.name}|${a.from}|${a.until}'));
  }

  static int _gravestFirst(WeatherAlert a, WeatherAlert b) {
    final byLevel = b.level.index.compareTo(a.level.index);
    return byLevel != 0 ? byLevel : a.from.compareTo(b.from);
  }

  /// Whether the weather alerts at [place] are known, and since when. With two
  /// services to ask, both have to have answered.
  ///
  /// With [nuclear], the same about nuclear power stations: the American
  /// weather service passes on its country's, and Alert Ready has Canada's.
  ({AlertCheck check, DateTime? at}) checkedAt(LatLng place, {bool nuclear = false}) {
    final sources = nuclear ? WeatherService.stationSourcesFor(place) : WeatherService.sourcesFor(place);
    return _known([
      for (final source in sources)
        switch (_answers[source]) {
          final a? when _apart(a.place, place) <= _reachMeters => a.at,
          _ => null,
        },
      if (nuclear && alertReady != null && WeatherService.nearCanada(place)) alertReady!.checkedAt,
    ]);
  }

  /// The same about Canada's emergencies. On its own, so that a list that
  /// can't be had says nothing about the weather.
  ({AlertCheck check, DateTime? at}) emergenciesCheckedAt(LatLng place) =>
      _known([if (alertReady != null && WeatherService.nearCanada(place)) alertReady!.checkedAt]);

  /// From when each of those asked last answered; null for never.
  ({AlertCheck check, DateTime? at}) _known(List<DateTime?> answers) {
    if (answers.isEmpty) return (check: AlertCheck.outside, at: null);
    if (answers.contains(null)) return (check: AlertCheck.unknown, at: null);
    final oldest = answers.nonNulls.reduce((a, b) => a.isBefore(b) ? a : b);
    final recent = _clock().difference(oldest) < const Duration(minutes: 30);
    return (check: recent ? AlertCheck.known : AlertCheck.unknown, at: oldest);
  }

  /// Says the panel is looking at [place]. Waits for the map to come to
  /// rest, then asks if what is known is old or about somewhere else.
  void want(LatLng place) {
    unawaited(solar?.want());
    if (WeatherService.nearCanada(place)) unawaited(alertReady?.want());
    if (_busy || _due(place).isEmpty) return;
    // On the road every call is about a new place. Restarting the wait each
    // time would mean never asking.
    final wanted = _wanted;
    _wanted = place;
    if (_settle?.isActive ?? false) {
      if (wanted != null && _apart(wanted, place) < _askAgainMeters) return;
      _settle!.cancel();
    }
    _settle = Timer(const Duration(milliseconds: 1500), _fetch);
  }

  Set<AlertSource> _due(LatLng place) {
    if (!settings.weatherAlerts && !settings.nuclearAlerts || !gate.online) return const {};
    final now = _clock();
    bool due(AlertSource source) {
      if (_tried[source] case final tried? when now.difference(tried.when) < _retry) {
        // Never more than once a minute, except for somewhere else entirely.
        if (_apart(tried.at, place) < _reachMeters) return false;
      }
      final answer = _answers[source];
      return answer == null || now.difference(answer.at) >= _fresh || _apart(answer.place, place) > _askAgainMeters;
    }

    return {
      // With the weather switched off, only whoever knows about the plants.
      for (final source
          in settings.weatherAlerts ? WeatherService.sourcesFor(place) : WeatherService.stationSourcesFor(place))
        if (due(source)) source,
    };
  }

  Future<void> _fetch() async {
    final place = _wanted;
    if (_busy || _disposed || place == null) return;
    final due = _due(place);
    if (due.isEmpty) return;
    _busy = true;
    for (final source in due) {
      _tried[source] = (at: place, when: _clock());
    }
    final found = await Future.wait([for (final source in due) _service.fetch(source, place)]);
    _busy = false;
    if (_disposed) return;
    var changed = false;
    for (final (i, source) in due.indexed) {
      // A service that didn't answer keeps its last word, and its age.
      if (found[i] case final alerts?) {
        _answers[source] = _Answer(place, _clock(), alerts);
        changed = true;
      }
    }
    if (!changed) return;
    unawaited(
      _prefs.setString(
        _key,
        jsonEncode({
          for (final MapEntry(key: source, value: a) in _answers.entries)
            source.name: {
              // As it was sent: no closer to where you were than that.
              'lat': WeatherService.rounded(a.place).latitude,
              'lon': WeatherService.rounded(a.place).longitude,
              'at': a.at.millisecondsSinceEpoch,
              'alerts': [for (final alert in a.alerts) alert.toJson()],
            },
        }),
      ),
    );
    notifyListeners();
  }

  /// The gravest alert at [place] nobody has been told about yet, which now
  /// counts as told. Updates of one alert are one alert; the same one that
  /// got graver is another.
  WeatherAlert? takeNews(LatLng place) {
    final now = _clock();
    final news = [
      for (final alert in at(place))
        if (alert.level.turnsPanel &&
            !alert.from.isAfter(now.add(const Duration(hours: 6))) &&
            !_told.containsKey('${alert.key}/${alert.level.name}'))
          alert,
    ];
    if (news.isEmpty) return null;
    _told.removeWhere((_, until) => until.isBefore(now.subtract(const Duration(days: 1))));
    for (final alert in news) {
      _told['${alert.key}/${alert.level.name}'] = alert.until;
    }
    unawaited(
      _prefs.setString(_toldKey, jsonEncode({for (final e in _told.entries) e.key: e.value.millisecondsSinceEpoch})),
    );
    return news.first;
  }

  @override
  void dispose() {
    _disposed = true;
    solar?.removeListener(notifyListeners);
    alertReady?.removeListener(notifyListeners);
    _settle?.cancel();
    super.dispose();
  }
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../net/network_gate.dart';
import '../settings/app_settings.dart';
import 'solar_storm.dart';
import 'weather_alert.dart';

/// Asks NOAA about the sun. The question says nothing about where you are:
/// the answer is the same for the whole planet, and the app works out what
/// it means here.
class SolarService {
  SolarService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// The forecast, or null when it couldn't be had: never a quiet one.
  Future<SolarForecast?> fetch() async {
    final forecast = SolarForecast.parse(await _read('noaa-scales.json'));
    // The messages are thirty times the size, and only a storm needs them.
    if (forecast == null || !forecast.stormy) return forecast;
    return forecast.withMessages(await _read('alerts.json'));
  }

  Future<Object?> _read(String product) async {
    try {
      final response = await _client
          .get(
            Uri.https('services.swpc.noaa.gov', '/products/$product'),
            headers: kIsWeb ? null : const {'User-Agent': 'Holdfast'},
          )
          .timeout(const Duration(seconds: 12));
      return response.statusCode == 200 ? jsonDecode(utf8.decode(response.bodyBytes)) as Object? : null;
    } catch (_) {
      return null;
    }
  }
}

/// The state of the sun, asked for every ten minutes while the app is open
/// and never in offline mode. It is kept between launches: of all hazards
/// this is the one that can take the network with it, and the forecast
/// reaches three days ahead.
class SolarStorms extends ChangeNotifier {
  SolarStorms({
    required this._prefs,
    required this.settings,
    required this.gate,
    SolarService? service,
    DateTime Function()? clock,
  }) : _service = service ?? SolarService(client: GatedClient(gate)),
       _clock = clock ?? DateTime.now {
    try {
      if (_prefs.getString(_key) case final saved?) {
        final json = jsonDecode(saved) as Map<String, dynamic>;
        _forecast = SolarForecast.fromJson(json);
        checkedAt = DateTime.fromMillisecondsSinceEpoch(json['checked'] as int);
      }
    } catch (_) {
      _forecast = null; // Unreadable: the next answer replaces it.
    }
  }

  static const _key = 'solarStorms';
  static const _fresh = Duration(minutes: 10), _retry = Duration(minutes: 1);

  final SharedPreferences _prefs;
  final AppSettings settings;
  final NetworkGate gate;
  final SolarService _service;
  final DateTime Function() _clock;

  SolarForecast? _forecast;
  DateTime? _tried;
  bool _disposed = false;

  /// When NOAA last answered.
  DateTime? checkedAt;

  /// The last forecast, for as long as it says anything about today.
  SolarForecast? get forecast {
    final forecast = _forecast;
    if (forecast == null) return null;
    final end = forecast.days.isEmpty ? forecast.at : forecast.days.last.day;
    return _clock().isBefore(end.add(const Duration(days: 1))) ? forecast : null;
  }

  /// The storms that reach [place], now or later.
  List<WeatherAlert> at(LatLng place) => switch (forecast) {
    final forecast? when settings.solarAlerts => solarAlerts(forecast, place, _clock()),
    _ => const [],
  };

  /// Asks again if what is known is old. Cheap to call as often as you like.
  Future<void> want() async {
    final now = _clock();
    bool within(DateTime? at, Duration time) => at != null && now.difference(at) < time;
    if (!settings.solarAlerts || !gate.online || within(_tried, _retry) || within(checkedAt, _fresh)) return;
    _tried = now;
    final found = await _service.fetch();
    if (found == null || _disposed) return;
    _forecast = found;
    checkedAt = now;
    unawaited(_prefs.setString(_key, jsonEncode({...found.toJson(), 'checked': now.millisecondsSinceEpoch})));
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

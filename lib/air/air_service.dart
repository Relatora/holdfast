import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../net/network_gate.dart';
import '../settings/app_settings.dart';
import 'air_quality.dart';

/// Air quality for the next day at a place, from Open-Meteo: free, with no
/// account and no key. Its figures come from the Copernicus Atmosphere
/// Monitoring Service (CAMS).
///
/// The place is rounded to a tenth of a degree, about 11 kilometres, before
/// it is sent: the model is no finer than that, so nothing is lost, and
/// nobody learns which street you are on.
class AirService {
  AirService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const attribution = 'Air quality by Open-Meteo.com (CC BY 4.0), from CAMS data';

  static LatLng rounded(LatLng p) => LatLng((p.latitude * 10).round() / 10, (p.longitude * 10).round() / 10);

  /// Null when offline or on any error: the panel then says nothing about
  /// the air rather than something wrong.
  Future<AirForecast?> fetch(LatLng place) async {
    final at = rounded(place);
    final url = Uri.https('air-quality-api.open-meteo.com', '/v1/air-quality', {
      'latitude': at.latitude.toStringAsFixed(1),
      'longitude': at.longitude.toStringAsFixed(1),
      'hourly': ['us_aqi', for (final p in Pollutant.values) p.key].join(','),
      'forecast_hours': '25',
      'timeformat': 'unixtime',
      'timezone': 'GMT',
    });
    try {
      final response = await _client.get(url).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      final hourly = (jsonDecode(response.body) as Map)['hourly'];
      if (hourly is! Map) return null;
      final times = hourly['time'], indexes = hourly['us_aqi'];
      if (times is! List || indexes is! List) return null;
      double? amount(Pollutant p, int i) => switch (hourly[p.key]) {
        final List list when i < list.length => (list[i] as num?)?.toDouble(),
        _ => null,
      };
      final hours = [
        for (var i = 0; i < times.length && i < indexes.length; i++)
          // The model leaves hours it doesn't know empty.
          if ((times[i], indexes[i]) case (final int time, final num index))
            AirHour(
              at: DateTime.fromMillisecondsSinceEpoch(time * 1000),
              index: index.round(),
              amounts: {for (final p in Pollutant.values) p: ?amount(p, i)},
            ),
      ];
      return hours.isEmpty ? null : AirForecast(place: at, fetchedAt: DateTime.now(), hours: hours);
    } catch (_) {
      return null;
    }
  }
}

/// The air where the panel is looking. Fetched at most once an hour for a
/// place, never in offline mode, and kept between launches.
class AirQuality extends ChangeNotifier {
  AirQuality({
    required this._prefs,
    required this.settings,
    required this.gate,
    AirService? service,
    DateTime Function()? clock,
  }) : _service = service ?? AirService(client: GatedClient(gate)),
       _clock = clock ?? DateTime.now {
    try {
      final saved = _prefs.getString(_key);
      if (saved != null) _forecast = AirForecast.fromJson(jsonDecode(saved));
    } on FormatException {
      // Unreadable: the next fetch replaces it.
    }
  }

  static const _key = 'airForecast';
  static const _fresh = Duration(hours: 1);
  static const _retry = Duration(minutes: 5);

  final SharedPreferences _prefs;
  final AppSettings settings;
  final NetworkGate gate;
  final AirService _service;
  final DateTime Function() _clock;

  AirForecast? _forecast;
  Timer? _settle;
  LatLng? _failedAt;
  DateTime? _failedWhen;
  bool _busy = false;

  /// What is known about the air at [place], however it got here.
  AirForecast? forecastFor(LatLng place) {
    final f = _forecast;
    return settings.fetchAir && f != null && f.covers(place) && f.at(_clock()) != null ? f : null;
  }

  /// Says the panel is looking at [place]. Waits for the map to come to
  /// rest, then fetches if what is known is old or about somewhere else.
  void want(LatLng place) {
    if (_busy || !_needed(place)) return;
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 1500), () => _fetch(place));
  }

  bool _needed(LatLng place) {
    if (!settings.fetchAir || !gate.online) return false;
    final now = _clock();
    final f = _forecast;
    if (f != null && f.covers(place) && now.difference(f.fetchedAt) < _fresh) return false;
    final failed = _failedWhen;
    return failed == null || now.difference(failed) > _retry || AirService.rounded(place) != _failedAt;
  }

  Future<void> _fetch(LatLng place) async {
    if (_busy || !_needed(place)) return;
    _busy = true;
    final found = await _service.fetch(place);
    _busy = false;
    if (found == null) {
      _failedAt = AirService.rounded(place);
      _failedWhen = _clock();
      return;
    }
    _failedWhen = null;
    _forecast = found;
    unawaited(_prefs.setString(_key, jsonEncode(found.toJson())));
    notifyListeners();
  }

  @override
  void dispose() {
    _settle?.cancel();
    super.dispose();
  }
}

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../net/network_gate.dart';
import 'hazard_details.dart';

/// Current wind at a point, from Open-Meteo (https://open-meteo.com): free,
/// no account, CC BY 4.0 data. Only the hazard's coordinates are sent.
///
/// Returns null when offline or on any error: wind is optional, and the
/// reporter can always enter it by hand.
/// A place as it is sent: a tenth of a degree, about 11 km.
///
/// The weather model is no finer than that, so nothing is lost, and nobody
/// learns which street a hazard, or the person reporting it, is on.
String _rounded(double degrees) => ((degrees / 0.1).round() * 0.1).toStringAsFixed(1);

class WindService {
  WindService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const attribution = 'Weather data by Open-Meteo.com (CC BY 4.0)';

  /// The forecast wind at [time], for a planned release: the plume should
  /// follow the wind *then*, not now. Open-Meteo forecasts 16 days ahead
  /// by the hour (UTC here); the hour nearest [time] is used. Null when the
  /// time is outside the forecast, offline, or on any error.
  Future<Wind?> forecastAt(double latitude, double longitude, DateTime time) async {
    final url = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': _rounded(latitude),
      'longitude': _rounded(longitude),
      'hourly': 'wind_speed_10m,wind_direction_10m',
      'wind_speed_unit': 'kmh',
      'timezone': 'GMT',
      'forecast_days': '16',
    });
    try {
      final response = await _client.get(url).timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return null;
      final hourly = (jsonDecode(response.body) as Map)['hourly'];
      if (hourly is! Map) return null;
      final times = hourly['time'], speeds = hourly['wind_speed_10m'], froms = hourly['wind_direction_10m'];
      if (times is! List || speeds is! List || froms is! List) return null;
      final target = time.toUtc();
      int? best;
      Duration? bestGap;
      for (var i = 0; i < times.length && i < speeds.length && i < froms.length; i++) {
        // Open-Meteo writes "2026-11-25T15:00" with no zone; it is GMT here.
        final at = DateTime.tryParse('${times[i]}Z');
        if (at == null || speeds[i] is! num || froms[i] is! num) continue;
        final gap = at.difference(target).abs();
        if (bestGap == null || gap < bestGap) {
          best = i;
          bestGap = gap;
        }
      }
      // Beyond the forecast's end (or before its start) it's a guess.
      if (best == null || bestGap! > const Duration(minutes: 90)) return null;
      return Wind(
        fromDegrees: (froms[best] as num).toDouble(),
        speedKmh: (speeds[best] as num).toDouble(),
        source: WindSource.forecast,
      );
    } catch (_) {
      return null;
    }
  }

  /// The wind hour by hour at a place, from now, for [hours] hours.
  ///
  /// One request covers a whole day, so a cloud goes on following the real
  /// wind after the signal goes. Empty when offline or on any error.
  Future<List<({DateTime at, Wind wind})>> hours(double latitude, double longitude, {int hours = 24}) async {
    final url = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': _rounded(latitude),
      'longitude': _rounded(longitude),
      'hourly': 'wind_speed_10m,wind_direction_10m',
      'wind_speed_unit': 'kmh',
      'timezone': 'GMT',
      // From this hour on, rather than from midnight: the hours already
      // past are of no use to anybody and only make the answer bigger.
      'forecast_hours': '$hours',
    });
    try {
      final response = await _client.get(url).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return const [];
      final hourly = (jsonDecode(response.body) as Map)['hourly'];
      if (hourly is! Map) return const [];
      final times = hourly['time'], speeds = hourly['wind_speed_10m'], froms = hourly['wind_direction_10m'];
      if (times is! List || speeds is! List || froms is! List) return const [];
      return [
        for (var i = 0; i < times.length && i < speeds.length && i < froms.length; i++)
          // Open-Meteo writes "2026-11-25T15:00" with no zone; it is GMT here.
          if (DateTime.tryParse('${times[i]}Z') case final at?)
            if ((speeds[i], froms[i]) case (final num kmh, final num from))
              (at: at, wind: Wind(fromDegrees: from.toDouble(), speedKmh: kmh.toDouble(), source: WindSource.forecast)),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<Wind?> current(double latitude, double longitude) async {
    final url = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': _rounded(latitude),
      'longitude': _rounded(longitude),
      'current': 'wind_speed_10m,wind_direction_10m',
      'wind_speed_unit': 'kmh',
    });
    try {
      final response = await _client.get(url).timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return null;
      final current = (jsonDecode(response.body) as Map)['current'];
      if (current is! Map) return null;
      final speed = current['wind_speed_10m'], from = current['wind_direction_10m'];
      if (speed is! num || from is! num) return null;
      return Wind(fromDegrees: from.toDouble(), speedKmh: speed.toDouble(), source: WindSource.forecast);
    } catch (_) {
      return null;
    }
  }
}

/// The wind at [at] now, or at [planned] when that is still to come. Goes
/// through [gate], so offline mode sends nothing.
Future<Wind?> windFor(NetworkGate? gate, LatLng at, DateTime? planned) {
  final service = WindService(client: gate == null ? null : GatedClient(gate));
  return planned != null && planned.isAfter(DateTime.now())
      ? service.forecastAt(at.latitude, at.longitude, planned)
      : service.current(at.latitude, at.longitude);
}

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../net/network_gate.dart';
import '../settings/app_settings.dart';
import '../weather/solar_service.dart';
import '../weather/weather_alert.dart';
import '../weather/weather_service.dart';

/// The official alerts of a drill: those its script puts out, everywhere on
/// its map, and nothing of the real ones. It asks nobody and tells nobody.
class DrillWeather extends ChangeNotifier implements WeatherAlerts {
  DrillWeather(this._alerts, {required this.settings, required this.gate}) {
    _alerts.addListener(notifyListeners);
  }

  final ValueListenable<List<WeatherAlert>> _alerts;

  @override
  final AppSettings settings;
  @override
  final NetworkGate gate;
  @override
  SolarStorms? get solar => null;

  @override
  List<WeatherAlert> at(LatLng place) => _alerts.value;

  @override
  List<WeatherAlert> weatherAt(LatLng place) => [..._alerts.value.where((a) => !a.solar && !a.nuclear)];

  @override
  List<WeatherAlert> nuclearAt(LatLng place) => [..._alerts.value.where((a) => a.nuclear)];

  @override
  ({DateTime? at, AlertCheck check}) checkedAt(LatLng place, {bool nuclear = false}) => (check: AlertCheck.known, at: DateTime.now());

  @override
  void want(LatLng place) {}

  @override
  WeatherAlert? takeNews(LatLng place) => null;

  @override
  void dispose() {
    _alerts.removeListener(notifyListeners);
    super.dispose();
  }
}

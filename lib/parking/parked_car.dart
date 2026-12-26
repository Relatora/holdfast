import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Where the car was left.
@immutable
class ParkedSpot {
  const ParkedSpot({required this.at, required this.since, this.note = ''});

  final LatLng at;
  final DateTime since;

  /// "Level 3, by the lift": what no map can tell.
  final String note;

  Map<String, Object?> toJson() => {
    'lat': at.latitude,
    'lon': at.longitude,
    'since': since.toUtc().toIso8601String(),
    if (note.isNotEmpty) 'note': note,
  };

  static ParkedSpot? tryParse(String raw) {
    try {
      if (jsonDecode(raw) case {'lat': final num lat, 'lon': final num lon, 'since': final String since}
          when lat.abs() <= 90 && lon.abs() <= 180) {
        final note = (jsonDecode(raw) as Map)['note'];
        return ParkedSpot(
          at: LatLng(lat.toDouble(), lon.toDouble()),
          since: DateTime.parse(since),
          note: note is String ? note : '',
        );
      }
    } on FormatException {
      // Unreadable is as good as none.
    }
    return null;
  }
}

/// The one car and where it stands. It stays on this device, survives a
/// restart, and is never sent anywhere.
class ParkedCar extends ChangeNotifier {
  ParkedCar.from(this._prefs) : _spot = ParkedSpot.tryParse(_prefs.getString(_key) ?? '');

  static const _key = 'parkedCar';

  /// Closer than this, it is the same parking space: a GPS isn't surer.
  static const _same = 60.0;

  final SharedPreferences _prefs;

  ParkedSpot? get spot => _spot;
  ParkedSpot? _spot;

  /// The car is at [at] now.
  Future<void> park(LatLng at, {DateTime? now}) => _set(ParkedSpot(at: at, since: now ?? DateTime.now()));

  /// The phone was unplugged from a car that stood at [at]. What somebody
  /// saved there by hand is better, and stays.
  Future<void> leftAt(LatLng at, {DateTime? now}) async {
    if (_spot case final spot? when const Distance().distance(spot.at, at) < _same) return;
    await park(at, now: now);
  }

  /// Whether [at] is where the car stands, or in the street outside.
  bool isAt(LatLng at) => _spot != null && const Distance().distance(_spot!.at, at) <= 200;

  /// The car is on the road at [at].
  void droveTo(LatLng at) {
    if (_spot != null && !isAt(at)) forget();
  }

  void note(String text) {
    if (_spot case final spot?) _set(ParkedSpot(at: spot.at, since: spot.since, note: text.trim()));
  }

  void forget() => _set(null);

  /// Done once it is on the disk.
  Future<void> _set(ParkedSpot? spot) async {
    _spot = spot;
    notifyListeners();
    await (spot == null ? _prefs.remove(_key) : _prefs.setString(_key, jsonEncode(spot.toJson())));
  }
}

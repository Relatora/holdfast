import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart' show IconData, Icons;
import 'package:shared_preferences/shared_preferences.dart';

/// What a saved place is to you. There is one home and one work.
enum PlaceKind {
  home('Home', Icons.home_rounded),
  work('Work', Icons.work_rounded),
  other('Saved place', Icons.bookmark_rounded);

  const PlaceKind(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Somewhere you go often, under the name you gave it: "Sam's house".
class SavedPlace {
  const SavedPlace({required this.kind, required this.name, required this.at, this.address = ''});

  final PlaceKind kind;
  final String name;
  final LatLng at;

  /// What was found when it was saved, to tell two apart by.
  final String address;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'name': name,
    'lat': at.latitude,
    'lon': at.longitude,
    if (address.isNotEmpty) 'address': address,
  };

  static SavedPlace? fromJson(Object? json) {
    if (json is! Map) return null;
    final lat = json['lat'], lon = json['lon'], name = json['name'];
    if (lat is! num || lon is! num || name is! String || lat.abs() > 90 || lon.abs() > 180) return null;
    return SavedPlace(
      kind: PlaceKind.values.asNameMap()[json['kind']] ?? PlaceKind.other,
      name: name,
      at: LatLng(lat.toDouble(), lon.toDouble()),
      address: json['address'] is String ? json['address'] as String : '',
    );
  }
}

/// Home, work and the other places you gave a name. They stay on this device
/// and work with no connection. Where people live is nobody else's business:
/// nothing here is ever sent anywhere.
class SavedPlaces extends ChangeNotifier {
  SavedPlaces._(this._prefs, this._all);

  factory SavedPlaces.from(SharedPreferences prefs) {
    final all = <SavedPlace>[];
    for (final raw in prefs.getStringList(_key) ?? const <String>[]) {
      try {
        if (SavedPlace.fromJson(jsonDecode(raw)) case final place?) all.add(place);
      } on FormatException {
        // One that can't be read is no reason to lose the others.
      }
    }
    return SavedPlaces._(prefs, all);
  }

  static const _key = 'savedPlaces';
  final SharedPreferences _prefs;
  final List<SavedPlace> _all;

  SavedPlace? get home => _only(PlaceKind.home);
  SavedPlace? get work => _only(PlaceKind.work);
  SavedPlace? _only(PlaceKind kind) => _all.where((p) => p.kind == kind).firstOrNull;

  /// The others, by name.
  List<SavedPlace> get others =>
      _all.where((p) => p.kind == PlaceKind.other).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  /// Home, work, then the others.
  List<SavedPlace> get all => [?home, ?work, ...others];

  /// Those [query] could mean: "sam" finds "Sam's house".
  List<SavedPlace> matching(String query) {
    final wanted = query.trim().toLowerCase();
    if (wanted.isEmpty) return const [];
    return [
      for (final place in all)
        if (place.name.toLowerCase().split(RegExp(r'\s+')).any((word) => word.startsWith(wanted)) ||
            place.name.toLowerCase().startsWith(wanted))
          place,
    ];
  }

  /// Saves [place], instead of the home, work or name there was.
  void save(SavedPlace place) {
    _all
      ..removeWhere(
        (p) => place.kind == PlaceKind.other
            ? p.kind == PlaceKind.other && p.name.toLowerCase() == place.name.toLowerCase()
            : p.kind == place.kind,
      )
      ..add(place);
    _store();
  }

  void remove(SavedPlace place) {
    _all.remove(place);
    _store();
  }

  void _store() {
    _prefs.setStringList(_key, [for (final p in _all) jsonEncode(p.toJson())]);
    notifyListeners();
  }
}

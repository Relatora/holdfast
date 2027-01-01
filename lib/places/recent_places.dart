/// Where you navigated to lately, for the top of the search.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../map/distance.dart';
import '../routing/directions.dart' show Directions;
import '../routing/trip_stops.dart';
import 'saved_places.dart';

/// What directions call a spot that has no name. In a list of where you have
/// been they would say nothing.
abstract final class Nameless {
  static const parkedCar = 'your car';
  static const marked = 'the marked spot';
  static const opened = 'The place you opened';
  static const all = {'', parkedCar, marked, opened, Directions.spot};
}

/// The places of the trips you set off on, newest first. Like the saved ones
/// they stay on this device: nothing here is ever sent anywhere.
class RecentPlaces extends ChangeNotifier {
  RecentPlaces._(this._prefs, this._all);

  factory RecentPlaces.from(SharedPreferences prefs) {
    final all = <TripStop>[];
    for (final raw in prefs.getStringList(_key) ?? const <String>[]) {
      try {
        if (jsonDecode(raw) case {'name': final String name, 'lat': final num lat, 'lon': final num lon}
            when lat.abs() <= 90 && lon.abs() <= 180) {
          all.add(TripStop(LatLng(lat.toDouble(), lon.toDouble()), name));
        }
      } on FormatException {
        // One that can't be read is no reason to lose the others.
      }
    }
    return RecentPlaces._(prefs, all);
  }

  static const _key = 'recentPlaces';

  /// Older ones go: this is for going again, not a diary.
  static const most = 20;

  final SharedPreferences _prefs;
  final List<TripStop> _all;

  /// Somewhere this close is the same place: a door, looked up twice.
  static const _same = 40.0;
  static bool _isSame(LatLng a, LatLng b) =>
      distanceMeters(a.latitude, a.longitude, b.latitude, b.longitude) < _same;

  List<TripStop> get all => List.unmodifiable(_all);

  /// Without those that are [saved]: they have a spot of their own.
  List<TripStop> besides(SavedPlaces? saved) => [
    for (final place in _all)
      if (!(saved?.all.any((s) => _isSame(s.at, place.at)) ?? false)) place,
  ];

  /// Those [query] could mean: "main lib" finds "Library, Main Street".
  List<TripStop> matching(String query, {SavedPlaces? saved}) {
    final wanted = _words(query);
    if (wanted.isEmpty) return const [];
    return [
      for (final place in besides(saved))
        if (_words(place.label) case final words when wanted.every((w) => words.any((word) => word.startsWith(w)))) place,
    ];
  }

  static List<String> _words(String text) =>
      text.toLowerCase().split(RegExp(r'[\s,.;:/()&-]+')).where((word) => word.isNotEmpty).toList();

  /// A trip to [places] has set off. Where it ends comes first.
  void remember(List<TripStop> places) {
    final named = [for (final place in places) if (!Nameless.all.contains(place.label)) place];
    if (named.isEmpty) return;
    for (final place in named) {
      _all
        ..removeWhere((old) => _isSame(old.at, place.at))
        ..insert(0, place);
    }
    if (_all.length > most) _all.removeRange(most, _all.length);
    _store();
  }

  void remove(TripStop place) {
    if (_all.remove(place)) _store();
  }

  void clear() {
    _all.clear();
    _store();
  }

  void _store() {
    _prefs.setStringList(_key, [
      for (final p in _all) jsonEncode({'name': p.label, 'lat': p.at.latitude, 'lon': p.at.longitude}),
    ]);
    notifyListeners();
  }
}

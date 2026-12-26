/// Trips to what is in the phone's calendar, and being told when to leave.
///
/// Android reads the calendar and gives the reminders, also while the app
/// isn't running (android/.../calendar). What it can't do is know the way:
/// this finds each place on the downloaded maps and how long it takes to get
/// there. Nothing of the calendar leaves the phone, unless somebody lets the
/// places that no map has be looked up online.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../location/locator.dart';
import '../map/distance.dart';
import '../net/network_gate.dart';
import '../placement/appointment_place.dart';
import '../places/saved_places.dart';
import '../regions/region.dart';
import '../routing/router.dart';
import '../routing/trip_stops.dart';
import '../trip/app_trip.dart';

/// Something in the calendar that has a place.
class Appointment {
  const Appointment({required this.key, required this.title, required this.place, required this.begin});

  static Appointment? read(Object? raw) => switch (raw) {
    {'key': final String key, 'title': final String title, 'place': final String place, 'begin': final int begin} =>
      Appointment(key: key, title: title, place: place, begin: DateTime.fromMillisecondsSinceEpoch(begin)),
    _ => null,
  };

  /// Android's name for it. A new time or place makes it a new one.
  final String key;
  final String title, place;
  final DateTime begin;

  String get name => title.isEmpty ? place : title;
}

/// An [appointment] and the way there, as far as it is known.
class AppointmentTrip {
  const AppointmentTrip(this.appointment, {this.to, this.travel, this.by = TravelMode.car, this.from = '', this.isThere = false});

  final Appointment appointment;

  /// Null when no map here is sure where it is.
  final TripStop? to;

  /// Null without a way there from [from], or none that is worth a reminder:
  /// see [isThere].
  final Duration? travel;
  final TravelMode by;

  /// "home", or "where you last opened Holdfast", which it was worked out
  /// from. Empty when neither is known.
  final String from;

  /// It is right where you leave [from].
  final bool isThere;

  DateTime? get leave => travel == null ? null : appointment.begin.subtract(travel!);
}

class CalendarTrips extends ChangeNotifier {
  CalendarTrips({required this.prefs, required this.trip, required this.saved, required this.locator, this.network}) {
    if (!supported) return;
    _channel.setMethodCallHandler((call) async {
      // The calendar changed. It may have started the app just for this.
      if (call.method == 'look') unawaited(refresh());
    });
    locator.addListener(_remember);
    unawaited(_ask<Map<Object?, Object?>>('state').then(_take));
    // Not while the map is being drawn for the first time.
    _first = Timer(const Duration(seconds: 6), refresh);
    _life;
  }

  Timer? _first;
  late final AppLifecycleListener _life = AppLifecycleListener(onResume: _back);
  DateTime? _looked;

  /// Something may have been allowed in Android's settings, or you are
  /// somewhere else by now. New appointments come by themselves.
  Future<void> _back() async {
    final was = on;
    _take(await _ask<Map<Object?, Object?>>('state'));
    final looked = _looked;
    if (on && (!was || looked == null || DateTime.now().difference(looked) > const Duration(minutes: 30))) await look();
  }

  /// Only Android lets this app read the calendar and wakes it for a reminder.
  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static const _channel = MethodChannel('holdfast/calendar');
  static const _kOnline = 'calendarOnline', _kSeen = 'calendarSeenAt';

  /// This close nobody takes the car.
  static const _onFoot = 1000.0;

  /// And this close nobody has to be told to set off.
  static const _there = 200.0;

  final SharedPreferences prefs;
  final AppTrip trip;
  final SavedPlaces saved;
  final DeviceLocator locator;
  final NetworkGate? network;

  bool on = false;

  /// Whether Android gives reminders to the minute.
  bool exact = true;

  /// The first look at the calendar isn't done yet.
  bool looking = false;

  /// Places that no map here has may be asked for on the internet.
  bool get online => prefs.getBool(_kOnline) ?? false;

  List<AppointmentTrip> trips = const [];

  /// Reads whether it is on, and looks at the calendar if so.
  Future<void> refresh() async {
    _first?.cancel();
    _take(await _ask<Map<Object?, Object?>>('state'));
    if (on) await look();
  }

  /// Android asks for permission. False when that was refused.
  Future<bool> turnOn() async {
    _take(await _ask<Map<Object?, Object?>>('turnOn'));
    if (on) {
      _remember();
      unawaited(look());
    }
    return on;
  }

  Future<void> turnOff() async {
    _take(await _ask<Map<Object?, Object?>>('turnOff'));
    trips = const [];
    await prefs.remove(_kSeen);
    notifyListeners();
  }

  Future<void> setOnline(bool value) async {
    await prefs.setBool(_kOnline, value);
    notifyListeners();
    if (on) await look();
  }

  Future<void> allowExact() => _ask<bool>('allowExact');
  Future<void> openSettings() => _ask<bool>('openSettings');

  void _take(Map<Object?, Object?>? state) {
    on = state?['on'] == true;
    exact = state?['exact'] != false;
    notifyListeners();
  }

  Future<void>? _busy;
  bool _again = false;

  /// Works out the way to everything that is coming up. Asked for while it is
  /// at it, it does it once more: the calendar may have changed in between.
  Future<void> look() {
    if (_busy case final busy?) {
      _again = true;
      return busy;
    }
    return _busy = _look().whenComplete(() {
      _busy = null;
      if (_again) {
        _again = false;
        unawaited(look());
      }
    });
  }

  Future<void> _look() async {
    _looked = DateTime.now();
    looking = trips.isEmpty;
    notifyListeners();
    final raw = await _ask<List<Object?>>('appointments') ?? const [];
    final all = [for (final item in raw) ?Appointment.read(item)];
    await _mapsRead();
    final start = _start();
    final found = <AppointmentTrip>[];
    final ways = trip.wayFinder();
    try {
      for (final appointment in all) {
        found.add(await _wayTo(appointment, start, ways));
      }
    } finally {
      ways.close();
    }
    if (_gone) return;
    trips = found;
    looking = false;
    notifyListeners();
    await _ask<void>('planned', [
      for (final t in found)
        {
          'key': t.appointment.key,
          'begin': t.appointment.begin.millisecondsSinceEpoch,
          if (t.travel case final travel?) ...{
            'lat': t.to!.at.latitude,
            'lon': t.to!.at.longitude,
            // Rounded up: nobody minds being a minute early.
            'minutes': (travel.inSeconds / 60).ceil(),
            'by': t.by.name,
            'from': t.from,
          },
        },
    ]);
  }

  Future<AppointmentTrip> _wayTo(Appointment appointment, ({LatLng at, String from})? start, WayFinder ways) async {
    final near = start?.at ?? _middle;
    if (near == null) return AppointmentTrip(appointment);
    try {
      final to = await findAppointmentPlace(
        appointment.place,
        finder: trip.finder,
        maps: _maps(near),
        near: near,
        saved: saved.all,
        online: online && (network?.online ?? true),
      );
      if (to == null || start == null) return AppointmentTrip(appointment, to: to);
      final meters = distanceMeters(start.at.latitude, start.at.longitude, to.at.latitude, to.at.longitude);
      if (meters <= _there) return AppointmentTrip(appointment, to: to, from: start.from, isThere: true);
      final by = meters <= _onFoot ? TravelMode.walk : TravelMode.car;
      final plan = await ways.way(start.at, to.at, by);
      return AppointmentTrip(appointment, to: to, travel: plan?.duration, by: by, from: start.from);
    } on Exception catch (error) {
      debugPrint('No way to an appointment: $error');
      return AppointmentTrip(appointment);
    }
  }

  /// The maps on this device, the one around [near] first.
  List<Region> _maps(LatLng near) {
    final first = trip.mapFor(near);
    return [?first, for (final map in trip.downloaded) if (map != first) map];
  }

  LatLng? get _middle => trip.regions.activeRegion?.center;

  Future<void> _mapsRead() async {
    while (!trip.regions.loaded && !_gone) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  // ---- Where from ----------------------------------------------------------------

  /// Older than this, where you were says little about where you will leave.
  static const _fresh = Duration(hours: 12);

  /// Where you were last, or else home. It doesn't look for you: that would
  /// need leave to follow you all day.
  ({LatLng at, String from})? _start() {
    final home = saved.home;
    if (prefs.getStringList(_kSeen) case [final lat, final lon, final time]) {
      final at = LatLng(double.parse(lat), double.parse(lon));
      final when = DateTime.fromMillisecondsSinceEpoch(int.parse(time));
      if (DateTime.now().difference(when) < _fresh) {
        final atHome = home != null && distanceMeters(at.latitude, at.longitude, home.at.latitude, home.at.longitude) < 200;
        return (at: at, from: atHome ? 'home' : 'where you last opened Holdfast');
      }
    }
    return home == null ? null : (at: home.at, from: 'home');
  }

  DateTime? _remembered;

  /// Only while this is on, and at most once a minute.
  void _remember() {
    final fix = locator.recent();
    if (!on || fix == null) return;
    if (_remembered != null && fix.time.difference(_remembered!) < const Duration(minutes: 1)) return;
    _remembered = fix.time;
    unawaited(
      prefs.setStringList(_kSeen, ['${fix.at.latitude}', '${fix.at.longitude}', '${fix.time.millisecondsSinceEpoch}']),
    );
  }

  // --------------------------------------------------------------------------------

  bool _gone = false;

  @override
  void dispose() {
    _gone = true;
    _first?.cancel();
    if (supported) {
      _life.dispose();
      _channel.setMethodCallHandler(null);
      locator.removeListener(_remember);
    }
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_gone) super.notifyListeners();
  }

  static Future<T?> _ask<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      debugPrint('Calendar: $error');
      return null;
    }
  }
}

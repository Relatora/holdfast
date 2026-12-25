/// The wind at the hazards on the map, looked up by the app itself.
///
/// Most of what drifts arrives with no wind: an official wildfire comes
/// from the fire service as a position and a size, and a report made by
/// hand carries the wind of the minute it was made. Without a wind the map
/// draws no cloud, never says when smoke reaches a place, and animates
/// nothing, so the hazards that matter most look still.
///
/// This store fills that gap. For each place that needs one it fetches a
/// day of hourly wind and keeps it on the device, so the cloud goes on
/// following the real wind after the signal goes. It changes nobody's
/// report: the wind is held here, beside the hazard, never written into
/// the log and never sent to the map server, and a wind the reporter gave
/// always wins.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../net/network_gate.dart';
import '../settings/app_settings.dart';
import 'hazard.dart';
import 'hazard_details.dart';
import 'wind_service.dart';

/// Whether the app should look the wind up for this kind of hazard.
///
/// Everything that drifts along the ground, and nothing else. Volcanic ash
/// is left out on purpose: it rides the wind kilometres up, which bears no
/// relation to the wind at the ground, and the map server leaves the wind
/// off official eruptions for the same reason. A detonation's fallout is
/// left out too: whoever places one sets its wind themselves.
/// The kinds that drift along the ground, whose wind is worth looking up.
///
/// Volcanic ash is left out on purpose: it rides the wind kilometres up,
/// which bears no relation to the wind at the ground, and the map server
/// leaves the wind off official eruptions for the same reason. Lead dust and
/// a detonation's fallout are left out too: they settle on the wind of the
/// moment they were released, not on today's.
bool wantsLiveWind(HazardType type) => switch (type) {
  HazardType.fire || HazardType.gasLeak || HazardType.chemicalSpill || HazardType.radiation => true,
  _ => false,
};

/// Whether this hazard should be given a looked-up wind.
///
/// Those that drift and have no wind of their own, and those whose wind
/// came from a forecast and has had time to go stale. A wind the reporter
/// gave by hand is theirs and stays, and so does the forecast for a release
/// planned at a fixed time, which is about that hour and no other.
///
/// A wildfire being held, or half contained or better, is left alone: it is
/// no longer throwing up a cloud worth warning towns about, and the map
/// server lowers its severity for the same reason.
bool needsLiveWind(Hazard hazard) {
  if (!wantsLiveWind(hazard.type) || hazard.isDemo) return false;
  if (hazard.wildfire case final fire? when fire.held || (fire.contained ?? 0) >= 50) return false;
  return switch (hazard.wind?.source) {
    null || WindSource.estimate => true,
    WindSource.forecast => hazard.startsAt == null,
    WindSource.manual => false,
  };
}

/// How far apart two hazards may be and still share one lookup: a tenth of
/// a degree, about 11 km. The same rounding the air quality uses, and no
/// finer than the weather model itself.
const _cellDegrees = 0.1;

/// How long a day's worth of hourly wind is fetched for. Enough that an
/// evening without signal still has the right hour.
const _forecastHours = 24;

/// How old a place's wind may be before it is fetched again.
const _fresh = Duration(hours: 3);

/// How far from where you are looking a hazard's wind is worth asking for.
/// In fire season there are hundreds on the map at once; the ones whose
/// smoke matters are the near ones.
const _reachMeters = 500000.0;

/// How long to wait after a failure before trying that place again.
const _retry = Duration(minutes: 10);

/// Places kept at once. A map full of fires in one region needs a handful;
/// the rest are dropped oldest first so this can't grow without end. What
/// was asked for is remembered past that (see [HazardWinds._askedAt]), so
/// dropping a place never turns into asking for it over and over.
const _mostPlaces = 24;

/// Places whose last ask is remembered, so a fire season's hundreds of
/// fires settle instead of circling.
const _mostRemembered = 400;

/// How many places are fetched at a time, so a map covered in fires doesn't
/// fire off thirty requests at once.
const _atATime = 3;

/// The hourly wind at one place.
@immutable
class _Place {
  const _Place({required this.at, required this.fetchedAt, required this.hours});

  final LatLng at;
  final DateTime fetchedAt;

  /// Hour by hour, earliest first.
  final List<({DateTime at, Wind wind})> hours;

  /// The hour nearest [when], or null when that is outside what was
  /// fetched. Half an hour either side of an hourly forecast is the same
  /// weather; a whole day past its end is not.
  Wind? at_(DateTime when) {
    ({DateTime at, Wind wind})? best;
    Duration? gap;
    for (final hour in hours) {
      final apart = hour.at.difference(when).abs();
      if (gap == null || apart < gap) {
        best = hour;
        gap = apart;
      }
    }
    return gap != null && gap <= const Duration(minutes: 90) ? best!.wind : null;
  }

  Map<String, Object?> toJson() => {
    'lat': at.latitude,
    'lon': at.longitude,
    'fetchedAt': fetchedAt.toUtc().toIso8601String(),
    'hours': [
      for (final h in hours) {'at': h.at.toUtc().toIso8601String(), ...h.wind.toJson()},
    ],
  };

  static _Place? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final lat = raw['lat'], lon = raw['lon'], fetched = DateTime.tryParse('${raw['fetchedAt']}');
    if (lat is! num || lon is! num || fetched == null) return null;
    return _Place(
      at: LatLng(lat.toDouble(), lon.toDouble()),
      fetchedAt: fetched,
      hours: [
        for (final h in (raw['hours'] as List?) ?? const [])
          if (h is Map)
            if (DateTime.tryParse('${h['at']}') case final at?)
              if (Wind.fromJson(h) case final wind?) (at: at, wind: wind),
      ],
    );
  }
}

/// The wind at the places where hazards drift. Fetched at most once every
/// few hours for each place, never in offline mode or with the setting off,
/// and kept between launches.
class HazardWinds extends ChangeNotifier {
  HazardWinds({
    required this.prefs,
    required this.settings,
    required this.gate,
    WindService? service,
    DateTime Function()? clock,
  }) : _service = service ?? WindService(client: GatedClient(gate)),
       _clock = clock ?? DateTime.now {
    try {
      if (prefs.getString(_key) case final saved?) {
        for (final MapEntry(:key, :value) in (jsonDecode(saved) as Map).entries) {
          if (_Place.fromJson(value) case final place?) _places['$key'] = place;
        }
      }
    } on FormatException {
      // Unreadable: the next fetch replaces it.
    }
    // A fire burns through the night: the wind that carries its smoke
    // turns whether or not anything new reaches the device.
    _tick = Timer.periodic(const Duration(minutes: 20), (_) {
      if (_places.isNotEmpty) notifyListeners();
    });

    _on = settings.fetchWind;
    settings.addListener(_settingsChanged);
  }

  /// Turning the setting off takes the estimated clouds off the map at once.
  void _settingsChanged() {
    if (settings.fetchWind == _on) return;
    _on = settings.fetchWind;
    notifyListeners();
    if (_on) want(_latest);
  }

  static const _key = 'hazardWinds';

  final SharedPreferences prefs;
  final AppSettings settings;
  final NetworkGate gate;
  final WindService _service;
  final DateTime Function() _clock;

  /// Where you are looking, and the hazards last spoken of.
  LatLng? _near;
  List<Hazard> _latest = const [];

  /// The setting as last seen, to tell when it is switched.
  bool _on = true;

  /// Moves the hour on, so a cloud follows the day's wind even with no
  /// signal and nothing new arriving.
  Timer? _tick;

  final _places = <String, _Place>{};

  /// When each place was last asked about, whether or not an answer came.
  /// Kept past what [_places] holds: a place dropped to make room must not
  /// come straight back round as something to fetch.
  final _askedAt = <String, DateTime>{};
  final _failedAt = <String, DateTime>{};
  var _busy = false;
  Timer? _settle;

  /// The place a hazard belongs to, as a key and as the point to ask about.
  static ({String key, LatLng at}) _cellOf(double latitude, double longitude) {
    final lat = (latitude / _cellDegrees).round() * _cellDegrees;
    final lon = (longitude / _cellDegrees).round() * _cellDegrees;
    return (key: '${lat.toStringAsFixed(1)},${lon.toStringAsFixed(1)}', at: LatLng(lat, lon));
  }

  /// The wind to give [hazard], or null to leave it as it is.
  ///
  /// Null whenever the hazard already carries one, doesn't drift along the
  /// ground, or nothing has been fetched for its place. A hazard still to
  /// come is given the wind forecast for when it starts; everything else
  /// the wind now, because what matters for a fire burning since yesterday
  /// is where its smoke goes at this moment.
  Wind? forHazard(Hazard hazard) {
    if (!settings.fetchWind || !needsLiveWind(hazard)) return null;
    final now = _clock();
    final starts = hazard.startsAt;
    final when = starts != null && starts.isAfter(now) ? starts : now;
    final found = _places[_cellOf(hazard.latitude, hazard.longitude).key]?.at_(when);
    if (found == null) return null;
    // A report that came with a forecast has only had it brought up to date,
    // and keeps the weight it had. One that came with nothing gets an
    // estimate, which says so and decides less.
    final source = hazard.wind?.source == WindSource.forecast ? WindSource.forecast : WindSource.estimate;
    return Wind(fromDegrees: found.fromDegrees, speedKmh: found.speedKmh, source: source);
  }

  /// Says where you are looking: the hazards near there are asked about
  /// first, and those very far off not at all.
  void lookNear(LatLng place) {
    final last = _near;
    if (last != null && _cellOf(last.latitude, last.longitude).key == _cellOf(place.latitude, place.longitude).key) {
      return;
    }
    _near = place;
    want(_latest);
  }

  /// Says which hazards are on the map. Waits a moment for the list to
  /// settle, then fetches the places whose wind is missing or old.
  void want(Iterable<Hazard> hazards) {
    _latest = List.of(hazards);
    if (_busy || !settings.fetchWind || !gate.online) return;
    final wanted = _wanted(_latest);
    if (wanted.isEmpty) return;
    _settle?.cancel();
    _settle = Timer(const Duration(seconds: 2), () => _fetch(wanted));
  }

  /// The places that need fetching: the nearest first once it is known where
  /// you are looking, and until then those with most hazards.
  List<({String key, LatLng at})> _wanted(Iterable<Hazard> hazards) {
    final now = _clock();
    final counts = <String, int>{};
    final places = <String, LatLng>{};
    for (final hazard in hazards) {
      // Each place it was reported at: one fire can be two marks apart.
      for (final at in hazard.everywhere) {
        if (!needsLiveWind(at)) continue;
        final cell = _cellOf(at.latitude, at.longitude);
        if (_near case final near? when _metersBetween(near, cell.at) > _reachMeters) continue;
        counts[cell.key] = (counts[cell.key] ?? 0) + 1;
        places[cell.key] = cell.at;
      }
    }
    final keys = counts.keys.toList();
    if (_near case final near?) {
      keys.sort((a, b) => _metersBetween(near, places[a]!).compareTo(_metersBetween(near, places[b]!)));
    } else {
      keys.sort((a, b) => counts[b]!.compareTo(counts[a]!));
    }
    // Only as many places as are kept: what would be thrown away again is
    // not asked for. Of those, the ones that have nothing recent.
    bool due(String key) {
      final known = _places[key];
      // Still fresh, or still has hours left to answer with.
      if (known != null && now.difference(known.fetchedAt) < _fresh && known.at_(now) != null) return false;
      if (_failedAt[key] case final failed? when now.difference(failed) < _retry) return false;
      // Asked about lately, even where what came back has since been dropped
      // to make room for a nearer place.
      return switch (_askedAt[key]) {
        final asked? => now.difference(asked) >= _fresh,
        null => true,
      };
    }

    return [for (final key in keys.take(_mostPlaces).where(due).take(_atATime)) (key: key, at: places[key]!)];
  }

  Future<void> _fetch(List<({String key, LatLng at})> wanted) async {
    if (_busy || !settings.fetchWind || !gate.online) return;
    _busy = true;
    try {
      for (final place in wanted) {
        _askedAt[place.key] = _clock();
      }
      final found = await Future.wait([
        for (final place in wanted) _service.hours(place.at.latitude, place.at.longitude, hours: _forecastHours),
      ]);
      var changed = false;
      for (final (i, hours) in found.indexed) {
        final key = wanted[i].key;
        if (hours.isEmpty) {
          _failedAt[key] = _clock();
          continue;
        }
        _failedAt.remove(key);
        _places[key] = _Place(at: wanted[i].at, fetchedAt: _clock(), hours: hours);
        changed = true;
      }
      _forget();
      if (!changed) return;
      unawaited(prefs.setString(_key, jsonEncode({for (final e in _places.entries) e.key: e.value.toJson()})));
      notifyListeners();
    } finally {
      _busy = false;
    }
  }

  /// Drops what is past and the oldest places beyond [_mostPlaces], so a
  /// year of driving can't fill the device with old weather.
  void _forget() {
    final now = _clock();
    _askedAt.removeWhere((_, when) => now.difference(when) >= _fresh);
    if (_askedAt.length > _mostRemembered) {
      final stalest = _askedAt.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
      for (final e in stalest.take(_askedAt.length - _mostRemembered)) {
        _askedAt.remove(e.key);
      }
    }
    _places.removeWhere((_, place) => place.hours.isEmpty || place.hours.last.at.isBefore(now));
    if (_places.length <= _mostPlaces) return;
    // The furthest from where you are looking go first, or else the oldest.
    final near = _near;
    final spare = _places.entries.toList()
      ..sort(
        (a, b) => near != null
            ? _metersBetween(near, b.value.at).compareTo(_metersBetween(near, a.value.at))
            : a.value.fetchedAt.compareTo(b.value.fetchedAt),
      );
    for (final e in spare.take(_places.length - _mostPlaces)) {
      _places.remove(e.key);
    }
  }

  static double _metersBetween(LatLng a, LatLng b) => const Distance()(a, b);

  @override
  void dispose() {
    settings.removeListener(_settingsChanged);
    _settle?.cancel();
    _tick?.cancel();
    super.dispose();
  }
}

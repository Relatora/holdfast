import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import 'windows_location.dart';

/// Where a position came from. It decides how the map draws it: a GPS fix
/// is a dot, anything rougher is a wide circle that never passes for one.
enum FixSource {
  gps('GPS'),
  network('Network location'),
  towers('Cell towers');

  const FixSource(this.label);
  final String label;
}

/// A position and how far off it may be.
class Fix {
  const Fix({
    required this.at,
    required this.accuracyMeters,
    required this.source,
    required this.time,
    this.speedMps,
  });

  final LatLng at;

  /// Radius within which the true position probably lies.
  final double accuracyMeters;
  final FixSource source;
  final DateTime time;

  /// Ground speed in metres per second, when the device measured it (GPS
  /// does; a Wi-Fi position doesn't).
  final double? speedMps;

  /// Anything other than GPS is an estimate the user should be told about.
  bool get approximate => source != FixSource.gps;
}

/// Why no position could be found. Each one has its own way out, which the
/// location sheet offers.
enum LocateProblem {
  /// Location is switched off for the whole device: offer to turn it on.
  serviceOff,

  /// The user said no this time: asking again is allowed.
  denied,

  /// The user said "don't ask again": only the app's settings can undo it.
  deniedForever,

  /// Location is on and allowed, but no fix came in time: usually indoors
  /// or under heavy cover, away from the sky. Offer a rougher method.
  noFix,

  /// This device has no location service at all (some desktops).
  unsupported,
}

/// The outcome of one attempt: a [Fix] or the [LocateProblem] that stopped it.
sealed class LocateResult {
  const LocateResult();
}

class Located extends LocateResult {
  const Located(this.fix);
  final Fix fix;
}

class LocateFailed extends LocateResult {
  const LocateFailed(this.problem);
  final LocateProblem problem;
}

/// The error a [DeviceLocator.follow] stream ends with when it can't
/// follow the device at all.
class LocateException implements Exception {
  const LocateException(this.problem);
  final LocateProblem problem;

  @override
  String toString() => 'LocateException(${problem.name})';
}

/// The few calls the [DeviceLocator] makes, so tests can stand in for the
/// device. [GeolocatorPlatformAdapter] is the real one.
abstract interface class LocationPlatform {
  Future<bool> serviceEnabled();
  Future<LocationPermission> checkPermission();
  Future<LocationPermission> requestPermission();

  /// A single position. [precise] asks for GPS; otherwise the cheaper
  /// network provider (cell towers and Wi-Fi, resolved by the system).
  /// Throws on timeout or failure.
  Future<Position> position({required bool precise, required Duration timeLimit});

  /// Precise positions as they come, about every [interval], until the
  /// subscription is cancelled: what turn-by-turn guidance follows.
  Stream<Position> positions({required Duration interval});

  Future<bool> openLocationSettings();
  Future<bool> openAppSettings();

  /// How a position asked for with [precise] was found. On a phone a
  /// precise request is answered by GPS; on a PC, Windows answers it from
  /// Wi-Fi unless the PC has a GPS receiver, and says which.
  FixSource sourceOf(Position position, {required bool precise});
}

/// [LocationPlatform] over the geolocator plugin.
class GeolocatorPlatformAdapter implements LocationPlatform {
  const GeolocatorPlatformAdapter();

  @override
  Future<bool> serviceEnabled() => Geolocator.isLocationServiceEnabled();

  @override
  Future<LocationPermission> checkPermission() => Geolocator.checkPermission();

  @override
  Future<LocationPermission> requestPermission() => Geolocator.requestPermission();

  @override
  Future<Position> position({required bool precise, required Duration timeLimit}) {
    final settings = !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        ? AndroidSettings(
            accuracy: precise ? LocationAccuracy.high : LocationAccuracy.low,
            timeLimit: timeLimit,
            // The plain LocationManager, not Google's fused provider: it
            // works on phones without Google services, and at low accuracy
            // it asks the network provider (towers and Wi-Fi) directly.
            forceLocationManager: !precise,
          )
        : LocationSettings(accuracy: precise ? LocationAccuracy.high : LocationAccuracy.low, timeLimit: timeLimit);
    return Geolocator.getCurrentPosition(locationSettings: settings);
  }

  @override
  Stream<Position> positions({required Duration interval}) => Geolocator.getPositionStream(
        locationSettings: !kIsWeb && defaultTargetPlatform == TargetPlatform.android
            // Every fix, however small the move: guidance needs the steady
            // stream, and stopping at a light is a position too.
            ? AndroidSettings(
                accuracy: LocationAccuracy.bestForNavigation,
                intervalDuration: interval,
                // Guidance has to go on with the phone's screen off, and in
                // a car the app counts as being in the background: Android
                // then only gives positions to a foreground service, which
                // shows this notice while it runs.
                foregroundNotificationConfig: const ForegroundNotificationConfig(
                  notificationTitle: 'Holdfast is following your position',
                  notificationText: 'Until you end the trip or leave the car.',
                  notificationChannelName: 'Guidance',
                  notificationIcon: AndroidResource(name: 'ic_guiding', defType: 'drawable'),
                  setOngoing: true,
                ),
              )
            : !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS
            // The same on an iPhone, where the blue arrow in the status bar
            // is the notice.
            ? AppleSettings(
                accuracy: LocationAccuracy.bestForNavigation,
                activityType: ActivityType.otherNavigation,
                showBackgroundLocationIndicator: true,
              )
            : const LocationSettings(accuracy: LocationAccuracy.bestForNavigation),
      );

  @override
  Future<bool> openLocationSettings() => Geolocator.openLocationSettings();

  @override
  Future<bool> openAppSettings() => Geolocator.openAppSettings();

  @override
  FixSource sourceOf(Position position, {required bool precise}) => precise ? FixSource.gps : FixSource.network;
}

/// The location service of the platform the app runs on: the Windows
/// location service on Windows (which geolocator doesn't cover), the
/// geolocator plugin everywhere else.
LocationPlatform defaultLocationPlatform() => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows
    ? WindowsLocationPlatform()
    : const GeolocatorPlatformAdapter();

/// Finds the device on the map, by GPS first and more roughly when that
/// fails, and remembers the last position for the location dot and for
/// directions.
///
/// It never decides on its own to fall back: a rough position presented as
/// a precise one is worse than none in an emergency. The caller shows the
/// [LocateProblem] and lets the person choose [approximate].
class DeviceLocator extends ChangeNotifier {
  DeviceLocator({
    LocationPlatform? platform,
    this.gpsTimeLimit = const Duration(seconds: 10),
    DateTime Function()? clock,
  })  : _platform = platform ?? defaultLocationPlatform(),
        _clock = clock ?? DateTime.now;

  final LocationPlatform _platform;
  final Duration gpsTimeLimit;
  final DateTime Function() _clock;

  /// Rough positions to try, in order, before the system's network
  /// location. Offline cell-tower positioning plugs in here.
  final List<Future<Fix?> Function()> _roughSources = [];

  Fix? _last;
  bool _busy = false;

  /// The most recent position found, if any.
  Fix? get last => _last;

  /// Whether an attempt is running (the button shows progress).
  bool get busy => _busy;

  /// A fix from the last [maxAge], or null. Directions start from it so the
  /// route begins where the dot is, without waiting for another fix.
  Fix? recent({Duration maxAge = const Duration(minutes: 2)}) {
    final fix = _last;
    if (fix == null || _clock().difference(fix.time) > maxAge) return null;
    return fix;
  }

  DateTime? _askedAt;

  /// Whether someone asked where they are in the last ten minutes, by the
  /// button or by setting off, rather than the app looking by itself
  /// ([keepFresh]).
  bool get askedLately {
    final asked = _askedAt;
    return asked != null && _clock().difference(asked) <= const Duration(minutes: 10);
  }

  /// Adds a rough source tried by [approximate] before the system's own.
  void addRoughSource(Future<Fix?> Function() source) => _roughSources.add(source);

  /// A GPS fix, or why there isn't one.
  Future<LocateResult> gps() => _attempt(() async {
        if (await _permissionProblem() case final problem?) return LocateFailed(problem);
        try {
          final p = await _platform.position(precise: true, timeLimit: gpsTimeLimit);
          return Located(_fixFrom(p, _platform.sourceOf(p, precise: true)));
        } catch (_) {
          // Location may have been switched off while waiting for a fix:
          // then the way out is to turn it back on, not a rougher method.
          if (await _serviceOff()) return const LocateFailed(LocateProblem.serviceOff);
          return const LocateFailed(LocateProblem.noFix);
        }
      });

  /// A rougher position: the [addRoughSource] sources first (offline), then
  /// the system's network location (towers and Wi-Fi, usually needs data).
  Future<LocateResult> approximate() => _attempt(() async {
        if (await _permissionProblem() case final problem?) return LocateFailed(problem);
        for (final source in _roughSources) {
          try {
            if (await source() case final fix?) return Located(fix);
          } catch (_) {
            // That source failed; the next one may not.
          }
        }
        try {
          final p = await _platform.position(precise: false, timeLimit: const Duration(seconds: 15));
          return Located(_fixFrom(p, FixSource.network));
        } catch (_) {
          return const LocateFailed(LocateProblem.noFix);
        }
      });

  DateTime? _looked;

  /// Looks where the device is when [last] is older than [maxAge], without a
  /// word: nothing is asked, nothing spins, and a failure is no news. For
  /// warnings about the place you are in, which can't wait for a tap on the
  /// location button. It needs location to be allowed already.
  ///
  /// Call it as often as you like; it looks once every couple of minutes at
  /// most, since a search under a roof costs battery and finds nothing.
  Future<void> keepFresh({Duration maxAge = const Duration(minutes: 5)}) async {
    final looked = _looked;
    if (_busy || recent(maxAge: maxAge) != null) return;
    if (looked != null && _clock().difference(looked) < const Duration(minutes: 2)) return;
    _looked = _clock();
    if (await _permissionProblem(ask: false) != null) {
      // Free to ask: once it is allowed there is no need to wait.
      _looked = null;
      return;
    }
    for (final precise in [true, false]) {
      try {
        final p = await _platform.position(precise: precise, timeLimit: gpsTimeLimit);
        // The button, or guidance, may have found it in the meantime.
        if (recent(maxAge: maxAge) != null) return;
        _last = _fixFrom(p, _platform.sourceOf(p, precise: precise));
        notifyListeners();
        return;
      } catch (_) {
        // Roughly, then: its circle says how roughly.
      }
    }
  }

  /// Follows the device for guidance: a [Fix] for each position as it
  /// comes in, each also becoming [last] so the dot on the map moves with
  /// you. Ends with a [LocateException] when location is off, refused or
  /// missing; runs until the subscription is cancelled.
  ///
  /// With [ask] false it never puts a permission question on the screen:
  /// for when nobody is looking at it.
  Stream<Fix> follow({Duration interval = const Duration(seconds: 1), bool ask = true}) async* {
    if (await _permissionProblem(ask: ask) case final problem?) throw LocateException(problem);
    await for (final p in _platform.positions(interval: interval)) {
      final fix = _fixFrom(p, _platform.sourceOf(p, precise: true));
      _last = fix;
      _askedAt = _clock();
      notifyListeners();
      yield fix;
    }
  }

  /// Opens the device's location switch; true when the screen opened.
  Future<bool> openLocationSettings() async {
    try {
      return await _platform.openLocationSettings();
    } catch (_) {
      return false;
    }
  }

  /// Opens this app's permission settings; true when the screen opened.
  Future<bool> openAppSettings() async {
    try {
      return await _platform.openAppSettings();
    } catch (_) {
      return false;
    }
  }

  /// Forgets the last position (the dot goes away).
  void clear() {
    if (_last == null) return;
    _last = null;
    notifyListeners();
  }

  /// Checks the service and the permission, asking for it when allowed.
  /// Null means go ahead.
  Future<LocateProblem?> _permissionProblem({bool ask = true}) async {
    try {
      if (!await _platform.serviceEnabled()) return LocateProblem.serviceOff;
      var permission = await _platform.checkPermission();
      if (ask && permission == LocationPermission.denied) permission = await _platform.requestPermission();
      return switch (permission) {
        LocationPermission.denied => LocateProblem.denied,
        LocationPermission.deniedForever => LocateProblem.deniedForever,
        LocationPermission.unableToDetermine => LocateProblem.unsupported,
        LocationPermission.whileInUse || LocationPermission.always => null,
      };
    } catch (_) {
      // No plugin on this platform, or no location API at all.
      return LocateProblem.unsupported;
    }
  }

  Future<bool> _serviceOff() async {
    try {
      return !await _platform.serviceEnabled();
    } catch (_) {
      return false;
    }
  }

  Future<LocateResult> _attempt(Future<LocateResult> Function() run) async {
    _busy = true;
    notifyListeners();
    try {
      final result = await run();
      if (result is Located) {
        _last = result.fix;
        _askedAt = _clock();
      }
      return result;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Fix _fixFrom(Position p, FixSource source) => Fix(
        at: LatLng(p.latitude, p.longitude),
        accuracyMeters: p.accuracy,
        source: source,
        time: _clock(),
        // Platforms report an unknown speed as zero or less; only a GPS
        // measures one worth showing.
        speedMps: source == FixSource.gps && p.speed > 0 ? p.speed : null,
      );
}

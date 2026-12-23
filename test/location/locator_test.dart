import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:holdfast/location/locator.dart';
import 'package:latlong2/latlong.dart';

/// A device whose location switch, permission answers and GPS behaviour
/// each test sets.
class _FakeDevice implements LocationPlatform {
  bool service = true;
  LocationPermission permission = LocationPermission.whileInUse;
  LocationPermission answer = LocationPermission.whileInUse;
  bool gpsWorks = true;
  bool networkWorks = true;
  bool throwsOnService = false;
  int requests = 0;
  final asked = <bool>[]; // the `precise` flag of each position request

  @override
  Future<bool> serviceEnabled() async {
    if (throwsOnService) throw UnsupportedError('no location API');
    return service;
  }

  @override
  Future<LocationPermission> checkPermission() async => permission;

  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    return permission = answer;
  }

  @override
  Future<Position> position({required bool precise, required Duration timeLimit}) async {
    asked.add(precise);
    if (precise ? !gpsWorks : !networkWorks) throw Exception('timed out');
    return Position(
      latitude: 45.42,
      longitude: -75.69,
      timestamp: DateTime.utc(2026, 11, 25),
      accuracy: precise ? 8 : 1500,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );
  }

  @override
  Future<bool> openLocationSettings() async => true;

  @override
  Future<bool> openAppSettings() async => true;

  @override
  FixSource sourceOf(Position position, {required bool precise}) => precise ? FixSource.gps : FixSource.network;

  /// How many positions [positions] gives before it ends.
  int streamed = 0;

  @override
  Stream<Position> positions({required Duration interval}) async* {
    for (var i = 0; i < streamed; i++) {
      yield await position(precise: true, timeLimit: interval);
    }
  }
}

/// Location is on when the attempt starts, and off by the time GPS gives up.
class _SwitchOffDuringFix extends _FakeDevice {
  @override
  Future<Position> position({required bool precise, required Duration timeLimit}) async {
    service = false;
    throw Exception('timed out');
  }
}

LocateProblem? problemOf(LocateResult r) => r is LocateFailed ? r.problem : null;
Fix? fixOf(LocateResult r) => r is Located ? r.fix : null;

void main() {
  late _FakeDevice device;
  late DateTime now;
  late DeviceLocator locator;

  setUp(() {
    device = _FakeDevice();
    now = DateTime.utc(2026, 11, 25, 9);
    locator = DeviceLocator(platform: device, clock: () => now);
  });

  test('a GPS fix is precise and remembered', () async {
    final fix = fixOf(await locator.gps())!;
    expect(fix.source, FixSource.gps);
    expect(fix.approximate, isFalse);
    expect(fix.at, const LatLng(45.42, -75.69));
    expect(fix.accuracyMeters, 8);
    expect(locator.last, same(fix));
    expect(device.asked, [true]);
  });

  test('location switched off is reported, not worked around', () async {
    device.service = false;
    expect(problemOf(await locator.gps()), LocateProblem.serviceOff);
    expect(device.asked, isEmpty, reason: 'no position is asked for with location off');
    expect(locator.last, isNull);
  });

  test('permission is asked once, and each refusal has its own problem', () async {
    device
      ..permission = LocationPermission.denied
      ..answer = LocationPermission.denied;
    expect(problemOf(await locator.gps()), LocateProblem.denied);
    expect(device.requests, 1);

    device
      ..permission = LocationPermission.denied
      ..answer = LocationPermission.deniedForever;
    expect(problemOf(await locator.gps()), LocateProblem.deniedForever);

    device
      ..permission = LocationPermission.denied
      ..answer = LocationPermission.whileInUse;
    expect(fixOf(await locator.gps()), isNotNull, reason: 'allowed on asking');
  });

  test('no GPS fix in time is noFix; the rough fallback is never automatic', () async {
    device.gpsWorks = false;
    expect(problemOf(await locator.gps()), LocateProblem.noFix);
    expect(device.asked, [true], reason: 'gps() must not quietly fall back to the network');
  });

  test('approximate tries rough sources (towers) before the system network location', () async {
    final towerFix = Fix(at: const LatLng(45.40, -75.70), accuracyMeters: 1800, source: FixSource.towers, time: now);
    locator
      ..addRoughSource(() async => throw Exception('no cell info'))
      ..addRoughSource(() async => null)
      ..addRoughSource(() async => towerFix);
    expect(fixOf(await locator.approximate()), same(towerFix));
    expect(device.asked, isEmpty, reason: 'the towers answered first');
  });

  test('approximate falls back to the network provider, marked as approximate', () async {
    final fix = fixOf(await locator.approximate())!;
    expect(fix.source, FixSource.network);
    expect(fix.approximate, isTrue);
    expect(device.asked, [false]);

    device.networkWorks = false;
    expect(problemOf(await locator.approximate()), LocateProblem.noFix);
  });

  test('location switched off while waiting for GPS is serviceOff, not noFix', () async {
    final switchingOff = _SwitchOffDuringFix();
    locator = DeviceLocator(platform: switchingOff, clock: () => now);
    expect(problemOf(await locator.gps()), LocateProblem.serviceOff);
  });

  test('a device without a location API is unsupported, not a crash', () async {
    device.throwsOnService = true;
    expect(problemOf(await locator.gps()), LocateProblem.unsupported);
  });

  test('recent() only offers a fix from the last two minutes', () async {
    await locator.gps();
    expect(locator.recent(), isNotNull);
    now = now.add(const Duration(minutes: 3));
    expect(locator.recent(), isNull);
    expect(locator.last, isNotNull, reason: 'the dot stays; only directions want it fresh');
  });

  test('follow() gives every position and moves the dot with each', () async {
    device.streamed = 3;
    var notified = 0;
    locator.addListener(() => notified++);
    final fixes = await locator.follow().toList();
    expect(fixes, hasLength(3));
    expect(fixes.every((f) => f.source == FixSource.gps), isTrue);
    expect(locator.last, same(fixes.last));
    expect(notified, 3);
  });

  test('follow() ends with the reason when location is off', () async {
    device.service = false;
    await expectLater(
      locator.follow(),
      emitsError(isA<LocateException>().having((e) => e.problem, 'problem', LocateProblem.serviceOff)),
    );
  });

  test('busy is true only while looking', () async {
    final seen = <bool>[];
    locator.addListener(() => seen.add(locator.busy));
    await locator.gps();
    expect(seen, [true, false]);
    expect(locator.busy, isFalse);
  });

  group('keeping an eye on where you are', () {
    late _FakeDevice device;
    late DateTime now;
    late DeviceLocator locator;
    setUp(() {
      device = _FakeDevice();
      now = DateTime(2026, 12, 23, 12);
      locator = DeviceLocator(platform: device, clock: () => now);
    });

    test('finds you without asking or showing that it looks', () async {
      final busy = <bool>[];
      locator.addListener(() => busy.add(locator.busy));
      await locator.keepFresh();
      expect(locator.last?.source, FixSource.gps);
      expect(busy, [false]);
      await locator.keepFresh();
      expect(device.asked, hasLength(1), reason: 'it still knows');
      now = now.add(const Duration(minutes: 6));
      await locator.keepFresh();
      expect(device.asked, hasLength(2));
    });

    test('knows whether you asked, or it looked by itself', () async {
      await locator.keepFresh();
      expect(locator.askedLately, isFalse);
      await locator.gps();
      expect(locator.askedLately, isTrue);
      now = now.add(const Duration(minutes: 11));
      expect(locator.askedLately, isFalse);
    });

    test('never asks for permission, and goes ahead once it is there', () async {
      device.permission = LocationPermission.denied;
      await locator.keepFresh();
      expect((device.requests, device.asked.length, locator.last), (0, 0, null));
      device.permission = LocationPermission.whileInUse;
      await locator.keepFresh();
      expect(locator.last, isNotNull);
    });

    test('takes a rough position over none, and rests after a failure', () async {
      device.gpsWorks = false;
      await locator.keepFresh();
      expect(locator.last?.source, FixSource.network);

      device.networkWorks = false;
      final lost = DeviceLocator(platform: device, clock: () => now);
      device.asked.clear();
      await lost.keepFresh();
      await lost.keepFresh();
      expect(device.asked, [true, false]);
      now = now.add(const Duration(minutes: 3));
      await lost.keepFresh();
      expect(device.asked, hasLength(4));
    });
  });
}

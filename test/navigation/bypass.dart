import 'dart:async';

import 'package:holdfast/location/locator.dart';
import 'package:latlong2/latlong.dart';

import '../routing/pack_builder.dart';

/// A main road with a way round the middle of it, about 5 km from end to end:
///
///               ┌── Side Road ──┐
///     start ── fork ─ Main St ─ join ── end
///
/// The Side Road is some minutes longer. With [bypass] off there is only the
/// Main St.
const start = LatLng(45, -75), end = LatLng(45, -74.94);
const fork = LatLng(45, -74.99), join = LatLng(45, -74.95);

/// On the Main St between the two.
const middle = LatLng(45, -74.97);

/// On the Side Road.
const beside = LatLng(45.006, -74.97);

PackBuilder town({bool bypass = true}) {
  final b = PackBuilder();
  final [s, f, j, e] = [
    for (final at in [start, fork, join, end]) b.vertex(at.latitude, at.longitude),
  ];
  b
    ..edge(s, f, name: 'Main St')
    ..edge(f, j, name: 'Main St', shape: const [LatLng(45, -74.98), middle, LatLng(45, -74.96)])
    ..edge(j, e, name: 'Main St');
  if (bypass) {
    b.edge(f, j, name: 'Side Road', shape: const [LatLng(45.006, -74.989), beside, LatLng(45.006, -74.951)]);
  }
  return b;
}

/// A device that is wherever the test puts it.
class TestRoad extends DeviceLocator {
  final _fixes = StreamController<Fix>.broadcast();
  LatLng here = start;
  Fix get _fix => Fix(at: here, accuracyMeters: 5, source: FixSource.gps, time: DateTime.now(), speedMps: _speed);

  double? _speed;

  void go(LatLng to, {double? speed}) {
    here = to;
    _speed = speed;
    _fixes.add(_fix);
  }

  @override
  Stream<Fix> follow({Duration interval = const Duration(seconds: 1), bool ask = true}) => _fixes.stream;

  @override
  Future<LocateResult> gps() async => Located(_fix);
}

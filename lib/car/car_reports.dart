/// Reporting from the car: two taps, and it is on the map where you were
/// when you saw it.
library;

import 'package:latlong2/latlong.dart';

import '../hazards/hazard.dart';
import '../placement/place_flow.dart';
import 'car_places.dart';

class CarReports {
  CarReports({required this.file, required this.takeBack, this.order = _usual});

  /// Puts a report on the map; null when it could not.
  final Future<Hazard?> Function(HazardType type, LatLng at) file;
  final Future<void> Function(String id) takeBack;

  /// The driver's own order, from Settings.
  final List<String> Function() order;
  static List<String> _usual() => const [];

  ({LatLng at, DateTime when})? _seen;
  String? _last;

  /// How long the page of kinds may be open before its place is too far back.
  static const _fresh = Duration(minutes: 1);

  /// The kinds for the car's page, for something seen at [at]. By the time one
  /// is picked, you have driven on. What must be placed on a map with care, as
  /// a detonation, is left to the phone.
  List<CarPlace> kinds(LatLng at, {DateTime? now}) {
    _seen = (at: at, when: now ?? DateTime.now());
    return [
      for (final (:type, :short, hint: _) in reportKinds(driving: true, order: order()))
        if (!needsPin(type)) (id: type.name, title: short, detail: '', icon: type.name),
    ];
  }

  /// Reports [kind], where the page was opened or else at [here]. False when
  /// it isn't on the map now.
  Future<bool> report(String kind, {required LatLng here, DateTime? now}) async {
    final type = HazardType.values.asNameMap()[kind];
    if (type == null || needsPin(type)) return false;
    final seen = _seen;
    _seen = null;
    final fresh = seen != null && (now ?? DateTime.now()).difference(seen.when) < _fresh;
    final hazard = await file(type, fresh ? seen.at : here);
    _last = hazard?.id;
    return hazard != null;
  }

  /// Takes back the last one.
  Future<void> undo() async {
    final id = _last;
    _last = null;
    if (id != null) await takeBack(id);
  }
}

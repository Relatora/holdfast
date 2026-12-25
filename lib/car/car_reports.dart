/// Reporting from the car: two taps, and it is on the map where you were
/// when you saw it. And taking one back, at once or later.
library;

import 'package:latlong2/latlong.dart';

import '../hazards/hazard.dart';
import '../home/home_deck.dart' show compassTo;
import '../placement/place_flow.dart';
import '../pois/poi.dart' show distanceMeters, formatDistance;
import 'car_places.dart';

class CarReports {
  CarReports({required this.file, required this.takeBack, this.mine = _none, this.order = _usual});

  /// Puts a report on the map; null when it could not.
  final Future<Hazard?> Function(HazardType type, LatLng at) file;

  /// Takes one back, and with [doubles] what else was reported of the same
  /// thing on that spot.
  final Future<void> Function(String id, {bool doubles}) takeBack;

  /// What this phone has on the map and can still take back, the latest first.
  final Iterable<Hazard> Function() mine;
  static Iterable<Hazard> _none() => const [];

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

  /// This phone's reports, for the car's page to take one back: by then you
  /// have driven on, so each says when it was, and how far from [here] if
  /// that is known.
  List<CarPlace> yours(LatLng? here, {required DateTime now}) => [
    for (final h in mine())
      (id: h.id, title: h.kindLabel, detail: [_ago(now.difference(h.reportedAt)), if (here != null) _where(here, h)].join(', '), icon: h.type.name),
  ];

  /// Takes back [id], long after it was made too. False when it is off the
  /// map already, or somebody else has seen it since.
  Future<bool> takeBackLater(String id) async {
    if (!mine().any((h) => h.id == id)) return false;
    if (_last == id) _last = null;
    await takeBack(id, doubles: true);
    return true;
  }

  static String _where(LatLng at, Hazard h) {
    final meters = distanceMeters(at.latitude, at.longitude, h.latitude, h.longitude);
    return meters < 50 ? 'where you are' : '${formatDistance(meters)} ${compassTo(at, LatLng(h.latitude, h.longitude))}';
  }

  static String _ago(Duration since) => switch (since) {
    _ when since.inMinutes < 1 => 'Just now',
    _ when since.inHours < 1 => '${since.inMinutes} min ago',
    _ when since.inDays < 1 => '${since.inHours} h ago',
    _ => '${since.inDays} d ago',
  };
}

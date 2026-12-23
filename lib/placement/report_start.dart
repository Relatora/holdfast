import 'package:latlong2/latlong.dart';

import '../location/locator.dart';

/// Which spot a report is about, for the panel to say in words.
enum ReportSpot {
  /// Where you are, or were when you pressed Report on the road.
  you,

  /// The spot on the map that was pressed.
  pressed,

  /// Under the pin, which still has to be put in place.
  pin,

  /// Where the arrow is in a previewed trip, which you aren't.
  preview,
}

/// Where a report starts.
///
/// Most reports are about what is in front of you. When the app knows where
/// that is, picking what it is says everything, and the report can go
/// ([quick]). When it has to guess, the pin has to be looked at first.
class ReportStart {
  const ReportStart(this.at, this.spot, {this.accuracy});

  final LatLng at;
  final ReportSpot spot;

  /// How far off [at] may be, in metres, when it is a position fix.
  final double? accuracy;

  /// Picking the kind is enough: nobody has to check the spot.
  bool get quick => spot == ReportSpot.you || spot == ReportSpot.pressed;

  /// Older than this, or rougher than [closeEnough], a fix is where to look
  /// and not where it happened.
  static const fresh = Duration(minutes: 2);
  static const closeEnough = 200.0;

  /// Where a report made on the map starts: at the spot that was [pressed],
  /// else where you are if that is on screen, else in the middle of the map
  /// you are looking at.
  factory ReportStart.onMap({
    required LatLng centre,
    required DateTime now,
    required bool Function(LatLng) inView,
    LatLng? pressed,
    Fix? fix,
  }) {
    if (pressed != null) return ReportStart(pressed, ReportSpot.pressed);
    if (fix == null || !inView(fix.at) || fix.accuracyMeters > 1000) return ReportStart(centre, ReportSpot.pin);
    final sure = now.difference(fix.time) <= fresh && fix.accuracyMeters <= closeEnough;
    return ReportStart(fix.at, sure ? ReportSpot.you : ReportSpot.pin, accuracy: fix.accuracyMeters);
  }
}

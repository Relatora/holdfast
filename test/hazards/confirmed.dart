import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_events.dart';
import 'package:latlong2/latlong.dart';

/// What comes in from others about something at [at]: first the report, then
/// the word of two more who are there, which confirms it.
List<HazardEvent> confirmed(HazardType type, LatLng at, {String id = 'seen'}) {
  final time = DateTime.now().toUtc();
  return [
    HazardEvent.report(
      '$id-report',
      Hazard(
        id: id,
        type: type,
        severity: HazardSeverity.high,
        latitude: at.latitude,
        longitude: at.longitude,
        reportedBy: 'somebody',
        reportedAt: time,
      ),
    ),
    for (final who in ['anna', 'ben'])
      HazardEvent.vote('$id-$who', id, HazardVote(deviceId: who, kind: VoteKind.confirm, at: time, distanceMeters: 100)),
  ];
}

/// The same two see that it is over.
List<HazardEvent> gone({String id = 'seen'}) => [
  for (final who in ['anna', 'ben'])
    HazardEvent.vote(
      '$id-$who-gone',
      id,
      HazardVote(deviceId: who, kind: VoteKind.clear, at: DateTime.now().toUtc(), distanceMeters: 100),
    ),
];

/// What the car's screen is told, as plain values for the platform channel.
///
/// The car draws its own map (see CarMap.kt), so it needs shapes rather
/// than pictures: the road you are on, the streets around it, the clouds,
/// and a few words. Lists of points travel as flat number lists, which the
/// channel copies in one piece.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:latlong2/latlong.dart';

import '../hazards/effects/danger_zone.dart';
import '../hazards/effects/spread.dart';
import '../hazards/hazard.dart';
import '../navigation/closing.dart';
import '../navigation/detour.dart';
import '../navigation/other_ways.dart';
import '../navigation/road_watch.dart';
import '../navigation/route_track.dart';
import '../pois/poi.dart' show formatDistance;
import '../outlook/outlook.dart';
import '../outlook/outlook_text.dart';
import '../pois/parking_price.dart';
import '../pois/poi.dart' show distanceMeters;
import '../routing/directions.dart';
import '../routing/road_signs.dart';
import '../routing/routing_graph.dart';
import '../traffic/road_traffic.dart';
import '../vehicle/vehicle.dart';
import '../voice/cues.dart' show DriveSound;
import 'car_theme.dart';

/// What you are doing, as far as the car is concerned.
enum CarMode { looking, guiding, offRoute, arrived }

/// Everything the car's screen shows at one moment, read from the phone's
/// own trip: the two screens can't disagree, because there is one trip.
class CarScene {
  const CarScene({
    required this.at,
    required this.known,
    required this.says,
    required this.hazards,
    required this.now,
    this.unconfirmed = const {},
    this.mine = const {},
    this.stopped = false,
    this.track,
    this.planned,
    this.progress,
    this.speedMps,
    this.over = false,
    this.sign,
    this.alert,
    this.ways = const [],
    this.detour,
    this.closing,
    this.clock,
    this.destination = '',
    this.preview = false,
    this.nightVision = false,
    this.theme = CarTheme.sunny,
    this.light = CarLight.car,
    this.trip,
    this.vehicle = Vehicle.car,
    this.paint = VehicleColor.amber,
  });

  /// Where the map is centred, and whether that is where you are.
  final LatLng at;
  final bool known;
  final Statement says;
  final List<Hazard> hazards;
  final DateTime now;

  /// The ids of those [hazards] that others have not confirmed, or dispute.
  final Set<String> unconfirmed;

  /// The ids of those you reported and can take back.
  final Set<String> mine;

  /// Standing still with no trip under way. The signs move only then: what
  /// moves on the screen draws the eye off the road.
  final bool stopped;

  /// The trip under way.
  final RouteTrack? track;

  /// The trip that has been worked out but not started.
  final RouteTrack? planned;
  final NavProgress? progress;
  final double? speedMps;
  final HazardAhead? alert;

  /// The other ways there, and the way round something that is offered now.
  final List<OtherWay> ways;
  final Detour? detour;

  /// Whether to go to a place that will be closed, and how times are written.
  final ClosingQuestion? closing;
  final String Function(DateTime)? clock;
  final String destination;
  final bool preview;
  final bool nightVision;
  final CarTheme theme;
  final CarLight light;

  /// Where the trip goes, as [carTrip] tells it.
  final Map<String, Object?>? trip;

  /// What moves along the road now, and its colour.
  final Vehicle vehicle;
  final VehicleColor paint;

  RouteTrack? get road => track ?? planned;

  /// Whether that has been faster than allowed for some seconds.
  final bool over;

  /// The stop sign, railway crossing or traffic lights you are about to come
  /// to.
  final SignAhead? sign;

  /// The limit posted where you are, and whether people go by miles there.
  SpeedLimit? get limit => mode == CarMode.guiding ? track?.limitAt(progress?.alongMeters ?? 0) : null;
  bool get inMiles => track?.milesAt(progress?.alongMeters ?? 0) ?? false;

  CarMode get mode => switch ((track, progress?.state)) {
    (null, _) => CarMode.looking,
    (_, NavState.offRoute) => CarMode.offRoute,
    (_, NavState.arrived) => CarMode.arrived,
    _ => CarMode.guiding,
  };
}


/// [points] as latitude, longitude, latitude, longitude…
Float64List flat(Iterable<LatLng> points) => Float64List.fromList([
  for (final p in points) ...[p.latitude, p.longitude],
]);

/// The part that changes as you move: sent with every position.
Map<String, Object?> carNow(CarScene s) {
  final progress = s.progress;
  Map<String, Object?>? step(TrackStep? t, double meters) =>
      t == null ? null : {'turn': t.step.turn.name, 'text': t.step.instruction, 'meters': meters};
  return {
    'mode': s.mode.name,
    'lat': (progress?.at ?? s.at).latitude,
    'lon': (progress?.at ?? s.at).longitude,
    'known': s.known || progress != null,
    'heading': progress?.heading ?? 0.0,
    'stopped': s.stopped,
    'kmh': s.speedMps == null ? null : (s.speedMps! * 3.6).round(),
    if (s.speedMps case final speed? when s.mode == CarMode.guiding || s.mode == CarMode.offRoute) ...{
      'speed': speedNumber(speed * 3.6, miles: s.inMiles),
      'unit': s.inMiles ? 'mph' : 'km/h',
      if (s.limit case final limit?) ...{
        'limit': limit.number,
        'over': s.over,
        'plate': LimitLook.at(limit, (progress?.at ?? s.at).latitude, (progress?.at ?? s.at).longitude) == LimitLook.plate,
      },
    },
    'state': s.says.state.name,
    'headline': s.says.headline,
    'detail': s.says.detail,
    'destination': s.destination,
    'preview': s.preview,
    'nightVision': s.nightVision,
    'theme': s.theme.name,
    'light': s.light.name,
    if (progress != null) ...{
      'along': progress.alongMeters,
      'leftMeters': progress.remainingMeters,
      'leftSeconds': progress.remaining.inSeconds,
      'arrives': s.now.add(progress.remaining).millisecondsSinceEpoch,
      'next': step(progress.next, progress.toNextMeters),
      if (progress.lanes.isNotEmpty)
        'lanes': [
          for (final lane in progress.lanes) ...[lane.arrows, lane.take],
        ],
      'then': step(
        progress.then,
        progress.next == null || progress.then == null ? 0 : progress.then!.alongMeters - progress.next!.alongMeters,
      ),
    },
    if (s.sign case final sign?) 'sign': {'kind': sign.sign.name, 'meters': sign.meters},
    if (s.detour case final detour?)
      'detour': {
        'id': detour.hazard.id,
        'title': detour.title,
        'meters': math.max(0.0, detour.atMeters - (progress?.alongMeters ?? 0)),
        'cost': detour.cost,
        'left': detour.left?.inMilliseconds,
      },
    if ((s.closing, s.clock) case (final closing?, final clock?))
      'closing': {
        'id': closing.askedAt.millisecondsSinceEpoch,
        'title': closing.closed.title,
        'detail': closing.closed.detail(now: s.now, clock: clock),
        'underWay': closing.underWay,
        'left': closing.left.inMilliseconds,
      },
    if (s.alert case final alert?)
      'alert': {'id': alert.hazard.id, 'title': alert.title, 'meters': alert.aheadMeters, 'asks': alert.asks},
  };
}

/// The road of the trip, sent once for each plan: the line, how far along
/// it each stop is, where the stops and the end are, and how far along the
/// signs are.
Map<String, Object?>? carRoute(RouteTrack? track) => track == null || track.points.isEmpty
    ? null
    : {
        'line': flat(track.points),
        'stops': Float64List.fromList([for (final stop in track.stops) stop.alongMeters]),
        for (final sign in RoadSign.values)
          sign.name: Float64List.fromList([
            for (final s in track.signs)
              if (s.sign == sign) s.alongMeters,
          ]),
        'places': flat([for (final stop in track.stops) track.pointAt(stop.alongMeters), track.points.last]),
      };

/// Where the road of the trip is slow: from, to and how slow, for each stretch.
Float64List carTraffic(Iterable<TrafficStretch> traffic) => Float64List.fromList([
  for (final s in traffic) ...[s.from, s.to, s.traffic.index.toDouble()],
]);

/// The other ways there: the line of each, how far down the road it turns off,
/// and what is written on it.
List<Map<String, Object?>> carWays(Iterable<OtherWay> ways) => [
  for (final way in ways)
    {
      'line': flat(way.line),
      'fork': way.forkMeters,
      'label': way.label,
    },
];

/// The places [track] calls at, for the car's list of them: those still
/// ahead of [along], with when you get there.
Map<String, Object?> carTrip(
  RouteTrack track, {
  required String destination,
  required DateTime now,
  required String Function(DateTime) clock,
  required DriveSound sound,
  double along = 0,
  Map<String, Object?>? parking,
}) {
  final from = track.timeAt(along);
  Map<String, Object?> place(String label, double at) => {
    'title': label,
    'detail': 'Arrive ${clock(now.add(track.timeAt(at) - from))}, ${formatDistance(at - along)}',
  };
  return {
    'places': [
      for (final stop in track.stops)
        if (stop.alongMeters > along) place(stop.label, stop.alongMeters),
      place(destination, track.length),
    ],
    'minutes': (track.timeAt(track.length) - from).inSeconds / 60,
    'distance': formatDistance(track.length - along),
    'arrive': clock(now.add(track.timeAt(track.length) - from)),
    'sound': sound.name,
    'parking': ?parking,
  };
}

/// Where the drive can end, before it starts: the door first, then the
/// parking around it by the length of the walk. Null when there is none.
Map<String, Object?>? carParking(Directions directions) {
  final options = directions.parking, parked = directions.parkedAt;
  if (options.isEmpty) return null;
  return {
    'title': parked == null ? 'Choose parking' : 'Parking picked',
    'detail': parked == null
        ? 'The closest is ${formatDistance(options.first.walkMeters)} from the door'
        : 'Then ${formatDistance(parked.walkMeters)} on foot to ${directions.doorLabel}',
    'choices': [
      {'title': 'At the door', 'detail': 'No walk', 'picked': parked == null},
      for (final option in options)
        {
          'title': option.lot.title,
          'detail': ['${formatDistance(option.walkMeters)} on foot', ?option.lot.parkingFactsShort?.inSentence].join(', '),
          'picked': option.lot.id == parked?.lot.id,
        },
    ],
  };
}

/// The hazards as shapes: the ground each one holds now, and the edge of
/// where it will be in an hour. The same sums as the phone's map.
List<Map<String, Object?>> carHazards(
  Iterable<Hazard> hazards, {
  required DateTime now,
  Set<String> unconfirmed = const {},
  Set<String> mine = const {},
}) => [
  for (final h in hazards)
    {
      'id': h.id,
      'kind': h.type.name, // Its picture and colour: HazardSigns.kt.
      // Yours says so, as a press on it takes it back; [mine] is its name then.
      if (mine.contains(h.id)) 'mine': h.kindLabel,
      'label': mine.contains(h.id)
          ? '${h.kindLabel}, yours'
          : h.isDemo || !unconfirmed.contains(h.id) ? h.kindLabel : '${h.type.label}, not confirmed',
      'confirmed': !unconfirmed.contains(h.id),
      'lat': h.latitude,
      'lon': h.longitude,
      // Wide enough for every place it was reported at.
      'radius': h.everywhere
          .map((at) => distanceMeters(h.latitude, h.longitude, at.latitude, at.longitude) + dangerZoneMeters(at))
          .reduce(math.max),
      'cloud': flat(plumeAfter(h, math.max(0, hoursSinceStart(h, now)))?.outline ?? const []),
      'soon': flat(plumeAfter(h, math.max(0, hoursSinceStart(h, now)) + 1)?.outline ?? const []),
    },
];

/// How far around you the car's map has every street, and the main roads.
const carStreetMeters = 2500.0, carRoadMeters = 9000.0;

/// How far you can go before it needs new ones.
const carStreetsEvery = 900.0;

/// The streets around [center] from the downloaded directions data, main
/// roads further out than side streets, as lines and where each one ends.
Map<String, Object?> carStreets(RoutingGraph graph, LatLng center) {
  final lines = {for (final level in _Level.values) level: (points: <double>[], ends: <int>[])};
  final names = <String, ({LatLng at, double meters})>{};
  final perLon = math.cos(center.latitudeInRad);
  final lat = (center.latitude * 1e6).round(), lon = (center.longitude * 1e6).round();
  bool near(int vertex, double meters) {
    final reach = meters / 111320 * 1e6;
    return (graph.vertexLat[vertex] - lat).abs() < reach && (graph.vertexLon[vertex] - lon).abs() * perLon < reach;
  }

  for (var e = 0; e < graph.edgeCount; e++) {
    final level = _Level.of(graph.classOf(e));
    if (level == null) continue;
    final reach = level == _Level.street ? carStreetMeters : carRoadMeters;
    if (!near(graph.edgeFrom[e], reach) && !near(graph.edgeTo[e], reach)) continue;
    final shape = graph.shape(e);
    final (:points, :ends) = lines[level]!;
    for (final p in shape) {
      points
        ..add(p.latitude)
        ..add(p.longitude);
    }
    ends.add(points.length ~/ 2);
    // One name a road, on the stretch nearest to you that has room for it.
    final name = graph.nameOf(e);
    if (name != null && level != _Level.street && graph.lengthMeters(e) > 60) {
      final middle = shape[shape.length ~/ 2 - 1], next = shape[shape.length ~/ 2];
      final at = LatLng((middle.latitude + next.latitude) / 2, (middle.longitude + next.longitude) / 2);
      final meters = distanceMeters(center.latitude, center.longitude, at.latitude, at.longitude);
      if (meters < (names[name]?.meters ?? double.infinity)) names[name] = (at: at, meters: meters);
    }
  }
  final nearest = names.entries.toList()..sort((a, b) => a.value.meters.compareTo(b.value.meters));
  return {
    for (final MapEntry(key: level, value: (:points, :ends)) in lines.entries)
      level.name: {'points': Float64List.fromList(points), 'ends': Int32List.fromList(ends)},
    'names': [
      for (final MapEntry(:key, :value) in nearest.take(60))
        {'name': key, 'lat': value.at.latitude, 'lon': value.at.longitude},
    ],
  };
}

/// How a road is drawn in the car.
enum _Level {
  street,
  road,
  highway;

  /// Null for what a car can't use: it would only clutter the map.
  static _Level? of(RoadClass road) => switch (road) {
    RoadClass.motorway || RoadClass.trunk || RoadClass.motorwayLink || RoadClass.trunkLink => highway,
    RoadClass.primary ||
    RoadClass.secondary ||
    RoadClass.tertiary ||
    RoadClass.primaryLink ||
    RoadClass.secondaryLink ||
    RoadClass.tertiaryLink => _Level.road,
    RoadClass.unclassified || RoadClass.residential || RoadClass.livingStreet || RoadClass.road => street,
    _ => null,
  };
}

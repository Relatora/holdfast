/// Records what the phone sends a car, for the Android tests to play back:
///
///     flutter test tool/record_car_test.dart
///
/// The messages are the real ones, made by the real code from the real
/// streets and water of Sarnia, and written the way the platform channel writes them.
/// So the two halves are tested against each other, and the pictures of the
/// car's map (see CarMapTest.kt) are of a real place.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/car/car_frame.dart';
import 'package:holdfast/voice/cues.dart' show DriveSound;
import 'package:holdfast/car/car_text.dart';
import 'package:holdfast/car/car_vehicle.dart';
import 'package:holdfast/car/car_water.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/map/resilient_tile_provider.dart';
import 'package:holdfast/navigation/drive_answer.dart';
import 'package:holdfast/navigation/other_ways.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/pois/poi.dart' show formatDistance;
import 'package:holdfast/routing/directions.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:holdfast/routing/trip_stops.dart';
import 'package:latlong2/latlong.dart';

void main() {
  test('records', () async {
    final pack = File('regions/sarnia.routing.bin'), basemap = File('regions/sarnia.pmtiles');
    if (!pack.existsSync() || !basemap.existsSync()) return markTestSkipped('needs a map of Sarnia in regions/');
    final graph = RoutingGraph.decode(pack.readAsBytesSync());
    final tiles = await PmTilesTileArchive.open(basemap.path);
    // Any day will do, as long as it is the same one each time.
    final now = DateTime.utc(2026, 6, 1, 18);
    String clock(DateTime t) => '${t.hour % 12}:${t.minute.toString().padLeft(2, '0')} PM';
    const home = LatLng(42.9700, -82.3950), away = LatLng(42.9870, -82.3000);
    final spill = Hazard(
      id: 'spill',
      type: HazardType.chemicalSpill,
      severity: HazardSeverity.high,
      latitude: 42.9560,
      longitude: -82.4030,
      reportedBy: 'a',
      reportedAt: now.subtract(const Duration(minutes: 12)),
      details: hazardDetails(wind: const Wind(fromDegrees: 215, speedKmh: 6)),
    );
    final wires = Hazard(
      id: 'wires',
      type: HazardType.powerLines,
      severity: HazardSeverity.moderate,
      latitude: 0,
      longitude: 0,
      reportedBy: 'a',
      reportedAt: now,
    );

    Future<void> record(String name, CarScene scene) async {
      final out = BytesBuilder();
      void add(String method, Object? arguments) {
        final message = const StandardMethodCodec().encodeMethodCall(MethodCall(method, arguments));
        out
          ..add((ByteData(4)..setInt32(0, message.lengthInBytes)).buffer.asUint8List())
          ..add(message.buffer.asUint8List(message.offsetInBytes, message.lengthInBytes));
      }

      add('attached', null);
      add('route', carRoute(scene.road));
      add('trip', scene.trip);
      add('vehicle', carVehicle(scene.vehicle, scene.paint.color));
      add('hazards', carHazards(scene.hazards, now: scene.now, unconfirmed: scene.unconfirmed));
      add('ways', carWays(scene.ways));
      add('now', carNow(scene));
      final at = scene.progress?.at ?? scene.at;
      add('streets', carStreets(graph, at));
      add('water', await carWater(tiles, waterTilesAround(at)));
      File('android/app/src/test/resources/car/$name.bin')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(out.takeBytes());
    }

    await record(
      'looking',
      CarScene(
        at: home,
        known: true,
        says: describeForCar(outlookFor(home, [spill], now: now), clock: clock),
        hazards: [spill],
        now: now,
      ),
    );

    final plan = Router(graph).plan(home, away, TravelMode.car, avoid: avoidAreas([spill]));
    final track = RouteTrack(plan);
    final downed = track.pointAt(1500);
    final hazards = [
      spill,
      Hazard(
        id: wires.id,
        type: wires.type,
        severity: wires.severity,
        latitude: downed.latitude,
        longitude: downed.longitude,
        reportedBy: 'a',
        reportedAt: now,
      ),
    ];
    final progress = NavTracker(track).update(track.pointAt(1100), hazards: hazards);
    await record(
      'guiding',
      CarScene(
        at: progress.at,
        known: true,
        says: describeDrive(
          RoadCheck(track, hazards, now: now),
          along: progress.alongMeters,
          now: now,
          destination: 'Fire Station 4',
          arrived: false,
          clock: clock,
          distance: formatDistance,
        ),
        hazards: hazards,
        now: now,
        // One of each: the wires are confirmed, the spill is not.
        unconfirmed: {spill.id},
        track: track,
        progress: progress,
        speedMps: 13.4,
        alert: progress.hazards.firstOrNull,
        ways: [
          for (final way in Router(graph).ways(
            progress.at,
            away,
            TravelMode.car,
            heading: progress.heading,
            avoid: avoidAreas([spill]),
          ))
            ?OtherWay.beside(track, way, along: progress.alongMeters),
        ],
        destination: 'Fire Station 4',
        trip: carTrip(
          track,
          destination: 'Fire Station 4',
          along: progress.alongMeters,
          now: now,
          clock: clock,
          sound: DriveSound.voice,
        ),
      ),
    );

    // Looked at before setting off, with a stop on the way.
    const market = LatLng(42.9750, -82.3400);
    final router = Router(graph);
    final both = RouteTrack(
      joinParts([router.plan(home, market, TravelMode.car), router.plan(market, away, TravelMode.car)], ['Market']),
    );
    await record(
      'planned',
      CarScene(
        at: home,
        known: true,
        says: describeForCar(outlookFor(home, [spill], now: now), clock: clock),
        hazards: [spill],
        now: now,
        planned: both,
        trip: carTrip(both, destination: 'Fire Station 4', now: now, clock: clock, sound: DriveSound.voice),
      ),
    );
  });
}

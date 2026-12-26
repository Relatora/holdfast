import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/navigation/drive_controller.dart';
import 'package:holdfast/navigation/other_ways.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/routing/road_signs.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/traffic/road_cells.dart';
import 'package:holdfast/traffic/road_traffic.dart';
import 'package:holdfast/traffic/shared_speeds.dart';
import 'package:holdfast/traffic/speed_sharer.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

import '../navigation/bypass.dart' as bypass;
import '../routing/router_test.dart' show routerFor;

/// A road through [points] at [kmh], as one leg.
RouteTrack _road(List<LatLng> points, double kmh, {List<(int, RoadSign)> signs = const [], TravelMode mode = TravelMode.car}) {
  final meters = [for (var i = 1; i < points.length; i++) const Distance().distance(points[i - 1], points[i])]
      .fold(0.0, (a, b) => a + b);
  return RouteTrack(
    RoutePlan(
      mode: mode,
      legs: [
        RouteLeg(
          kind: mode == TravelMode.car ? LegKind.car : LegKind.walk,
          points: points,
          meters: meters,
          duration: Duration(milliseconds: (meters / kmh * 3600).round()),
          signs: signs,
          steps: [
            RouteStep(instruction: 'Head off', meters: meters, turn: Turn.start, at: points.first),
            RouteStep(instruction: 'Arrive', meters: 0, turn: Turn.arrive, at: points.last),
          ],
        ),
      ],
    ),
  );
}

const _west = LatLng(45.0021, -75.05), _east = LatLng(45.0021, -74.95);

void main() {
  group('a stretch of road', () {
    Map<String, RoadCell> named(RouteTrack track) => {for (final c in roadCells(track)) '${c.square} ${c.road}': c};

    test('has the same name on every phone, wherever the trip began and however its map is cut', () {
      final long = named(_road(const [_west, _east], 54));
      final cut = named(
        _road([const LatLng(45.0021, -75.02), for (var i = 1; i < 40; i++) LatLng(45.0021, -75.02 + i * 0.0015)], 54.4),
      );
      expect(long, isNotEmpty);
      expect(cut, isNotEmpty);
      expect(long.keys, containsAll(cut.keys));
      for (final name in cut.keys) {
        expect(cut[name]!.length, closeTo(long[name]!.length, 45));
      }
    });

    test('has that name too when the road leads halfway between two directions', () {
      for (final heading in [22.5, 67.5, 112.4, 202.6]) {
        const from = LatLng(45.0021, -75.05);
        final road = [for (var m = 0; m <= 8000; m += 400) const Distance().offset(from, m, heading)];
        final all = named(_road(road, 54));
        for (var start = 0; start < 400; start += 7) {
          final trip = named(_road([const Distance().offset(from, start, heading), ...road.skip(1)], 54));
          expect(all.keys, containsAll(trip.keys), reason: '$heading from $start m');
        }
      }
    });

    test('has another on the way back, and on the motorway beside it', () {
      final there = named(_road(const [_west, _east], 54)).keys.toSet();
      expect(there.intersection(named(_road(const [_east, _west], 54)).keys.toSet()), isEmpty);
      expect(there.intersection(named(_road(const [_west, _east], 90)).keys.toSet()), isEmpty);
    });

    test('is some hundred metres long anywhere on Earth, also across the date line', () {
      for (final at in const [LatLng(0.001, 10), LatLng(60.17, 24.9), LatLng(-33.9, 151.2), LatLng(-17.0, 179.98)]) {
        final to = const Distance().offset(at, 6000, 100);
        final cells = roadCells(_road([at, to], 54));
        expect(cells.length, inInclusiveRange(8, 16), reason: '$at');
        for (final c in cells) {
          expect(c.length, inInclusiveRange(150, 800));
          expect(c.square, matches(RegExp(r'^-?\d{1,2},-?\d{1,3}$')));
          expect(c.road, matches(RegExp(r'^[0-9a-z./-]{1,40}$')));
        }
      }
    });
  });

  group('your own drive', () {
    late bypass.TestRoad road;
    late DriveController drive;
    late DateTime now;
    late bool agreed;
    late List<(RoadCell, double)> told;

    void begin(RouteTrack track, {DriveSource source = DriveSource.device}) {
      now = DateTime.utc(2026, 12, 26, 8);
      agreed = true;
      told = [];
      road = bypass.TestRoad();
      drive = DriveController(locator: road);
      addTearDown(drive.dispose);
      final sharer = SpeedSharer(
        drive: drive,
        agreed: () => agreed,
        tell: (cell, pace) => told.add((cell, pace)),
        clock: () => now,
      );
      drive.addListener(sharer.update);
      drive.start(track.plan, source: source);
    }

    /// Drives [track] with a position each second, at the speed [kmh] says
    /// for each place.
    Future<void> go(RouteTrack track, double Function(double along) kmh) async {
      var along = 0.0;
      for (var i = 0; i < 6000 && along < track.length; i++) {
        final speed = kmh(along) / 3.6;
        road.go(track.pointAt(along), speed: speed);
        await Future<void>.delayed(Duration.zero);
        along += speed;
        now = now.add(const Duration(seconds: 1));
      }
    }

    test('tells how fast each stretch went', () async {
      final track = _road(const [_west, _east], 54);
      begin(track);
      await go(track, (along) => along < 4000 ? 54 : 13.5);
      final cells = roadCells(track);
      expect(told.length, greaterThan(8));
      for (final (cell, pace) in told) {
        if (cell.to < 4000) expect(pace, closeTo(1, 0.1));
        if (cell.from > 4000) expect(pace, closeTo(0.25, 0.04));
      }
      // Nothing of where it began and ended.
      expect(told.every((t) => t.$1.from >= 500 && t.$1.to <= track.length - 500), isTrue);
      expect(cells.length - told.map((t) => t.$1.road).toSet().length, inInclusiveRange(1, 4));
    });

    test('a jam is told while you stand in it, and a red light is not one', () async {
      final track = _road([_west, const LatLng(45.0021, -75.0), _east], 54, signs: [(1, RoadSign.light)]);
      final light = track.signs.single.alongMeters;
      begin(track);
      var wait = 40;
      await go(track, (along) => along > light - 40 && along < light && wait-- > 0 ? 0 : 54);
      expect(told, isNotEmpty);
      expect(told.every((t) => t.$2 > 0.75), isTrue, reason: '$told');

      begin(track);
      wait = 400;
      await go(track, (along) => along > light + 400 && wait-- > 0 ? 0 : 54);
      final bad = told.where((t) => t.$2 < standingPace).toList();
      expect(bad.length, greaterThanOrEqualTo(3), reason: 'every two minutes');
      expect({for (final (cell, _) in bad) cell.road}, hasLength(1));
    });

    test('nothing is told without a yes, of a preview, on foot, or after losing sight of you', () async {
      final track = _road(const [_west, _east], 54);
      begin(track);
      agreed = false;
      await go(track, (_) => 54);
      expect(told, isEmpty);

      begin(track, source: DriveSource.preview);
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      drive.stop();
      expect(told, isEmpty);

      final walk = _road(const [_west, _east], 54, mode: TravelMode.walk);
      begin(walk);
      await go(walk, (_) => 54);
      expect(told, isEmpty);

      // A tunnel for a minute, in the middle of a cell.
      begin(track);
      var gone = false;
      await go(track, (along) {
        if (!gone && along > 2000) {
          gone = true;
          now = now.add(const Duration(minutes: 5));
        }
        return 54;
      });
      expect(told, isNotEmpty);
      expect(told.every((t) => t.$2 > 0.8), isTrue);
    });
  });

  group('everybody\'s speeds', () {
    final track = _road(const [_west, _east], 54);
    final cells = roadCells(track);
    late DateTime now;
    late NetworkGate gate;
    late List<http.Request> asked;
    late Map<String, Map<String, double>> slow;
    late int status;

    SharedSpeeds speeds() {
      now = DateTime.utc(2026, 12, 26, 8);
      gate = NetworkGate();
      asked = [];
      slow = {};
      status = 200;
      final speeds = SharedSpeeds(
        gate: gate,
        server: 'http://test',
        clock: () => now,
        client: MockClient((r) async {
          asked.add(r);
          return http.Response(jsonEncode({'slow': slow}), status);
        }),
      );
      return speeds;
    }

    Future<void> answer() => Future<void>.delayed(const Duration(milliseconds: 5));

    test('colour the road, make it take longer, and are gone when nobody says so any more', () async {
      final shared = speeds();
      final traffic = RoadTraffic(hazards: () => const [], speeds: shared, clock: () => now);
      addTearDown(traffic.dispose);
      addTearDown(shared.dispose);
      final jam = cells[4], slowish = cells[5];
      slow = {
        jam.square: {jam.road: 0.2, slowish.road: 0.5, cells[8].road: 0.65, 'somewhere/else': 0.1},
      };
      final usual = track.totalSeconds;
      expect(traffic.on(track), isEmpty, reason: 'not known yet');
      await answer();
      final [first, second] = traffic.on(track);
      expect((first.traffic, second.traffic), (Traffic.standing, Traffic.slow));
      expect((first.from, first.to, second.to), (jam.from, jam.to, slowish.to));
      final longer = jam.length / 15 * 4 + slowish.length / 15;
      expect(track.totalSeconds - usual, closeTo(longer, 2));
      expect(asked.single.url.toString(), startsWith('http://test/v1/traffic?in='));
      expect(asked.single.url.queryParameters['in'], '45,-76_45,-75');

      // The same view asks again after some minutes, not at every look.
      traffic.on(track);
      expect(asked, hasLength(1));
      slow = {};
      now = now.add(shared.every);
      traffic.on(track);
      await answer();
      expect(asked, hasLength(2));
      expect(traffic.on(track), isEmpty);
      expect(track.totalSeconds, usual);
    });

    test('from before the connection went don\'t count for long, and offline nothing is sent', () async {
      final shared = speeds();
      addTearDown(shared.dispose);
      slow = {
        cells[4].square: {cells[4].road: 0.2},
      };
      shared.want([cells[4].square]);
      await answer();
      expect(shared.paceOf(cells[4]), 0.2);
      gate.online = false;
      now = now.add(const Duration(minutes: 5));
      shared.want([cells[4].square]);
      await shared.tell(cells[4], 1);
      expect(asked, hasLength(1));
      expect(shared.paceOf(cells[4]), 0.2);
      now = now.add(const Duration(minutes: 6));
      expect(shared.paceOf(cells[4]), isNull);
    });

    test('a server that doesn\'t know it is not asked over and over', () async {
      final shared = speeds();
      addTearDown(shared.dispose);
      status = 404;
      for (var i = 0; i < 5; i++) {
        shared.want(['45,-76']);
        await answer();
      }
      expect(asked, hasLength(1));
      expect(shared.paceOf(cells[4]), isNull);
    });

    test('yours is sent as one stretch, with nothing else', () async {
      final shared = speeds();
      addTearDown(shared.dispose);
      await shared.tell(cells[4], 0.256);
      expect(jsonDecode(asked.single.body), {'in': cells[4].square, 'road': cells[4].road, 'pace': 0.26});
    });
  });

  test('a way round a jam counts what it spares you', () {
    final router = routerFor(bypass.town());
    final now = RouteTrack(router.plan(bypass.start, bypass.end, TravelMode.car));
    final side = router.ways(bypass.start, bypass.end, TravelMode.car).last;
    final way = OtherWay.beside(now, side, along: 0)!, usual = way.extra;
    final middle = now.passes(bypass.middle, 40).single;
    now.traffic = [TrafficStretch(middle - 300, middle + 300, Traffic.standing, extra: 600)];
    expect(way.extra, usual - const Duration(minutes: 10));
    // It is no use when that is where everybody goes.
    final there = way.track.passes(bypass.beside, 40).single;
    way.track.traffic = [TrafficStretch(there - 200, there + 200, Traffic.slow, extra: 900)];
    expect(way.extra, usual + const Duration(minutes: 5));
    way.track.traffic = const [];
    // Before they part, both stand in it.
    now.traffic = const [TrafficStretch(0, 300, Traffic.standing, extra: 600)];
    expect(way.extra, usual);
  });
}

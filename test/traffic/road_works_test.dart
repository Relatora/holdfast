import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/navigation/route_track.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/traffic/road_traffic.dart';
import 'package:holdfast/traffic/road_works.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

import '../navigation/bypass.dart' as bypass;
import '../routing/router_test.dart' show routerFor;

void main() {
  // Main St runs from west to east along 45 degrees north.
  final track = RouteTrack(routerFor(bypass.town(bypass: false)).plan(bypass.start, bypass.end, TravelMode.car));
  final places = RoadPlaces(track);

  RoadWork work(List<LatLng> line, {bool closed = false, bool both = false, DateTime? to}) =>
      RoadWork(line: line, by: 'Test DOT', closed: closed, both: both, to: to);

  /// Drawn some ten metres off, as two maps are.
  const west = LatLng(45.0001, -74.98), east = LatLng(45.0001, -74.97);

  test('they are where the agency\'s line is the road of the trip, in your direction', () {
    final [found] = places.where(work(const [west, east], closed: true));
    expect((found.traffic, found.by), (Traffic.closed, 'Test DOT'));
    expect(found.length, closeTo(788, 45));
    expect(track.pointAt(found.from).longitude, closeTo(-74.98, 0.0004));
    expect(places.where(work(const [east, west])), isEmpty, reason: 'the other side of the road');
    expect(places.where(work(const [east, west], both: true)).single.traffic, Traffic.works);
  });

  test('a road that crosses, runs beside it or is somewhere else is not this one', () {
    expect(places.where(work(const [LatLng(44.99, -74.98), LatLng(45.01, -74.98)], both: true)), isEmpty);
    expect(places.where(work(const [LatLng(45.0005, -74.98), LatLng(45.0005, -74.97)], both: true)), isEmpty);
    expect(places.where(work(const [LatLng(46, -74.98), LatLng(46, -74.97)], both: true)), isEmpty);
  });

  test('a short bridge counts, and what is walked does not', () {
    const bridge = [LatLng(45, -74.98), LatLng(45, -74.9794)];
    expect(places.where(work(bridge, closed: true)), hasLength(1));
    final walk = RouteTrack(routerFor(bypass.town(bypass: false)).plan(bypass.start, bypass.end, TravelMode.walk));
    expect(RoadPlaces(walk).where(work(const [west, east], both: true)), isEmpty);
  });

  test('the server\'s are on the road until they are over, and stay without a network', () async {
    var now = DateTime.utc(2026, 12, 26, 8);
    final gate = NetworkGate();
    final works = RoadWorks(
      gate: gate,
      server: 'http://test',
      clock: () => now,
      client: MockClient((r) async {
        expect(r.url.path, '/v1/roadworks');
        final closed = {
          'closed': true,
          'line': [
            [45.0001, -74.98],
            [45.0001, -74.97],
          ],
          'by': 'Test DOT',
          'to': '2026-12-26T12:00:00Z',
        };
        return http.Response(
          jsonEncode({
            'works': {
              '45,-75': [
                closed,
                {'line': 'nonsense', 'by': 'Test DOT'},
              ],
            },
          }),
          200,
        );
      }),
    );
    final traffic = RoadTraffic(hazards: () => const [], works: works, clock: () => now);
    addTearDown(traffic.dispose);
    addTearDown(works.dispose);
    final road = RouteTrack(track.plan);
    expect(traffic.on(road), isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(traffic.on(road).single.traffic, Traffic.closed);
    expect(trafficOnTheWay(road.traffic), matches(r'^Road closed on \d+ m of the way\.$'));
    gate.online = false;
    now = now.add(const Duration(hours: 3));
    expect(traffic.on(road), hasLength(1));
    now = now.add(const Duration(hours: 2));
    expect(traffic.on(road), isEmpty);
  });
}

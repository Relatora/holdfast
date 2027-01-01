import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/placement/address_search.dart';
import 'package:holdfast/regions/region_files.dart' show readSource;
import 'package:holdfast/routing/area_streets.dart';
import 'package:holdfast/routing/lanes.dart';
import 'package:holdfast/routing/road_kinds.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/routing/routing_graph.dart';
import 'package:holdfast/routing/streets_file.dart';
import 'package:holdfast/routing/trip_streets.dart';
import 'package:latlong2/latlong.dart';

import 'pack_builder.dart';

/// Two squares side by side, 9-454-201 and 9-455-201, with a main road that
/// crosses from one into the other at a junction both have. Its number is
/// larger than 32 bits, as those of OpenStreetMap are.
const _joint = 12345678901;
const _west = '9-454-201', _east = '9-455-201';
const _start = LatLng(35.70, 139.30), _middle = LatLng(35.70, 139.921875), _end = LatLng(35.70, 140.40);

Map<String, Uint8List> _squares({bool sideRoadOnly = false}) {
  final kind = sideRoadOnly ? RoadClass.unclassified : RoadClass.primary;
  final west = PackBuilder()..shared = {};
  final a = west.vertex(_start.latitude, _start.longitude);
  final halfway = west.vertex(35.70, 139.60);
  final joint = west.vertex(_middle.latitude, _middle.longitude);
  // A side street at the start, and one that is far from both ends.
  west.edge(a, west.vertex(35.71, 139.30), name: 'Start Lane');
  west.edge(halfway, west.vertex(35.71, 139.60), name: 'Halfway Lane');
  west
    ..edge(a, halfway, cls: kind, name: 'Main Road')
    ..edge(halfway, joint, cls: kind, name: 'Main Road')
    ..shared![joint] = _joint;

  final east = PackBuilder()..shared = {};
  final b = east.vertex(_end.latitude, _end.longitude);
  // Its number there is another one.
  final same = east.vertex(_middle.latitude, _middle.longitude);
  east
    ..edge(same, b, cls: kind, name: 'Main Road')
    ..edge(b, east.vertex(35.71, 140.40), name: 'End Lane')
    ..shared![same] = _joint;
  return {_west: west.build(), _east: east.build()};
}

void main() {
  TripStreets join(Map<String, Uint8List> files, {StreetLimits limits = const StreetLimits()}) =>
      TripStreets.join([...files.keys], (id) => files[id], [_start, _end], limits: limits);

  /// Nothing is small enough to keep whole, and only 4 km around each end is
  /// kept in full.
  const tight = StreetLimits(whole: 0, around: 0);

  test('squares are joined where they have the same junction', () {
    final trip = join(_squares());
    expect(trip.whole, isTrue);
    expect(trip.graph.vertexCount, 7, reason: 'the junction on the edge is one, not two');
    final plan = Router(trip.graph).plan(_start, _end, TravelMode.car);
    expect(plan.meters, closeTo(const Distance().distance(_start, _end), 500));
    expect(
      plan.steps.map((s) => s.instruction),
      ['Head east on Main Road', 'Arrive at your destination'],
      reason: 'one road, also by name',
    );
  });

  test('a square alone reads like any map', () {
    final graph = RoutingGraph.decode(_squares()[_west]!);
    expect(graph.edgeCount, 4);
    expect(graph.names, contains('Main Road'));
  });

  test('of a long trip it keeps the streets at the ends, and between them the main roads', () {
    final trip = join(_squares(), limits: tight);
    expect(trip.whole, isFalse);
    expect(trip.graph.names, unorderedEquals(['Start Lane', 'Main Road', 'End Lane']));
    expect(trip.hasAllAround(_start), isTrue);
    expect(trip.hasAllAround(const LatLng(35.70, 139.60)), isFalse);
    expect(Router(trip.graph).plan(_start, _end, TravelMode.car).legs, hasLength(1));
  });

  test('side roads in between are for when the main ones lead nowhere', () {
    final files = _squares(sideRoadOnly: true);
    Router router(StreetLimits limits) => Router(join(files, limits: limits).graph);
    expect(() => router(tight).plan(_start, _end, TravelMode.car), throwsA(isA<NoRouteException>()));
    const wider = StreetLimits(whole: 0, around: 0, sideRoads: true);
    expect(router(wider).plan(_start, _end, TravelMode.car).meters, greaterThan(90000));
  });

  test('for a train it keeps the paths between stations that are close together', () {
    final p = PackBuilder()..shared = {};
    final path = p.vertex(35.70, 139.60), other = p.vertex(35.703, 139.60);
    p
      ..edge(path, other, cls: RoadClass.footway, name: 'Between Stations')
      ..edge(p.vertex(35.70, 139.70), p.vertex(35.703, 139.70), cls: RoadClass.footway, name: 'Lonely Path')
      ..station('One', 35.70, 139.60)
      ..station('Other', 35.703, 139.60)
      ..station('Lonely', 35.70, 139.70);
    final files = {..._squares(), _west: p.build()};
    expect(join(files, limits: tight).graph.names, isNot(contains('Between Stations')));
    final trip = join(files, limits: const StreetLimits(whole: 0, around: 0, changes: true));
    expect(trip.changes, isTrue);
    expect(trip.graph.names, contains('Between Stations'));
    expect(trip.graph.names, isNot(contains('Lonely Path')));
  });

  test('squares that are out of the way are not read', () {
    final files = {..._squares(), '9-460-201': Uint8List(0)};
    final read = <String>{};
    final trip = TripStreets.join([...files.keys], (id) {
      read.add(id);
      return files[id];
    }, [_start, _end]);
    expect(read, {_west, _east});
    expect(trip.whole, isFalse);
    expect(trip.hasAllAround(_end), isTrue);
    expect(trip.hasAllAround(const LatLng(35.7, 144)), isFalse, reason: 'that is in the one left out');
  });

  test('a square that is gone, or broken, is not taken for an empty one', () {
    final files = _squares();
    final trip = TripStreets.join([_west, _east], (id) => id == _west ? files[id] : null, [_start, _end]);
    expect(trip.graph.edgeCount, 4);
    files[_east] = Uint8List.fromList([1, 2, 3, 4, 5]);
    expect(() => join(files), throwsA(isA<RoutingFormatException>()));
    files[_east] = Uint8List.sublistView(_squares()[_east]!, 0, 40);
    expect(() => join(files), throwsA(isA<RoutingFormatException>()));
  });

  test('an area reads its files in the background, for trips and for names', () async {
    final folder = Directory.systemTemp.createTempSync('holdfast');
    addTearDown(() => folder.deleteSync(recursive: true));
    final sources = {
      for (final MapEntry(key: id, value: bytes) in _squares().entries)
        id: (File('${folder.path}/$id.bin')..writeAsBytesSync(bytes)).path,
    };
    final area = AreaStreets(sources);
    expect(Router((await area.between([_start, _end])).graph).plan(_start, _end, TravelMode.car).legs, hasLength(1));
    expect((await area.search('end lane', near: _start)).single.title, 'End Lane');
    expect(area.covers(const LatLng(35.70, 140.72)), isFalse, reason: 'further than a road would run on');
    expect(area.covers(_middle), isTrue);
    // A square whose file is gone is left out.
    expect((await const AreaStreets({_west: 'nowhere'}).between([_start])).graph.edgeCount, 0);
  });

  test('a country has its squares in one file', () async {
    final folder = Directory.systemTemp.createTempSync('holdfast');
    addTearDown(() => folder.deleteSync(recursive: true));
    final packs = _squares();
    final ids = [_west, _east];
    final head = BytesBuilder()..add('HFSQ\x01'.codeUnits);
    void number(int v) => head.add([for (var i = 0; i < 4; i++) v >> (8 * i) & 0xff]);
    number(ids.length);
    var at = 9 + 20 * ids.length;
    for (final id in ids) {
      final [_, x, y] = id.split('-').map(int.parse).toList();
      [x, y, at, 0, packs[id]!.length].forEach(number);
      at += packs[id]!.length;
    }
    for (final id in ids) {
      head.add(packs[id]!);
    }
    final whole = head.takeBytes();
    final file = File('${folder.path}/land.streets.bin')..writeAsBytesSync(whole);

    final squares = squaresIn(file.path);
    expect(squares.keys, ids);
    for (final id in ids) {
      expect(readSource(squares[id]!), packs[id]);
    }
    final area = AreaStreets(squares);
    expect(Router((await area.between([_start, _end])).graph).plan(_start, _end, TravelMode.car).legs, hasLength(1));
    expect((await area.search('end lane', near: _start)).single.title, 'End Lane');

    // Cut short, its last square is gone and not half there.
    file.writeAsBytesSync(whole.sublist(0, whole.length - 1));
    expect(readSource(squaresIn(file.path)[_east]!), isNull);
    for (final broken in [<int>[], whole.sublist(0, 20), [...'HFRT'.codeUnits, ...whole.sublist(4)]]) {
      file.writeAsBytesSync(broken);
      expect(squaresIn(file.path), isEmpty);
    }
    file.deleteSync();
    expect(squaresIn(file.path), isEmpty);
  });

  test('looking up a street reads only those with that name', () {
    final files = _squares();
    RoutingGraph named(String query) =>
        streetsNamed([_west, _east], (id) => files[id], StreetIndex.asksFor(query));
    expect(named('main rd').names, ['Main Road']);
    expect(named('12 main rd').names, ['Main Road'], reason: 'house numbers are not in the map');
    expect(named('nowhere').edgeCount, 0);

    final crossing = named('start lane & main road');
    expect(crossing.names, unorderedEquals(['Start Lane', 'Main Road']));
    expect(StreetIndex(crossing).crossings('start lane & main road', near: _end).single.point.longitude, 139.30);
    // The same road in two squares is one result, where it is nearest.
    final found = StreetIndex(named('main road')).streets('main road', near: _end);
    expect(found.single.point.longitude, closeTo(140.40, 1e-6));
  });

  test('a long trip keeps the boats, the streets that lead onto them, and the lanes', () {
    final p = PackBuilder()..shared = {};
    final a = p.vertex(_start.latitude, _start.longitude), pier = p.vertex(35.70, 139.60);
    final far = p.vertex(35.70, 139.80), joint = p.vertex(_middle.latitude, _middle.longitude);
    p
      ..edge(a, p.vertex(35.71, 139.30), name: 'Start Lane')
      ..edge(pier, p.vertex(35.71, 139.60), name: 'Halfway Lane')
      ..edge(a, pier, name: 'Pier Lane', flags: EdgeFlags.byFerry)
      ..edge(pier, far, name: 'Bay Ferry', cls: RoadClass.road, flags: EdgeFlags.ferry, maxSpeed: 110)
      ..edge(far, joint, name: 'Main Road', cls: RoadClass.primary)
      ..shared![joint] = _joint
      ..lanes(1, forward: [LaneArrow.left, LaneArrow.right])
      ..lanes(4, forward: [LaneArrow.left, LaneArrow.through], backward: [LaneArrow.through, LaneArrow.right]);
    final graph = join({..._squares(), _west: p.build()}, limits: tight).graph;
    int street(String name) => [
      for (var e = 0; e < graph.edgeCount; e++)
        if (graph.nameOf(e) == name) e,
    ].first;
    expect(graph.names, isNot(contains('Halfway Lane')));
    final road = street('Main Road');
    expect(graph.lanes, {
      road * 2: [LaneArrow.left, LaneArrow.through],
      road * 2 + 1: [LaneArrow.through, LaneArrow.right],
    }, reason: 'on their own street, although others were left out');
    final plan = Router(graph).plan(_start, _end, TravelMode.car);
    expect(plan.kinds, {RoadKind.ferry});
    expect(plan.steps.map((s) => s.instruction), containsAllInOrder(['Take the Bay Ferry', 'Leave the ferry onto Main Road']));
  });
}

/// The offline road and rail network for one region, decoded from the
/// `<id>.routing.bin` pack written by `tool/build_routing.py`.
///
/// Plain Dart with typed arrays: a city's network is a few hundred thousand
/// vertices and edges, and parallel `Int32List`s keep that compact (and
/// fast to scan) where a list of objects would not.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:latlong2/latlong.dart';

import 'lanes.dart';
import 'road_kinds.dart';
import 'road_signs.dart';
import 'turn_rules.dart';
import '../voice/sayable.dart';

/// Mode bits on an edge. Must match `tool/build_routing.py`.
abstract final class ModeBits {
  static const foot = 1;
  static const bike = 2;
  static const car = 4;
  static const rail = 8;
}

/// Flags on an edge. Must match `tool/build_routing.py`.
abstract final class EdgeFlags {
  /// The edge may only be travelled from → to by that mode.
  static const carOneway = 1, bikeOneway = 2;

  /// The limit is posted in miles an hour.
  static const miles = 4;

  /// What a car comes to at the end of the edge, and at its start when it is
  /// driven the other way.
  static const stopAtEnd = 8, stopAtStart = 16, lightAtEnd = 32, lightAtStart = 64;
  static const railAtEnd = 128, railAtStart = 256;

  /// Cars pay to drive here.
  static const toll = 512;

  /// It is a boat. Its limit is no limit, but the speed that makes it take as
  /// long as the crossing does, with the wait for it.
  static const ferry = 1024;

  /// It is one of the streets around where a ferry with cars puts in.
  static const byFerry = 2048;

  /// Any of those signs.
  static const signs = stopAtEnd | stopAtStart | lightAtEnd | lightAtStart | railAtEnd | railAtStart;
}

/// Road classes, indexed exactly as `CLASSES` in `tool/build_routing.py`.
enum RoadClass {
  motorway, trunk, primary, secondary, tertiary, unclassified, residential,
  motorwayLink, trunkLink, primaryLink, secondaryLink, tertiaryLink,
  livingStreet, service, pedestrian, track, footway, path, cycleway, steps,
  bridleway, road, rail;

  /// What to call an unnamed stretch in step-by-step directions.
  String get description => switch (this) {
        RoadClass.footway || RoadClass.pedestrian => 'footpath',
        RoadClass.path || RoadClass.bridleway || RoadClass.track => 'trail',
        RoadClass.cycleway => 'bike path',
        RoadClass.steps => 'stairs',
        RoadClass.service => 'service road',
        RoadClass.motorwayLink || RoadClass.trunkLink || RoadClass.primaryLink ||
        RoadClass.secondaryLink || RoadClass.tertiaryLink =>
          'ramp',
        RoadClass.rail => 'rail line',
        _ => 'road',
      };

  /// A ramp, or a short lane from one road to another.
  bool get isLink => switch (this) {
        RoadClass.motorwayLink || RoadClass.trunkLink || RoadClass.primaryLink ||
        RoadClass.secondaryLink || RoadClass.tertiaryLink =>
          true,
        _ => false,
      };

  /// A road you merge onto and take an exit from.
  bool get isFast => this == RoadClass.motorway || this == RoadClass.trunk;
}

/// A railway station or halt.
class Station {
  const Station(this.name, this.position);
  final String name;
  final LatLng position;
}

class RoutingFormatException implements Exception {
  const RoutingFormatException(this.message);
  final String message;
  @override
  String toString() => 'RoutingFormatException: $message';
}

class RoutingGraph {
  RoutingGraph({
    required this.names,
    required this.vertexLat,
    required this.vertexLon,
    required this.edgeFrom,
    required this.edgeTo,
    required this.edgeLengthDm,
    required this.edgeModes,
    required this.edgeFlags,
    required this.edgeClass,
    required this.edgeMaxSpeed,
    required this.edgeName,
    required this.shapeStart,
    required this.shapeLat,
    required this.shapeLon,
    required this.stations,
    this.turnNotes = const [],
    this.lanes = const {},
    this.otherNames = const {},
  }) {
    _buildAdjacency();
  }

  /// Street names; an edge's [edgeName] is an index into this plus one.
  final List<String> names;

  /// What the streets in [names] are called in English, by their place in that
  /// list. Only those that are called something else, and where somebody has
  /// written it down.
  final Map<int, List<String>> otherNames;

  /// Vertex positions in micro-degrees.
  final Int32List vertexLat, vertexLon;

  final Int32List edgeFrom, edgeTo, edgeLengthDm, edgeName;
  final Uint8List edgeModes, edgeClass, edgeMaxSpeed;
  final Uint16List edgeFlags;

  /// Edge e's shape points are shapeLat/Lon[shapeStart[e] .. shapeStart[e+1]].
  final Int32List shapeStart, shapeLat, shapeLon;

  final List<Station> stations;

  /// The turns a car may not make, as the pack has them.
  final List<TurnNote> turnNotes;

  /// The lanes of a street in the direction it is driven, by half-edge as in
  /// [adjacency]. Of most streets they aren't known.
  final Map<int, Lanes> lanes;

  /// The same for the search, worked out when a route first needs it.
  late final TurnRules turns = TurnRules(this);

  /// Whether there is a stop sign, a traffic light or a railway crossing.
  late final bool hasSigns = edgeFlags.any((f) => f & EdgeFlags.signs != 0);

  bool isFerry(int edge) => edgeFlags[edge] & EdgeFlags.ferry != 0;

  /// How fast that ferry gets you across, in km/h, with the wait for it. See
  /// `ferryPace` in server/osm/ferry.go.
  double ferrySpeed(int edge) {
    final pace = edgeMaxSpeed[edge];
    return pace == 0
        ? 5
        : pace <= 100
        ? pace / 10
        : pace - 90;
  }

  /// Where the ferries put in, in micro-degrees, each place once.
  late final List<(int lat, int lon)> landings = {
    for (var e = 0; e < edgeCount; e++)
      if (isFerry(e))
        for (final v in [edgeFrom[e], edgeTo[e]]) (vertexLat[v], vertexLon[v]),
  }.toList();

  /// What [edge] is of the roads that can be kept off, as bits.
  int kindsOf(int edge) {
    final flags = edgeFlags[edge];
    return (flags & EdgeFlags.toll != 0 ? RoadKind.toll.bit : 0) |
        (flags & EdgeFlags.ferry != 0 ? RoadKind.ferry.bit : 0) |
        (edgeClass[edge] == RoadClass.motorway.index ? RoadKind.highway.bit : 0);
  }

  /// Compressed adjacency: vertex v's half-edges are
  /// adjacency[adjacencyStart[v] .. adjacencyStart[v+1]], each encoded as
  /// `edge * 2 + (1 if travelled backwards, to → from)`.
  late final Int32List adjacencyStart, adjacency;

  int get vertexCount => vertexLat.length;
  int get edgeCount => edgeFrom.length;

  LatLng vertex(int v) => LatLng(vertexLat[v] / 1e6, vertexLon[v] / 1e6);

  String? nameOf(int edge) => edgeName[edge] == 0 ? null : names[edgeName[edge] - 1];

  /// The same as the voice can say it: its English name, if the one on the
  /// sign is in another alphabet. Null when it has none.
  String? spokenNameOf(int edge) {
    final name = nameOf(edge);
    if (name == null) return null;
    return sayable(name) ?? otherNames[edgeName[edge] - 1]?.map(sayable).nonNulls.firstOrNull;
  }

  RoadClass classOf(int edge) => RoadClass.values[edgeClass[edge]];

  double lengthMeters(int edge) => edgeLengthDm[edge] / 10;

  /// The posted limit of [edge], when the map has it.
  SpeedLimit? limitOf(int edge) => edgeMaxSpeed[edge] == 0 || isFerry(edge)
      ? null
      : SpeedLimit(edgeMaxSpeed[edge], miles: edgeFlags[edge] & EdgeFlags.miles != 0);

  /// What a car comes to at the end of [edge], or at its start when it is
  /// driven [backwards].
  RoadSign? signAtEnd(int edge, {required bool backwards}) {
    final flags = edgeFlags[edge];
    if (flags & (backwards ? EdgeFlags.railAtStart : EdgeFlags.railAtEnd) != 0) return RoadSign.rail;
    if (flags & (backwards ? EdgeFlags.lightAtStart : EdgeFlags.lightAtEnd) != 0) return RoadSign.light;
    if (flags & (backwards ? EdgeFlags.stopAtStart : EdgeFlags.stopAtEnd) != 0) return RoadSign.stop;
    return null;
  }

  /// The edge's full polyline in the direction it is travelled.
  List<LatLng> shape(int edge, {bool backwards = false}) {
    final points = [
      vertex(edgeFrom[edge]),
      for (var i = shapeStart[edge]; i < shapeStart[edge + 1]; i++) LatLng(shapeLat[i] / 1e6, shapeLon[i] / 1e6),
      vertex(edgeTo[edge]),
    ];
    return backwards ? points.reversed.toList() : points;
  }

  void _buildAdjacency() {
    final counts = Int32List(vertexCount + 1);
    for (var e = 0; e < edgeCount; e++) {
      counts[edgeFrom[e] + 1]++;
      counts[edgeTo[e] + 1]++;
    }
    for (var v = 0; v < vertexCount; v++) {
      counts[v + 1] += counts[v];
    }
    final fill = Int32List.fromList(counts);
    final half = Int32List(edgeCount * 2);
    for (var e = 0; e < edgeCount; e++) {
      half[fill[edgeFrom[e]]++] = e * 2;
      half[fill[edgeTo[e]]++] = e * 2 + 1;
    }
    adjacencyStart = counts;
    adjacency = half;
  }

  /// Decodes a routing pack. Throws [RoutingFormatException] on a file this
  /// version doesn't understand rather than misreading it.
  factory RoutingGraph.decode(Uint8List bytes) {
    final r = PackReader(bytes);
    final version = r.header();

    final names = List.generate(r.uint(), (_) => r.text());

    final vertexCount = r.uint();
    final vLat = Int32List(vertexCount), vLon = Int32List(vertexCount);
    var lat = 0, lon = 0;
    for (var v = 0; v < vertexCount; v++) {
      lat += r.sint();
      lon += r.sint();
      vLat[v] = lat;
      vLon[v] = lon;
    }

    final edgeCount = r.uint();
    final from = Int32List(edgeCount), to = Int32List(edgeCount), length = Int32List(edgeCount);
    final modes = Uint8List(edgeCount), flags = Uint16List(edgeCount), cls = Uint8List(edgeCount);
    final speed = Uint8List(edgeCount);
    final name = Int32List(edgeCount);
    final shapeStart = Int32List(edgeCount + 1);
    final sLat = <int>[], sLon = <int>[];
    for (var e = 0; e < edgeCount; e++) {
      from[e] = r.uint();
      to[e] = r.uint();
      length[e] = r.uint();
      modes[e] = r.uint();
      flags[e] = r.uint();
      cls[e] = r.uint();
      speed[e] = r.uint();
      name[e] = r.uint();
      final points = r.uint();
      var pLat = vLat[from[e]], pLon = vLon[from[e]];
      for (var i = 0; i < points; i++) {
        pLat += r.sint();
        pLon += r.sint();
        sLat.add(pLat);
        sLon.add(pLon);
      }
      shapeStart[e + 1] = sLat.length;
    }

    final stations = r.stations();
    // How a square joins the next is for `TripStreets`.
    if (version >= 2) r.joins();
    final (turns, lanes) = r.extras(vLat, vLon);

    return RoutingGraph(
      names: names,
      vertexLat: vLat,
      vertexLon: vLon,
      edgeFrom: from,
      edgeTo: to,
      edgeLengthDm: length,
      edgeModes: modes,
      edgeFlags: flags,
      edgeClass: cls,
      edgeMaxSpeed: speed,
      edgeName: name,
      shapeStart: shapeStart,
      shapeLat: Int32List.fromList(sLat),
      shapeLon: Int32List.fromList(sLon),
      stations: stations,
      turnNotes: turns,
      lanes: lanes,
      otherNames: PackReader.englishNames(bytes),
    );
  }
}

/// Reads the numbers and texts of a routing pack.
///
/// LEB128 varints, zigzag for signed values.
///
/// Decoded with arithmetic, not bit operators, on purpose: compiled to
/// JavaScript, Dart's `^`, `|` and `<<` produce *unsigned* 32-bit results,
/// so the classic `(raw >> 1) ^ -(raw & 1)` turns -75.7° into +4219°.
/// Values stored into an Int32List wrap back by luck; plain ints (station
/// positions) don't, which put every station off the planet on the web.
class PackReader {
  PackReader(this.bytes);

  static const _magic = 'HFRT';

  /// The newest format this app reads. Version 2 is that of a square: the
  /// same, with [joins] at the end.
  static const supportedVersion = 2;

  final Uint8List bytes;
  int offset = 0;

  /// Reads the start of the file and gives its version.
  int header() {
    if (bytes.length < 4 || ascii.decode(bytes.sublist(0, 4), allowInvalid: true) != _magic) {
      throw const RoutingFormatException('Not a Holdfast routing pack');
    }
    offset = 4;
    final version = uint();
    if (version < 1 || version > supportedVersion) {
      throw RoutingFormatException('Routing pack version $version; this app reads up to $supportedVersion');
    }
    return version;
  }

  List<Station> stations() => List.generate(uint(), (_) {
    final lat = sint(), lon = sint();
    return Station(text(), LatLng(lat / 1e6, lon / 1e6));
  });

  /// The junctions this square shares with others, each with its
  /// OpenStreetMap number.
  Map<int, int> joins() {
    var vertex = 0, node = 0;
    return {for (var left = uint(); left > 0; left--) vertex += uint(): node += sint()};
  }

  static const _englishMark = 'HFEN';

  /// What the street names of a pack are in English, by their place in its list
  /// of names. They are read from its end, so that a search needn't go through
  /// all the streets first. See server/osm/english.go.
  static Map<int, List<String>> englishNames(Uint8List bytes) {
    final end = bytes.length - 8;
    if (end < 0) return const {};
    for (var i = 0; i < 4; i++) {
      if (bytes[end + 4 + i] != _englishMark.codeUnitAt(i)) return const {};
    }
    final length = bytes[end] + bytes[end + 1] * 0x100 + bytes[end + 2] * 0x10000 + bytes[end + 3] * 0x1000000;
    if (length > end) throw const RoutingFormatException('Routing pack is truncated');
    final r = PackReader(bytes)..offset = end - length;
    final names = <int, List<String>>{};
    var name = 0;
    while (r.offset < end) {
      (names[name += r.uint()] ??= []).add(r.text());
    }
    return names;
  }

  /// Passes over [count] numbers.
  void skip(int count) {
    while (count > 0) {
      if (offset >= bytes.length) throw const RoutingFormatException('Routing pack is truncated');
      if (bytes[offset++] < 0x80) count--;
    }
  }

  int uint() {
    var result = 0, scale = 1;
    while (true) {
      if (offset >= bytes.length) throw const RoutingFormatException('Routing pack is truncated');
      final byte = bytes[offset++];
      result += (byte & 0x7f) * scale;
      if (byte < 0x80) return result;
      scale *= 128;
    }
  }

  int sint() {
    final raw = uint();
    final half = raw ~/ 2;
    return raw.isOdd ? -half - 1 : half;
  }

  String text() {
    final length = uint();
    if (offset + length > bytes.length) throw const RoutingFormatException('Routing pack is truncated');
    final value = utf8.decode(bytes.sublist(offset, offset + length));
    offset += length;
    return value;
  }
}

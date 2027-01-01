import 'dart:convert';
import 'dart:typed_data';

import 'package:holdfast/pois/poi.dart' show distanceMeters;
import 'package:holdfast/routing/routing_graph.dart';
import 'package:latlong2/latlong.dart';

/// Writes small routing packs in the format of `tool/build_routing.py`, so
/// tests can describe a street network in a few lines and exercise the
/// real decoder at the same time.
class PackBuilder {
  final _names = <String>[];

  /// What streets are called in English, by their name.
  final english = <String, List<String>>{};
  final _vertices = <LatLng>[];
  final _edges = <_Edge>[];
  final _stations = <(String, LatLng)>[];
  final _turns = <({List<LatLng> places, int junction, List<(int, int, int)> hours})>[];

  final _lanes = <int, (List<int>?, List<int>?)>{};

  /// The arrows on the lanes of the [edge]th street put in, each way.
  void lanes(int edge, {List<int>? forward, List<int>? backward}) => _lanes[edge] = (forward, backward);

  /// The vertices that other squares have too, with their number there. With
  /// this set, even empty, the pack is that of a square.
  Map<int, int>? shared;

  int vertex(double lat, double lon) {
    _vertices.add(LatLng(lat, lon));
    return _vertices.length - 1;
  }

  void edge(
    int from,
    int to, {
    int modes = ModeBits.foot | ModeBits.bike | ModeBits.car,
    int flags = 0,
    RoadClass cls = RoadClass.residential,
    int maxSpeed = 0,
    String? name,
    List<LatLng> shape = const [],
  }) {
    final points = [_vertices[from], ...shape, _vertices[to]];
    var length = 0.0;
    for (var i = 0; i + 1 < points.length; i++) {
      length += distanceMeters(points[i].latitude, points[i].longitude, points[i + 1].latitude, points[i + 1].longitude);
    }
    var nameId = 0;
    if (name != null) {
      var index = _names.indexOf(name);
      if (index < 0) {
        _names.add(name);
        index = _names.length - 1;
      }
      nameId = index + 1;
    }
    _edges.add(_Edge(from, to, (length * 10).round(), modes, flags, cls.index, maxSpeed, nameId, shape));
  }

  void station(String name, double lat, double lon) => _stations.add((name, LatLng(lat, lon)));

  /// Forbids driving through [vertices] in that order, at [hours] only if there
  /// are any: (days, from, to). [first] and [last] are the bends next to the
  /// junction, for streets that have some.
  void forbid(List<int> vertices, {List<(int, int, int)> hours = const [], LatLng? first, LatLng? last}) => _turns.add((
    junction: vertices[1],
    places: [
      first ?? _vertices[vertices.first],
      for (final v in vertices.sublist(2, vertices.length - 1)) _vertices[v],
      last ?? _vertices[vertices.last],
    ],
    hours: hours,
  ));

  Uint8List build({bool newerPart = false}) {
    final out = BytesBuilder()..add(ascii.encode('HFRT'));
    void uint(int value) {
      do {
        var byte = value & 0x7f;
        value >>= 7;
        if (value != 0) byte |= 0x80;
        out.addByte(byte);
      } while (value != 0);
    }

    void sint(int value) => uint(value >= 0 ? value << 1 : ((-value) << 1) - 1);
    void text(String value) {
      final raw = utf8.encode(value);
      uint(raw.length);
      out.add(raw);
    }

    int micro(double degrees) => (degrees * 1e6).round();

    uint(shared == null ? 1 : 2);
    uint(_names.length);
    _names.forEach(text);

    uint(_vertices.length);
    var pLat = 0, pLon = 0;
    for (final v in _vertices) {
      sint(micro(v.latitude) - pLat);
      sint(micro(v.longitude) - pLon);
      pLat = micro(v.latitude);
      pLon = micro(v.longitude);
    }

    uint(_edges.length);
    for (final e in _edges) {
      for (final value in [e.from, e.to, e.lengthDm, e.modes, e.flags, e.cls, e.speed, e.name, e.shape.length]) {
        uint(value);
      }
      var lat = micro(_vertices[e.from].latitude), lon = micro(_vertices[e.from].longitude);
      for (final p in e.shape) {
        sint(micro(p.latitude) - lat);
        sint(micro(p.longitude) - lon);
        lat = micro(p.latitude);
        lon = micro(p.longitude);
      }
    }

    uint(_stations.length);
    for (final (name, p) in _stations) {
      sint(micro(p.latitude));
      sint(micro(p.longitude));
      text(name);
    }
    if (shared case final shared?) {
      uint(shared.length);
      var vertex = 0, node = 0;
      for (final v in shared.keys.toList()..sort()) {
        uint(v - vertex);
        sint(shared[v]! - node);
        (vertex, node) = (v, shared[v]!);
      }
    }
    if (newerPart) {
      uint(99);
      uint(3);
      out.add([1, 2, 3]);
    }
    if (_turns.isNotEmpty) {
      // Its length comes first, so it is written on the side.
      final before = out.takeBytes();
      uint(_turns.where((t) => t.hours.isNotEmpty).length);
      for (final t in _turns.where((t) => t.hours.isNotEmpty)) {
        uint(t.hours.length);
        for (final (days, from, to) in t.hours) {
          [days, from, to].forEach(uint);
        }
      }
      uint(_turns.length);
      var junction = 0, timed = 0;
      for (final t in [..._turns]..sort((a, b) => a.junction.compareTo(b.junction))) {
        uint(t.junction - junction);
        junction = t.junction;
        uint(t.hours.isEmpty ? 0 : ++timed);
        uint(t.places.length);
        var at = _vertices[junction];
        for (final place in t.places) {
          sint(micro(place.latitude) - micro(at.latitude));
          sint(micro(place.longitude) - micro(at.longitude));
          at = place;
        }
      }
      final part = out.takeBytes();
      out.add(before);
      uint(1);
      uint(part.length);
      out.add(part);
    }
    if (_lanes.isNotEmpty) {
      final before = out.takeBytes();
      final kinds = [
        for (final (forward, backward) in _lanes.values) ...[?forward, ?backward],
      ];
      uint(kinds.length);
      for (final kind in kinds) {
        uint(kind.length);
        kind.forEach(uint);
      }
      uint(_lanes.length);
      var edge = 0;
      for (final e in _lanes.keys.toList()..sort()) {
        uint(e - edge);
        edge = e;
        final (forward, backward) = _lanes[e]!;
        uint(forward == null ? 0 : kinds.indexOf(forward) + 1);
        uint(backward == null ? 0 : kinds.indexOf(backward) + 1);
      }
      final part = out.takeBytes();
      out.add(before);
      uint(2);
      uint(part.length);
      out.add(part);
    }
    if (english.isNotEmpty) {
      final before = out.takeBytes();
      var last = 0;
      for (final (i, name) in _names.indexed) {
        for (final other in english[name] ?? const <String>[]) {
          uint(i - last);
          text(other);
          last = i;
        }
      }
      final length = out.length;
      out.add([for (var i = 0; i < 4; i++) length >> (8 * i) & 0xff]);
      out.add(ascii.encode('HFEN'));
      final part = out.takeBytes();
      out.add(before);
      uint(3);
      uint(part.length);
      out.add(part);
    }
    return out.toBytes();
  }
}

class _Edge {
  _Edge(this.from, this.to, this.lengthDm, this.modes, this.flags, this.cls, this.speed, this.name, this.shape);
  final int from, to, lengthDm, modes, flags, cls, speed, name;
  final List<LatLng> shape;
}

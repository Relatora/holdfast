/// The streets for one trip, joined from the squares of a saved area.
///
/// A big city's area has millions of streets: all of Greater Tokyo's would
/// take a phone 230 MB before any searching starts. Nobody needs the side
/// streets of the suburbs they drive past, so a trip gets every street around
/// both of its ends and, in between, only the roads people take to get
/// somewhere. Where all of it is small, it gets all of it.
///
/// The result is a [RoutingGraph] like that of a city map, so everything that
/// works with one works with it.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:latlong2/latlong.dart';

import '../areas/square.dart';
import '../map/distance.dart';
import 'router.dart';
import 'lanes.dart';
import 'routing_graph.dart';
import 'turn_rules.dart';

/// How much to keep of an area's streets.
class StreetLimits {
  const StreetLimits({this.whole = 800000, this.around = 150000, this.least = 4000, this.most = 40000, this.sideRoads = false, this.changes = false, this.detour = 1.4});

  /// Up to this many junctions there is nothing to leave out. Toronto, the
  /// largest city map, has 850,000.
  final int whole;

  /// Around each end every street, as far as this many junctions go, but at
  /// [least] and at [most] so many metres.
  final int around;
  final double least, most;

  /// Also keeps the small through roads in between.
  final bool sideRoads;

  /// Also keeps the streets around stations that are close to another one: a
  /// trip by train may change there, on foot.
  final bool changes;

  /// Squares that make the way this many times longer, and [_spare] metres
  /// more, are out of the way.
  final double detour;
  static const _spare = 30000.0;

  /// For a trip by train.
  static const train = StreetLimits(changes: true);

  /// For when the main roads alone give no way, or none around a hazard.
  static const wider = StreetLimits(whole: 1600000, around: 500000, least: 8000, most: 60000, sideRoads: true, detour: double.infinity);
}

/// What was kept, and where all of it was.
class TripStreets {
  const TripStreets(this.graph, this.whole, this.detail, {bool changes = false}) : changes = whole || changes;

  final RoutingGraph graph;

  /// Nothing was left out.
  final bool whole;

  /// The ways between stations that are close together are all here.
  final bool changes;

  /// Where every street is here: around each end, so many metres.
  final List<({LatLng center, double meters})> detail;

  /// Whether every street within [spare] metres of [point] is here.
  bool hasAllAround(LatLng point, {double spare = 0}) =>
      whole ||
      detail.any((d) => distanceMeters(d.center.latitude, d.center.longitude, point.latitude, point.longitude) + spare <= d.meters);

  /// Joins the packs [read] gives for [squares], for a trip between [ends].
  ///
  /// It reads each twice, first to see how dense it is around there. So
  /// there is never more than one in memory, and one can be 40 MB.
  factory TripStreets.join(
    List<String> squares,
    Uint8List? Function(String square) read,
    List<LatLng> ends, {
    StreetLimits limits = const StreetLimits(),
  }) {
    final rings = [for (final _ in ends) Int32List((limits.most / _ring).ceil() + 1)];
    final (used, skipped) = _onTheWay(squares, ends, limits);
    final packs = <(String, _Pack)>[];
    var all = 0;
    for (final square in used) {
      final bytes = read(square);
      if (bytes == null) continue;
      final pack = _Pack(bytes);
      all += pack.lat.length;
      for (final (i, end) in ends.indexed) {
        final away = _Away(end);
        for (var v = 0; v < pack.lat.length; v++) {
          final ring = away.meters(pack.lat[v], pack.lon[v]) ~/ _ring;
          if (ring < rings[i].length) rings[i][ring]++;
        }
      }
      packs.add((square, pack..letGo()));
    }
    final small = all <= limits.whole;
    final whole = small && skipped.isEmpty;
    final detail = [
      if (!whole)
        for (final (i, end) in ends.indexed)
          (
            center: end,
            // No further than to a square that was left out.
            meters: skipped.fold(
              small ? double.infinity : _reach(rings[i], limits),
              (least, square) => math.min(least, square.metersFrom(end)),
            ),
          ),
    ];

    final changes = limits.changes && !small ? _changes(packs, read) : null;
    final joined = _Joined();
    final near = [for (final d in detail) (_Away(d.center), d.meters)];
    for (final (square, pack) in packs) {
      final again = read(square);
      if (again == null) continue; // Deleted meanwhile.
      pack.goOn(again);
      _Keep? keep;
      if (!small) {
        final close = Uint8List(pack.lat.length);
        for (var v = 0; v < close.length; v++) {
          for (final (away, meters) in near) {
            if (away.meters(pack.lat[v], pack.lon[v]) <= meters) close[v] = 1;
          }
          if (changes != null && changes.near(pack.lat[v], pack.lon[v])) close[v] = 1;
        }
        keep = (a, b, mode, kind, name, flags) =>
            close[a] == 1 ||
            close[b] == 1 ||
            mode & ModeBits.rail != 0 ||
            flags & (EdgeFlags.ferry | EdgeFlags.byFerry) != 0 ||
            _through(kind, limits.sideRoads);
      }
      joined.add(pack, keep);
      pack.letGo();
    }
    return TripStreets(joined.graph(), whole, detail, changes: small || limits.changes);
  }

  /// The surroundings of the stations where a trip may change on foot.
  static _Spots _changes(List<(String, _Pack)> packs, Uint8List? Function(String square) read) {
    final stations = <LatLng>[];
    for (final (square, pack) in packs) {
      final bytes = read(square);
      if (bytes == null) continue;
      pack.goOn(bytes);
      final r = pack.r;
      for (var left = r.uint(); left > 0; left--) {
        r.skip(8);
        r.skip(r.uint() * 2);
      }
      stations.addAll(r.stations().map((s) => s.position));
      pack.letGo();
    }
    // A little further than a change can be, as streets aren't straight.
    const reach = Router.maxTransferMeters * 1.5;
    final all = _Spots(Router.maxTransferMeters)..addAll(stations);
    return _Spots(reach)..addAll([
      for (final s in stations)
        if (all.near((s.latitude * 1e6).round(), (s.longitude * 1e6).round(), atLeast: 2)) s,
    ]);
  }

  /// Roads that lead further than the next few streets.
  static bool _through(RoadClass kind, bool sideRoads) => switch (kind) {
    RoadClass.motorway ||
    RoadClass.trunk ||
    RoadClass.primary ||
    RoadClass.secondary ||
    RoadClass.tertiary ||
    RoadClass.motorwayLink ||
    RoadClass.trunkLink ||
    RoadClass.primaryLink ||
    RoadClass.secondaryLink ||
    RoadClass.tertiaryLink => true,
    RoadClass.unclassified || RoadClass.road => sideRoads,
    _ => false,
  };

  /// The squares a trip could go through, and those that are out of the way.
  static (List<String>, List<Square>) _onTheWay(List<String> squares, List<LatLng> ends, StreetLimits limits) {
    final used = <String>[], skipped = <Square>[];
    final (from, to) = (ends.first, ends.last);
    final most =
        limits.detour * distanceMeters(from.latitude, from.longitude, to.latitude, to.longitude) + StreetLimits._spare;
    for (final id in squares) {
      final square = Square.parse(id);
      if (square == null || !(square.metersFrom(from) + square.metersFrom(to) > most)) {
        used.add(id);
      } else {
        skipped.add(square);
      }
    }
    return (used, skipped);
  }

  static const _ring = 500;

  static double _reach(Int32List rings, StreetLimits limits) {
    var count = 0, i = 0;
    while (i < rings.length - 1 && (count += rings[i]) <= limits.around) {
      i++;
    }
    return (i * _ring).toDouble().clamp(limits.least, limits.most);
  }
}

/// The streets of [squares] whose name [wanted] says yes to, to look them up.
/// One square after another: a query is answered from files, not memory.
RoutingGraph streetsNamed(
  List<String> squares,
  Uint8List? Function(String square) read,
  bool Function(String name) wanted,
) {
  final joined = _Joined();
  for (final square in squares) {
    final bytes = read(square);
    if (bytes == null) continue;
    final pack = _Pack(bytes);
    final names = Uint8List(pack.names.length + 1);
    var any = false;
    for (final (i, name) in pack.names.indexed) {
      if (wanted(name) || (pack.otherNames[i]?.any(wanted) ?? false)) {
        names[i + 1] = 1;
        any = true;
      }
    }
    if (any) joined.add(pack, (a, b, mode, kind, name, flags) => names[name] == 1);
  }
  return joined.graph();
}

/// Metres from one place, quickly: flat, which is right to a percent over
/// the tens of kilometres that matter here.
class _Away {
  _Away(LatLng from)
    : _lat = from.latitude * 1e6,
      _lon = from.longitude * 1e6,
      _across = math.cos(from.latitude * math.pi / 180);
  final double _lat, _lon, _across;

  double meters(int lat, int lon) {
    final y = lat - _lat, x = (lon - _lon) * _across;
    return math.sqrt(x * x + y * y) * 0.11132;
  }
}

/// Finds out quickly whether a junction is near one of many places.
class _Spots {
  _Spots(this.meters);
  final double meters;

  /// The places by the cells their surroundings touch, so that a junction
  /// has to look in one cell only.
  final _cells = <int, List<_Away>>{};

  /// 0.01 degrees: about a kilometre.
  static const _cell = 10000;
  static int _key(int y, int x) => y * 100000 + x;

  void addAll(Iterable<LatLng> places) {
    for (final place in places) {
      final up = meters / 0.11132, across = up / math.max(0.05, math.cos(place.latitude * math.pi / 180));
      final lat = place.latitude * 1e6, lon = place.longitude * 1e6, away = _Away(place);
      for (var y = (lat - up) ~/ _cell - 1; y <= (lat + up) ~/ _cell + 1; y++) {
        for (var x = (lon - across) ~/ _cell - 1; x <= (lon + across) ~/ _cell + 1; x++) {
          (_cells[_key(y, x)] ??= []).add(away);
        }
      }
    }
  }

  bool near(int lat, int lon, {int atLeast = 1}) {
    final here = _cells[_key(lat ~/ _cell, lon ~/ _cell)];
    if (here == null) return false;
    var found = 0;
    for (final away in here) {
      if (away.meters(lat, lon) <= meters && ++found >= atLeast) return true;
    }
    return false;
  }
}

/// One square's file: its names and junctions are read, its streets come one
/// after another.
class _Pack {
  _Pack(Uint8List bytes) {
    final r = this.r = PackReader(bytes);
    version = r.header();
    names = List.generate(r.uint(), (_) => r.text());
    otherNames = PackReader.englishNames(bytes);
    final count = r.uint();
    lat = Int32List(count);
    lon = Int32List(count);
    var y = 0, x = 0;
    for (var v = 0; v < count; v++) {
      lat[v] = y += r.sint();
      lon[v] = x += r.sint();
    }
    _at = r.offset;
  }

  /// Lets go of the file, which is the big part, until [goOn] has it again,
  /// where the streets start.
  void letGo() {
    r = PackReader(Uint8List(0));
  }

  void goOn(Uint8List bytes) => r = PackReader(bytes)..offset = _at;

  late PackReader r;
  late final int _at;
  late final int version;
  late final List<String> names;
  late final Map<int, List<String>> otherNames;
  late final Int32List lat, lon;
}

/// Whether to keep a street: its ends by their number in the square, who may
/// use it, its kind, the number of its name, and its [EdgeFlags].
typedef _Keep = bool Function(int from, int to, int modes, RoadClass kind, int name, int flags);

class _Joined {
  final lat = _Ints(), lon = _Ints();
  final from = _Ints(), to = _Ints(), length = _Ints(), name = _Ints(), shapeStart = _Ints()..add(0);
  final shapeLat = _Ints(), shapeLon = _Ints();
  final flags = _Ints();
  final modes = _Bytes(), cls = _Bytes(), speed = _Bytes();
  final names = <String>[];
  final _nameOf = <String, int>{};
  final otherNames = <int, List<String>>{};
  final stations = <Station>[];
  final turns = <TurnNote>[];
  final lanes = <int, Lanes>{};

  /// The junctions on the edge of a square, by OpenStreetMap's number: the
  /// square next to it has them too.
  final _shared = <int, int>{};

  void add(_Pack pack, [_Keep? keep]) {
    final r = pack.r, first = from.length;
    final nameHere = Int32List(pack.names.length + 1);
    final edges = r.uint(), kept = Int32List(edges)..fillRange(0, edges, -1);
    for (var e = 0; e < edges; e++) {
      final a = r.uint(), b = r.uint(), meters = r.uint();
      final mode = r.uint(), way = r.uint(), kind = r.uint(), limit = r.uint(), called = r.uint(), points = r.uint();
      if (keep != null && !keep(a, b, mode, RoadClass.values[kind], called, way)) {
        r.skip(points * 2);
        continue;
      }
      var y = pack.lat[a], x = pack.lon[a];
      for (var i = 0; i < points; i++) {
        shapeLat.add(y += r.sint());
        shapeLon.add(x += r.sint());
      }
      kept[e] = from.length;
      from.add(a); // Its number in this square, until all of it is read.
      to.add(b);
      length.add(meters);
      modes.add(mode);
      flags.add(way);
      cls.add(kind);
      speed.add(limit);
      if (called != 0 && nameHere[called] == 0) {
        final text = pack.names[called - 1];
        nameHere[called] = _nameOf.putIfAbsent(text, () {
          names.add(text);
          return names.length;
        });
        for (final other in pack.otherNames[called - 1] ?? const <String>[]) {
          final known = otherNames[nameHere[called] - 1] ??= [];
          if (!known.contains(other)) known.add(other);
        }
      }
      name.add(nameHere[called]);
      shapeStart.add(shapeLat.length);
    }
    stations.addAll(r.stations());

    final vertexOf = Int32List(pack.lat.length)..fillRange(0, pack.lat.length, -1);
    final joins = pack.version >= 2 ? r.joins() : const <int, int>{};
    int vertex(int v) {
      if (vertexOf[v] >= 0) return vertexOf[v];
      int create() {
        lat.add(pack.lat[v]);
        lon.add(pack.lon[v]);
        return lat.length - 1;
      }

      final node = joins[v];
      return vertexOf[v] = node == null ? create() : _shared.putIfAbsent(node, create);
    }

    for (var e = first; e < from.length; e++) {
      from[e] = vertex(from[e]);
      to[e] = vertex(to[e]);
    }
    final (forbidden, lanesHere) = r.extras(pack.lat, pack.lon);
    for (final turn in forbidden) {
      if (vertexOf[turn.junction] >= 0) turns.add(turn.at(vertexOf[turn.junction]));
    }
    lanesHere.forEach((half, arrows) {
      final edge = kept[half >> 1];
      if (edge >= 0) lanes[edge * 2 + (half & 1)] = arrows;
    });
  }

  RoutingGraph graph() => RoutingGraph(
    names: names,
    otherNames: otherNames,
    vertexLat: lat.take(),
    vertexLon: lon.take(),
    edgeFrom: from.take(),
    edgeTo: to.take(),
    edgeLengthDm: length.take(),
    edgeModes: modes.take(),
    edgeFlags: Uint16List.fromList(flags.take()),
    edgeClass: cls.take(),
    edgeMaxSpeed: speed.take(),
    edgeName: name.take(),
    shapeStart: shapeStart.take(),
    shapeLat: shapeLat.take(),
    shapeLon: shapeLon.take(),
    stations: stations,
    turnNotes: turns,
    lanes: lanes,
  );
}

/// A list of numbers that grows, four bytes each.
class _Ints {
  var _data = Int32List(1024);
  int length = 0;

  void add(int value) {
    if (length == _data.length) _data = Int32List(length * 2)..setRange(0, length, _data);
    _data[length++] = value;
  }

  int operator [](int i) => _data[i];
  void operator []=(int i, int value) => _data[i] = value;

  /// The numbers, in a list of exactly their size, which this lets go of.
  Int32List take() {
    final result = Int32List.fromList(Int32List.sublistView(_data, 0, length));
    _data = Int32List(0);
    return result;
  }
}

/// The same with one byte each. `BytesBuilder` makes an object of every one.
class _Bytes {
  var _data = Uint8List(1024);
  int length = 0;

  void add(int value) {
    if (length == _data.length) _data = Uint8List(length * 2)..setRange(0, length, _data);
    _data[length++] = value;
  }

  Uint8List take() {
    final result = Uint8List.fromList(Uint8List.sublistView(_data, 0, length));
    _data = Uint8List(0);
    return result;
  }
}

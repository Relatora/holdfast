/// The names on the map, read out of its tiles, and which of them there is
/// room for.
///
/// They used to be drawn into the map's pictures along with the streets, and
/// so turned with them: driving south, every one was upside down (#366). Now
/// they are laid over the map by map_names_layer.dart, each turned the way it
/// can be read. All of it here is plain Dart.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect, Size;

import 'package:vector_tile/vector_tile.dart';

import 'map_tiles.dart';

/// What has a name, most important first: the first to claim a space keeps it.
enum NameKind {
  town(display: true, wide: 200),
  highway(size: 14, from: 11, wide: 350),
  mainRoad(size: 14, from: 12, wide: 350),
  village(size: 17, display: true, wide: 200),
  district(size: 17, display: true, from: 12, wide: 200),
  water(size: 17, display: true, wide: 300),
  street(size: 13, from: 15, wide: 350),
  region(size: 17, display: true, wide: 200);

  const NameKind({this._size, this.display = false, this.from = 0, required this.wide});

  final double? _size;

  /// In the letters of headings, instead of those of text.
  final bool display;

  /// The zoom they start at.
  final int from;

  /// The same name isn't said again within this many pixels.
  final double wide;

  /// How tall the letters are. They grow as you come closer: a town's all the
  /// way, a street's by the time you drive along it. In whole pixels, or they
  /// would have to be laid out again at every step of the zoom.
  double sizeAt(double zoom) {
    final isRoad = this == highway || this == mainRoad || this == street;
    return (_tall(zoom) + (isRoad ? ((zoom - 15) * 1.25).clamp(0.0, 3.0) : 0)).roundToDouble();
  }

  double _tall(double zoom) =>
      _size ??
      switch (zoom) {
        <= 4 => 13,
        < 9 => 13 + (zoom - 4) / 5 * 6,
        < 13 => 19 + (zoom - 9) / 4 * 7,
        _ => 26,
      };

  static NameKind? _of(String layer, String? kind) => switch ((layer, kind)) {
    ('places', 'locality') => town,
    ('places', 'neighbourhood' || 'macrohood') => district,
    ('places', 'region' || 'country') => region,
    ('roads', 'highway') => highway,
    ('roads', 'major_road') => mainRoad,
    ('roads', 'minor_road') => street,
    ('water', 'ocean' || 'sea' || 'bay' || 'strait' || 'lake' || 'water' || 'river') => water,
    _ => null,
  };
}

/// One name in a tile: at a point, or along a line. Places are in worlds:
/// 0 to 1 from the date line eastwards, and from the top of the map down.
class MapName {
  MapName(this.kind, this.text, this.rank, this.path) : length = _lengthOf(path), box = _boxOf(path);

  final NameKind kind;
  final String text;

  /// Within its kind, the lowest goes first.
  final int rank;

  /// x and y by turns. A single pair is a point.
  final Float64List path;
  final double length;
  final Rect box;

  bool get isPoint => path.length == 2;

  static double _lengthOf(Float64List p) {
    var length = 0.0;
    for (var i = 2; i < p.length; i += 2) {
      length += math.sqrt(math.pow(p[i] - p[i - 2], 2) + math.pow(p[i + 1] - p[i - 1], 2));
    }
    return length;
  }

  static Rect _boxOf(Float64List p) {
    var left = p[0], right = p[0], top = p[1], bottom = p[1];
    for (var i = 2; i < p.length; i += 2) {
      left = math.min(left, p[i]);
      right = math.max(right, p[i]);
      top = math.min(top, p[i + 1]);
      bottom = math.max(bottom, p[i + 1]);
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  /// The spot [along] the line, from 0 to 1.
  Offset at(double along) {
    var left = along.clamp(0.0, 1.0) * length;
    for (var i = 2; i < path.length; i += 2) {
      final from = Offset(path[i - 2], path[i - 1]), step = Offset(path[i], path[i + 1]) - from;
      if (left <= step.distance && step.distance > 0) return from + step * (left / step.distance);
      left -= step.distance;
    }
    return Offset(path[path.length - 2], path[path.length - 1]);
  }
}

/// Everything in [tile] with a name that the map shows.
List<MapName> readNames(MapTile tile) {
  final names = <MapName>[];
  final across = 1 / (1 << tile.z);
  for (final layer in VectorTile.fromBytes(bytes: tile.bytes).layers) {
    if (layer.name != 'places' && layer.name != 'roads' && layer.name != 'water') continue;
    final extent = layer.extent;
    double x(num at) => (tile.x + at / extent) * across;
    double y(num at) => (tile.y + at / extent) * across;
    for (final feature in layer.features) {
      if ((feature.geometryList ?? const []).isEmpty) continue;
      final about = feature.decodeProperties();
      final kind = NameKind._of(layer.name, about['kind']?.stringValue);
      final text = about['name']?.stringValue?.trim() ?? '';
      if (kind == null || text.isEmpty) continue;
      switch (feature.type) {
        case VectorTileGeomType.POINT:
          final people = _number(about['population_rank']) ?? 0, from = _number(about['min_zoom']) ?? 0;
          for (final p in feature.decodePoint()) {
            // Tiles overlap a little. Each keeps only its own part.
            if (p[0] < 0 || p[1] < 0 || p[0] >= extent || p[1] >= extent) continue;
            final small = kind == NameKind.town && people > 0 && people <= 4;
            names.add(
              MapName(
                small ? NameKind.village : kind,
                text,
                from * 100 - people,
                Float64List.fromList([x(p[0]), y(p[1])]),
              ),
            );
          }
        case VectorTileGeomType.LINESTRING:
          for (final line in feature.decodeLineString()) {
            if (line.length < 2) continue;
            names.add(
              MapName(
                kind,
                shortened(text),
                0,
                Float64List.fromList([
                  for (final p in line) ...[x(p[0]), y(p[1])],
                ]),
              ),
            );
          }
        default:
      }
    }
  }
  return names;
}

int? _number(VectorTileValue? value) =>
    (value?.intValue ?? value?.uintValue ?? value?.sintValue)?.toInt() ??
    (value?.doubleValue ?? value?.floatValue)?.round();

/// A street's name with its last word as it is on the sign: "Russell St".
String shortened(String name) {
  final space = name.lastIndexOf(' ');
  if (space < 0) return name;
  final short = _short[name.substring(space + 1)];
  return short == null ? name : '${name.substring(0, space)} $short';
}

const _short = {
  'Alley': 'Aly', 'Avenue': 'Ave', 'Boulevard': 'Blvd', 'Bypass': 'Byp', 'Causeway': 'Cswy', 'Circle': 'Cir', //
  'Court': 'Ct', 'Crescent': 'Cres', 'Crossing': 'Xing', 'Drive': 'Dr', 'Expressway': 'Expy', 'Freeway': 'Fwy',
  'Heights': 'Hts', 'Highway': 'Hwy', 'Lane': 'Ln', 'Parkway': 'Pkwy', 'Place': 'Pl', 'Road': 'Rd', 'Square': 'Sq',
  'Street': 'St', 'Terrace': 'Ter',
};

/// A name with a spot on the map.
class PlacedName {
  PlacedName(this.name, this.at, this.slope);

  final MapName name;

  /// Its middle, in worlds. Past 1 is the same world again, further east.
  final Offset at;

  /// The way its street runs, clockwise from the east on a map with north up.
  /// Null for a point, which is always level.
  final double? slope;

  bool? _turned;

  /// Goes on reading the way [before], the same name in the same place, did.
  void _goOn(PlacedName before) {
    final slope = this.slope, old = before.slope, turned = before._turned;
    if (slope == null || old == null || turned == null) return;
    _turned = _around(slope - old - (turned ? math.pi : 0)).abs() > math.pi / 2;
  }

  /// How far to turn it on a map that is itself turned by [rotation].
  double angle(double rotation) {
    final slope = this.slope;
    if (slope == null) return -rotation;
    // Straight up the screen a name reads from the bottom. A little past that it
    // stays as it is, or it would flip back and forth with every sway of the car.
    var turned = _turned ?? false;
    final sway = _turned == null ? 0 : _sway;
    final lean = _around(slope + rotation + (turned ? math.pi : 0));
    if (lean > _most + sway || lean <= _most - math.pi - sway) turned = !turned;
    _turned = turned;
    return turned ? slope + math.pi : slope;
  }

  static const _most = 80 * math.pi / 180, _sway = 8 * math.pi / 180;
}

/// [angle] from -π to π.
double _around(double angle) => angle - 2 * math.pi * (angle / (2 * math.pi)).roundToDouble();

/// The [names] there is room for at [zoom], in the part of the map [within],
/// which is in worlds. The first of each kind and rank has the first choice.
///
/// It goes by the map and not by the screen, so names stay where they are
/// while the map moves. A street's name that is at the same place in [before]
/// goes on reading the way it did there.
List<PlacedName> placeNames(
  Iterable<MapName> names, {
  required double zoom,
  required double rotation,
  required Rect within,
  required Size Function(MapName name) measure,
  List<PlacedName> before = const [],
}) {
  final world = 256 * math.pow(2, zoom).toDouble(), step = zoom.round();
  final order =
      [
        for (final (i, n) in names.indexed)
          if (step >= n.kind.from) (i, n),
      ]..sort((a, b) {
        final (i, p) = a;
        final (j, q) = b;
        if (p.kind != q.kind) return p.kind.index - q.kind.index;
        if (p.rank != q.rank) return p.rank - q.rank;
        // The long roads first: they are the ones that go somewhere.
        if (p.length != q.length) return q.length.compareTo(p.length);
        return i - j;
      });
  final room = _Room(), placed = <PlacedName>[];
  final said = <String, List<Offset>>{};
  final earlier = <String, List<PlacedName>>{};
  for (final p in before) {
    if (p._turned != null) (earlier[p.name.text] ??= []).add(p);
  }

  bool put(MapName name, Offset at, double? slope, Size size) {
    final spot = at * world, others = said[name.text] ??= [];
    if (others.any((b) => (b - spot).distance < name.kind.wide)) return false;
    // A little air around it.
    if (!room.take(spot, size.width / 2 + 5, size.height / 2 + 2, slope ?? -rotation)) return false;
    others.add(spot);
    final here = PlacedName(name, at, slope);
    for (final p in earlier[name.text] ?? const <PlacedName>[]) {
      if ((p.at - at).distance * world < 150) here._goOn(p);
    }
    placed.add(here);
    return true;
  }

  for (final (_, name) in order) {
    // The world again to the east and to the west, for a map across the date line.
    for (var turn = (within.left - name.box.right).ceil(); turn <= (within.right - name.box.left).floor(); turn++) {
      final aside = Offset(turn.toDouble(), 0), box = name.box.shift(aside);
      if (box.bottom < within.top || box.top > within.bottom) continue;
      if (name.isPoint) {
        put(name, box.topLeft, null, measure(name));
        continue;
      }
      final length = name.length * world;
      // The shortest a street can be and still be seen to be the one that is meant.
      if (length < 24) continue;
      final size = measure(name);
      if (length < size.width * 0.6) continue;
      // Along a road that goes on and on, it is said again and again.
      final times = math.max(1, (length / 600).floor());
      for (var part = 0; part < times; part++) {
        for (final spot in const [0.5, 0.25, 0.75]) {
          final along = (part + spot) / times;
          final middle = name.at(along) + aside;
          if (!within.contains(middle)) continue;
          // The straight line under the whole name, not the bend in its middle.
          final reach = math.min(size.width / 2 / length, 0.5);
          final from = name.at(along - reach), to = name.at(along + reach), run = to - from;
          if (run.distance == 0) continue;
          final centre = (from + to) / 2 + aside;
          if ((centre - middle).distance * world > size.height) continue; // across a corner
          if (put(name, (centre + middle) / 2, math.atan2(run.dy, run.dx), size)) break;
        }
      }
    }
  }
  return placed;
}

/// The places taken: boxes, each turned its own way, found by where they are.
class _Room {
  static const _cell = 128.0;
  final _cells = <(int, int), List<_Box>>{};

  bool take(Offset at, double halfWidth, double halfHeight, double angle) {
    final box = _Box(at, halfWidth, halfHeight, math.cos(angle), math.sin(angle));
    final cells = [
      for (var x = ((at.dx - box.across) / _cell).floor(); x <= ((at.dx + box.across) / _cell).floor(); x++)
        for (var y = ((at.dy - box.down) / _cell).floor(); y <= ((at.dy + box.down) / _cell).floor(); y++) (x, y),
    ];
    if (cells.any((c) => _cells[c]?.any(box.touches) ?? false)) return false;
    for (final c in cells) {
      (_cells[c] ??= []).add(box);
    }
    return true;
  }
}

class _Box {
  _Box(this.at, this.halfWidth, this.halfHeight, this.cos, this.sin);

  final Offset at;
  final double halfWidth, halfHeight, cos, sin;

  double get across => halfWidth * cos.abs() + halfHeight * sin.abs();
  double get down => halfWidth * sin.abs() + halfHeight * cos.abs();

  /// How far it reaches along the direction ([x], [y]).
  double _reach(double x, double y) => halfWidth * (x * cos + y * sin).abs() + halfHeight * (y * cos - x * sin).abs();

  /// Two boxes are apart when they are along one of their four sides.
  bool touches(_Box other) {
    final d = other.at - at;
    for (final (x, y) in [(cos, sin), (-sin, cos), (other.cos, other.sin), (-other.sin, other.cos)]) {
      if ((d.dx * x + d.dy * y).abs() >= _reach(x, y) + other._reach(x, y)) return false;
    }
    return true;
  }
}

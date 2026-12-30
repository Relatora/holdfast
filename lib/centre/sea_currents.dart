/// How the sea flows: the numbers in the picture that the server makes of it
/// every day (server/sea_currents.go), and the lines they are drawn with.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'world_event.dart' show dayAndMonth;

/// The currents of one day, for the whole world.
class SeaCurrents {
  /// The first column is at 179.875 west and the last row at 89.875 south, as
  /// the picture is of every other cell of a finer one.
  SeaCurrents(int wide, int high, Uint8List bytes) : this._(wide, high, bytes, -179.875, -89.875);

  SeaCurrents._(this.wide, this.high, this.bytes, this._west, this._south) : assert(bytes.length == wide * high * 4);

  /// Null for a picture that isn't one of these.
  static Future<SeaCurrents?> read(ui.Image image) async {
    final bytes = await image.toByteData();
    return bytes == null || image.width != image.height * 2
        ? null
        : SeaCurrents(image.width, image.height, bytes.buffer.asUint8List());
  }

  final int wide, high;
  final Uint8List bytes;

  /// The middle of the first column, and of the last row.
  final double _west, _south;

  /// What the ends of the scale stand for, in metres a second.
  static const _fastest = 3.0;

  static double _speed(int byte) {
    final part = (byte - 128) / 127;
    return part * part.abs() * _fastest;
  }

  static int _byte(double speed) => (128 + speed.sign * math.sqrt(math.min(speed.abs(), _fastest) / _fastest) * 127).round();

  /// The same sea with four cells made into one. The eddies even out, and what
  /// is left is what goes on for a thousand kilometres.
  late final SeaCurrents _coarser = () {
    final w = wide ~/ 2, h = high ~/ 2, out = Uint8List(w * h * 4);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        var east = 0.0, north = 0.0, known = 0;
        for (final i in [
          (y * 2 * wide + x * 2) * 4,
          (y * 2 * wide + x * 2 + 1) * 4,
          ((y * 2 + 1) * wide + x * 2) * 4,
          ((y * 2 + 1) * wide + x * 2 + 1) * 4,
        ]) {
          if (bytes[i + 2] == 0) continue;
          known++;
          east += _speed(bytes[i]);
          north += _speed(bytes[i + 1]);
        }
        // No water where most of it is land: a line would run ashore.
        if (known < 3) continue;
        final i = (y * w + x) * 4;
        out[i] = _byte(east / known);
        out[i + 1] = _byte(north / known);
        out[i + 2] = 255;
      }
    }
    final cell = 180 / high;
    return SeaCurrents._(w, h, out, _west + cell / 2, _south + cell / 2);
  }();

  /// What to draw lines through that are [apart] degrees from each other.
  SeaCurrents _smoothFor(double apart) => apart > 180 / high * 3 && high > 45 ? _coarser._smoothFor(apart) : this;

  /// How the water goes at a place, in metres a second, or null on land, near
  /// the coast and where nobody knows.
  Flow? at(double lon, double lat) {
    final x = (lon - _west) / 360 * wide, y = (high - 1) - (lat - _south) / 180 * high;
    final left = x.floor(), top = y.floor(), fx = x - left, fy = y - top;
    var east = 0.0, north = 0.0, known = 0.0;
    for (final (dx, dy, share) in [
      (0, 0, (1 - fx) * (1 - fy)),
      (1, 0, fx * (1 - fy)),
      (0, 1, (1 - fx) * fy),
      (1, 1, fx * fy),
    ]) {
      // At a pole, the last there is.
      final row = (top + dy).clamp(0, high - 1);
      final i = (row * wide + (left + dx) % wide) * 4;
      if (bytes[i + 2] == 0) continue;
      known += share;
      east += _speed(bytes[i]) * share;
      north += _speed(bytes[i + 1]) * share;
    }
    // Nearer to land than to water.
    if (known < 0.5) return null;
    return Flow(east / known, north / known);
  }

  /// The lines are worked out for one part of the world at a time, when it first
  /// comes into sight: for all of it at once, the globe would stop for a moment.
  static const part = 30;
  final _lines = <(double, int, int), List<CurrentLine>>{};

  /// Whether [lines] has them ready.
  bool hasLines(double apart, int west, int south) => _lines.containsKey((apart, west, south));

  /// The lines to draw, about [apart] degrees from each other, in the part of
  /// the world that goes east and north from [west] and [south].
  List<CurrentLine> lines(double apart, int west, int south) => _lines[(apart, west, south)] ??= _trace(apart, west, south);

  List<CurrentLine> _trace(double apart, int west, int south) {
    // The same lines every time, and in no rows that the eye would find.
    final chance = math.Random(west * 1000 + south), lines = <CurrentLine>[], sea = _smoothFor(apart);
    for (var lat = south.toDouble(); lat < south + part; lat += apart) {
      final step = apart / math.max(0.1, math.cos(lat * math.pi / 180));
      for (var lon = west.toDouble(); lon < west + part; lon += step) {
        final x = lon + chance.nextDouble() * step, y = lat + chance.nextDouble() * apart;
        final line = x < west + part && y < south + part ? CurrentLine._from(sea, x, y, apart, chance.nextDouble()) : null;
        if (line != null) lines.add(line);
      }
    }
    return lines;
  }
}

/// How water moves, in metres a second.
class Flow {
  const Flow(this.east, this.north);
  final double east, north;

  double get speed => math.sqrt(east * east + north * north);
  double get knots => speed * 3600 / 1852;

  /// Where it goes to, in degrees from north. Winds are named by where they
  /// come from, currents by where they go.
  double get towards => (math.atan2(east, north) * 180 / math.pi + 360) % 360;
}

/// What to say of a place in the sea. [day] is when it was like this.
({String title, String detail}) seaStatement(SeaCurrents sea, DateTime day, double lon, double lat) {
  final flow = sea.at(lon, lat);
  if (flow == null) {
    return (
      title: 'No current known here',
      detail: 'They are measured on the open sea, and not close to a coast or under ice.',
    );
  }
  const points = ['north', 'north-east', 'east', 'south-east', 'south', 'south-west', 'west', 'north-west'];
  final knots = flow.knots;
  return (
    title: knots < 0.1
        ? 'Hardly any current'
        : '${knots.toStringAsFixed(1)} knots, going ${points[((flow.towards + 22.5) ~/ 45) % 8]}',
    detail:
        'The current as it was on ${dayAndMonth(day)}, from satellites. Tides, and what the wind adds, '
        'are not in it. For planning, not for navigation.',
  );
}

/// The way that something adrift would take from one place.
class CurrentLine {
  CurrentLine._(this.points, this.speed, this.phase) : ball = Float32List(points.length ~/ 2 * 3) {
    for (var i = 0; i < length; i++) {
      final a = points[i * 2] * math.pi / 180, b = points[i * 2 + 1] * math.pi / 180;
      ball[i * 3] = math.cos(b) * math.cos(a);
      ball[i * 3 + 1] = math.cos(b) * math.sin(a);
      ball[i * 3 + 2] = math.sin(b);
    }
  }

  /// Longitude and latitude, by turns.
  final Float32List points;

  /// The same places as points on a ball of radius one, three numbers each:
  /// a globe that moves can't do the sums for thousands of them every frame.
  final Float32List ball;

  int get length => points.length ~/ 2;

  /// In metres a second, at its beginning.
  final double speed;

  /// How far along its movement is when that of the first begins, 0 to 1, so
  /// that they don't all start at once.
  final double phase;

  static const _steps = 10;

  /// Slower than this is as good as still, and only noise.
  static const _still = 0.06;

  static CurrentLine? _from(SeaCurrents sea, double lon, double lat, double apart, double phase) {
    final start = sea.at(lon, lat);
    if (start == null || start.speed < _still) return null;
    // Fast water gets a longer line. Not in step with the speed, which
    // would leave most of the sea with dots.
    final step = apart * 0.24 * math.sqrt(math.min(start.speed, 1.5) / 0.3).clamp(0.7, 2);
    final points = <double>[lon, lat];
    Flow? flow = start;
    for (var i = 0; i < _steps && flow != null && flow.speed >= _still; i++) {
      lon += flow.east / flow.speed * step / math.max(0.1, math.cos(lat * math.pi / 180));
      lat += flow.north / flow.speed * step;
      if (lat.abs() > 88) break;
      points
        ..add(lon)
        ..add(lat);
      flow = sea.at(lon, lat);
    }
    return points.length < 6 ? null : CurrentLine._(Float32List.fromList(points), start.speed, phase);
  }
}

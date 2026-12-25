/// Small solid vehicles, drawn from any side.
///
/// A model is a stack of flat slices, like a contour map of a car: each is
/// an outline seen from above, at a height. Drawn from the ground up, each a
/// little higher on the screen than the one below, they add up to a solid
/// thing that turns with the road and leans with the map. That needs no 3D
/// engine and no pictures to load, and takes any colour of paint.
library;

import 'dart:math' as math;
import 'dart:ui';

import 'vehicle.dart';

/// One outline at one height, and what is painted on it.
class _Slice {
  _Slice(this.z, this.shapes);
  final double z;
  final List<(Path, Color)> shapes;
}

/// A vehicle in one paint, ready to draw. Lengths are pixels at scale 1;
/// forward is up (-y).
class VehicleModel {
  VehicleModel._(this._slices, this.length, this.width, this.size);

  final List<_Slice> _slices;
  final double length, width;

  /// The outlines it is stacked up from: a height, and what is painted there.
  Iterable<(double z, List<(Path, Color)> shapes)> get slices => _slices.map((s) => (s.z, s.shapes));

  /// People are drawn larger than life beside cars, or they'd be lost on
  /// the road.
  final double size;

  static final Map<(Vehicle, Color, bool), VehicleModel> _made = {};

  /// The model of [vehicle] painted [paint]. [stride] is a walker's step,
  /// from -1 (left foot forward) to 1. [night] paints it in reds only.
  static VehicleModel of(Vehicle vehicle, Color paint, {double stride = 0, bool night = false}) {
    if (vehicle == Vehicle.person) return _Builder(paint, night).person(stride);
    // A screen has one vehicle and the picker a handful.
    if (_made.length > 40) _made.clear();
    return _made[(vehicle, paint, night)] ??= _Builder(paint, night).build(vehicle);
  }

  /// Draws it at the origin, turned [angle] radians from straight up, on
  /// ground that leans away by [lean].
  void paint(Canvas canvas, {required double angle, required double lean, double scale = 1}) {
    final squash = math.cos(lean), rise = math.sin(lean);
    canvas.save();
    canvas.scale(scale * size);
    // Something tall is drawn above the spot it stands on: bring it back to
    // the middle, half the way.
    canvas.translate(0, _slices.last.z * rise * 0.4);
    // Its shadow on the road.
    canvas.save();
    canvas.scale(1, squash);
    canvas.rotate(angle);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: width + 5, height: length + 5),
        Radius.circular(width / 2.4),
      ),
      Paint()
        ..color = const Color(0x73000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.restore();
    final brush = Paint()..isAntiAlias = true;
    for (final slice in _slices) {
      canvas.save();
      canvas.translate(0, -slice.z * rise);
      canvas.scale(1, squash);
      canvas.rotate(angle);
      for (final (path, color) in slice.shapes) {
        canvas.drawPath(path, brush..color = color);
      }
      canvas.restore();
    }
    canvas.restore();
  }
}

/// Puts the slices together.
class _Builder {
  /// At night brightness is all there is to tell paints apart, so even black
  /// is painted light enough to see.
  _Builder(Color paint, this.night) : paint = night ? Color.lerp(paint, const Color(0xFFFFFFFF), 0.45)! : paint;

  final Color paint;
  final bool night;
  final List<_Slice> _slices = [];

  Color get _glass => _tone(const Color(0xFF16222A));
  Color get _tyre => _tone(const Color(0xFF14181B));
  Color get _tail => _tone(const Color(0xFFFF3B30));
  Color get _head => _tone(const Color(0xFFFFF6D6));

  /// Night vision keeps the eye used to the dark: reds only, by brightness.
  Color _tone(Color c) {
    if (!night) return c;
    final l = c.computeLuminance();
    return Color.lerp(const Color(0xFF240000), const Color(0xFFFF4A3A), math.sqrt(l))!.withValues(alpha: c.a);
  }

  /// The paint in more or less light: 1 as it is, lower in shade, higher
  /// catching the sun.
  Color _lit(double light, [Color? of]) {
    final c = of ?? paint;
    return _tone(
      light <= 1
          ? Color.lerp(const Color(0xFF0B1013), c, light)!
          : Color.lerp(c, const Color(0xFFFFFFFF), (light - 1).clamp(0.0, 1.0))!,
    );
  }

  void _add(double z, List<(Path, Color)> shapes) => _slices.add(_Slice(z, shapes));

  /// A rounded box seen from above, its middle [at] behind the centre.
  /// [nose] narrows the front.
  static Path _box(double width, double length, {double at = 0, double round = 5, double nose = 0, double x = 0}) {
    final w = width / 2, top = at - length / 2, bottom = at + length / 2, r = math.min(round, w);
    final f = w - nose;
    return Path()
      ..moveTo(x - f + r, top)
      ..lineTo(x + f - r, top)
      ..quadraticBezierTo(x + f, top, x + f + nose * 0.4, top + r)
      ..quadraticBezierTo(x + w, top + r + nose * 2, x + w, top + r + nose * 4)
      ..lineTo(x + w, bottom - r)
      ..quadraticBezierTo(x + w, bottom, x + w - r, bottom)
      ..lineTo(x - w + r, bottom)
      ..quadraticBezierTo(x - w, bottom, x - w, bottom - r)
      ..lineTo(x - w, top + r + nose * 4)
      ..quadraticBezierTo(x - w, top + r + nose * 2, x - f - nose * 0.4, top + r)
      ..quadraticBezierTo(x - f, top, x - f + r, top)
      ..close();
  }

  /// Something on both sides: lights, wheels, mirrors.
  static Path _pair(double x, double y, double w, double h, {double round = 1}) => Path()
    ..addRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(-x, y), width: w, height: h), Radius.circular(round)),
    )
    ..addRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(x, y), width: w, height: h), Radius.circular(round)),
    );

  static Path _oval(double w, double h, {double x = 0, double y = 0}) =>
      Path()..addOval(Rect.fromCenter(center: Offset(x, y), width: w, height: h));

  VehicleModel build(Vehicle vehicle) => switch (vehicle) {
    Vehicle.car => _car(),
    Vehicle.suv => _suv(),
    Vehicle.pickup => _pickup(),
    Vehicle.van => _van(),
    Vehicle.camper => _camper(),
    Vehicle.motorbike => _twoWheels(motor: true),
    Vehicle.bike => _twoWheels(motor: false),
    Vehicle.train => _train(),
    Vehicle.person => person(0),
    Vehicle.arrow => _arrow(),
  };

  /// Wheels, and the body up to the height of the windows.
  void _body(double w, double l, double top, {double nose = 1.6, double round = 5}) {
    for (var z = 0.0; z < 4; z++) {
      _add(z, [
        (_pair(w / 2 - 1.2, -l * 0.31, 4.4, 9, round: 2), _tyre),
        (_pair(w / 2 - 1.2, l * 0.31, 4.4, 9, round: 2), _tyre),
        if (z >= 2) (_box(w - 1, l - 2, nose: nose, round: round), _lit(0.45)),
      ]);
    }
    for (var z = 4.0; z <= top; z++) {
      final lights = z >= top - 3 && z < top;
      _add(z, [
        (_box(w, l, nose: nose, round: round), _lit(z == top ? 1.0 : 0.62 + 0.3 * (z - 4) / (top - 4))),
        if (lights) (_pair(w / 2 - 3.4, l / 2 - 0.7, 5, 2.2), _tail),
        if (lights) (_pair(w / 2 - 4.2, -l / 2 + 1, 4.6, 2.4), _head),
      ]);
    }
  }

  /// The windows, narrowing upwards, and the roof over them.
  void _cabin(double w, double from, double to, {required double front, required double back, double slope = 0.9}) {
    for (var z = from; z <= to; z++) {
      final up = z - from;
      final f = front + up * slope, b = back - up * slope * 0.55;
      _add(z, [(_box(w - up * 0.5, b - f, at: (f + b) / 2, round: 4), z == to ? _lit(1.12) : _glass)]);
      if (z > from && z < to) {
        // The pillars between the windows.
        _slices.last.shapes.add((_pair((w - up * 0.5) / 2 - 0.4, (f + b) / 2 + 1, 1.6, 2.4), _lit(0.8)));
      }
    }
  }

  VehicleModel _done(double length, double width, {double size = 1}) => VehicleModel._(_slices, length, width, size);

  VehicleModel _car() {
    _body(21, 46, 9);
    // The bonnet's crease and the mirrors.
    _add(9.2, [(_box(12, 11, at: -15, round: 4, nose: 1), _lit(1.12)), (_pair(11.2, -6, 3, 2.4), _lit(0.8))]);
    _cabin(18.5, 10, 15, front: -9, back: 17, slope: 1.5);
    return _done(46, 21);
  }

  VehicleModel _suv() {
    _body(23, 47, 11);
    _add(11.2, [(_box(13, 10, at: -16, round: 4, nose: 1), _lit(1.12)), (_pair(12.4, -8, 3, 2.6), _lit(0.8))]);
    _cabin(21, 12, 18, front: -11, back: 23, slope: 0.8);
    _add(19, [(_pair(8, 5, 1.4, 22), _lit(0.5))]);
    return _done(47, 23);
  }

  VehicleModel _pickup() {
    _body(23, 52, 9);
    // The bed: a dark floor with walls around it.
    final bed = _box(17.5, 21, at: 13.5, round: 2);
    for (var z = 10.0; z <= 12; z++) {
      _add(z, [
        (_box(23, 52, nose: 1.6), _lit(z == 12 ? 1.0 : 0.85)),
        (bed, _lit(0.12)),
        if (z < 12) (_pair(9.2, 25.4, 4, 2.2), _tail),
      ]);
    }
    _add(12.2, [(_box(14, 11, at: -18, round: 4, nose: 1), _lit(1.12)), (_pair(12.6, -10, 3, 2.6), _lit(0.8))]);
    _cabin(20.5, 13, 19, front: -13, back: 3, slope: 0.9);
    return _done(52, 23);
  }

  VehicleModel _van() {
    _body(23, 52, 11, nose: 1);
    // Windows all round at the front, and a window in each back door.
    for (var z = 12.0; z <= 22; z++) {
      final up = z - 12, front = -22 + up * 0.8;
      final roof = z == 22;
      _add(z, [
        (_box(23 - up * 0.2, 26 - front, at: (26 + front) / 2, round: 4), roof ? _lit(1.12) : _lit(0.94)),
        if (up < 8) (_box(22.4 - up * 0.2, 13, at: front + 5.4, round: 4), _glass),
        if (up > 1 && up < 7) (_pair(5, 25.4, 7, 1.8), _glass),
      ]);
    }
    return _done(52, 23);
  }

  VehicleModel _camper() {
    const cream = Color(0xFFF1EDE2);
    _body(23, 56, 9, nose: 1);
    for (var z = 10.0; z <= 25; z++) {
      final up = z - 10;
      final cab = up < 9;
      _add(z, [
        // The living space, over the cab as well from the bed up.
        (
          _box(24, cab ? 40 : 50, at: cab ? 8 : 3, round: 3),
          z == 25
              ? _lit(1, cream)
              : up >= 3 && up <= 5
              ? _lit(0.95)
              : _lit(0.86, cream),
        ),
        if (cab) (_box(21 - up * 0.3, 15 - up * 0.8, at: -17.5 + up * 0.4, round: 4), up < 1 ? _lit(1) : _glass),
        if (up >= 7 && up <= 12) (_box(12, 1.8, at: 27.4, round: 1), _glass),
        if (up >= 7 && up <= 12) (_pair(11.8, 8, 1.4, 12), _glass),
      ]);
    }
    // A hatch and a solar panel.
    _add(26, [
      (_box(9, 9, at: -8, round: 2), _lit(0.8, cream)),
      (_box(14, 14, at: 12, round: 1), _tone(const Color(0xFF27405C))),
    ]);
    return _done(56, 24);
  }

  VehicleModel _twoWheels({required bool motor}) {
    final l = motor ? 40.0 : 36.0, wheel = motor ? 4.6 : 2.2, r = motor ? 7.0 : 7.5;
    for (var z = 0.0; z <= r * 2; z++) {
      // A wheel is a circle on its edge: long in the middle, short at the
      // top and the bottom.
      final long = 2 * math.sqrt(math.max(0, r * r - (z - r) * (z - r)));
      _add(z, [
        if (long > 0) (_box(wheel, long + 1, at: -l / 2 + r, round: 1.5), _tyre),
        if (long > 0) (_box(wheel, long + 1, at: l / 2 - r, round: 1.5), _tyre),
        if (motor && z >= 4 && z <= 11) (_box(9, 22, at: 0, round: 4), z < 7 ? _lit(0.3) : _lit(0.75)),
        if (!motor && z >= 6 && z <= 12) (_box(2.6, 19 - (z - 9).abs(), round: 1), _lit(0.9)),
        if (motor && z >= 10 && z <= 13) (_box(5, 2, at: l / 2 - 3, round: 1), _tail),
      ]);
    }
    final seat = r * 2;
    if (motor) {
      for (var z = 11.0; z <= seat + 1; z++) {
        _add(z, [
          (_box(10.5, 18, at: -6, round: 5, nose: 1.5), _lit(z > seat ? 1.12 : 0.95)),
          (_box(8, 13, at: 9, round: 3), _lit(0.25)),
        ]);
      }
    } else {
      _add(seat - 1, [(_box(4, 7, at: 7, round: 2), _lit(0.2))]);
    }
    final bars = seat + 2;
    _add(bars, [
      (_box(motor ? 19 : 16, 2, at: -9.5, round: 1), _lit(0.35)),
      (_pair(motor ? 9 : 7.4, -8.6, 2.4, 4), _tyre),
    ]);
    _add(bars + 0.5, [(_oval(3.4, 3.4, y: -11), _head)]);
    // Whoever rides it, leaning forward.
    const trousers = Color(0xFF2E3B47), skin = Color(0xFFD9A47C);
    for (var z = seat - 5; z < seat + 3; z++) {
      _add(z, [(_pair(motor ? 5.4 : 4, 3 - (z - seat) * 0.4, 4, 9, round: 2), _tone(trousers))]);
    }
    for (var up = 0.0; up <= 9; up++) {
      final y = 6 - up * 0.75;
      _add(seat + 3 + up, [
        if (up >= 4 && up <= 6) (_pair(motor ? 7.6 : 6.6, y - 6, 2.8, 10, round: 1.4), _lit(0.62)),
        (_oval(up < 7 ? 13 : 11, 8.5, y: y), _lit(0.72 + up * 0.04)),
      ]);
    }
    for (var up = 0.0; up <= 6; up++) {
      final round = 2 * math.sqrt(math.max(0, 16 - (up - 3) * (up - 3)));
      final helmet = motor || up >= 3;
      _add(seat + 12 + up, [
        (_oval(round, round + 0.8, y: -2.4), helmet ? _lit(up > 4 ? 1.12 : 0.95) : _tone(skin)),
        if (motor && up >= 2 && up <= 3) (_oval(round - 1, 3, y: -4.6), _glass),
      ]);
    }
    return _done(l, motor ? 13 : 9, size: 1.3);
  }

  VehicleModel _train() {
    const l = 66.0, w = 20.0;
    for (var z = 0.0; z < 4; z++) {
      _add(z, [(_box(w - 5, l - 8, round: 3), _tyre)]);
    }
    for (var z = 4.0; z <= 20; z++) {
      final up = z - 4;
      // The nose draws back as it rises, and the roof rounds over.
      final front = -l / 2 + math.max(0, up - 3) * 0.75;
      final side = w - math.max(0, up - 12) * 1.3;
      final windows = up >= 7 && up <= 11;
      _add(z, [
        (
          _box(side, l / 2 - front, at: (l / 2 + front) / 2, round: 6, nose: 2.6),
          windows
              ? _glass
              : up >= 2 && up <= 4
              ? _lit(1.35)
              : _lit(up > 12 ? 1.08 : 0.72 + up * 0.02),
        ),
        // Doors break the band of windows, and the back is a flat end.
        if (windows) (_box(side + 0.2, 5, at: 4, round: 0.5), _lit(0.95)),
        if (windows) (_box(side - 8, 2, at: l / 2 - 0.8, round: 0.5), _lit(0.95)),
        if (up >= 4 && up <= 5) (_pair(6, -l / 2 + 2.6, 4, 3), _head),
        if (up >= 4 && up <= 5) (_pair(7, l / 2 - 0.8, 3.4, 2), _tail),
      ]);
    }
    _add(21, [(_box(6, 13, at: 8, round: 1.5), _lit(0.5)), (_box(6, 9, at: -9, round: 1.5), _lit(0.5))]);
    return _done(l, w);
  }

  /// Somebody walking: a leg and the other arm swing forward together.
  VehicleModel person(double stride) {
    const trousers = Color(0xFF2E3B47), shoes = Color(0xFF14181B), skin = Color(0xFFD9A47C), hair = Color(0xFF3B2A20);
    for (var z = 0.0; z < 13; z++) {
      // The feet swing the most, the hips not at all.
      final swing = stride * 6 * (1 - z / 13);
      final shoe = z < 2;
      Path leg(double x, double y) => _oval(shoe ? 4.6 : 4.8, shoe ? 8.5 : 5.4, x: x, y: y - (shoe ? 1 : 0));
      _add(z, [(leg(-2.9, -swing), _tone(shoe ? shoes : trousers)), (leg(2.9, swing), _tone(shoe ? shoes : trousers))]);
    }
    for (var up = 0.0; up <= 13; up++) {
      final hand = up < 2, swing = stride * 5 * (1 - up / 13);
      _add(12 + up, [
        if (up < 12) (_oval(3.8, 4.4, x: -7.8, y: swing), hand ? _tone(skin) : _lit(0.7)),
        if (up < 12) (_oval(3.8, 4.4, x: 7.8, y: -swing), hand ? _tone(skin) : _lit(0.7)),
        (_oval(up < 11 ? 13 : 15 - (up - 11) * 3, 8), _lit(up > 11 ? 1.08 : 0.7 + up * 0.025)),
        // A pack on the back.
        if (up >= 3 && up <= 11) (_box(9.5, 5, at: 5.4, round: 2), _lit(up == 11 ? 0.55 : 0.38)),
      ]);
    }
    for (var up = 0.0; up <= 8; up++) {
      final round = 2 * math.sqrt(math.max(0, 20 - (up - 4) * (up - 4)));
      _add(26 + up, [
        (_oval(round, round + 0.6, y: -0.6), _tone(skin)),
        (_oval(round + 0.4, up > 4 ? round + 1 : round * 0.62, y: up > 4 ? -0.4 : 1.8), _tone(hair)),
      ]);
    }
    return _done(12, 15, size: 1.55);
  }

  /// The plain arrow: the clearest of all at a glance.
  VehicleModel _arrow() {
    Path arrow(double k) => Path()
      ..moveTo(0, -26 * k)
      ..lineTo(19 * k, 18 * k)
      ..lineTo(0, 8 * k)
      ..lineTo(-19 * k, 18 * k)
      ..close();
    for (var z = 0.0; z <= 5; z++) {
      _add(z, [(arrow(1), _lit(z == 5 ? 1 : 0.6))]);
    }
    return _done(34, 26);
  }
}

/// A net of places over the whole world and where they fall on screen, for
/// what is laid over it like a cloth: the night, the ice on the sea, and the
/// flat map while it bends into a globe.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'globe_view.dart';

const _degree = math.pi / 180;

/// It lies straight under the view, so that all places of a column are as far
/// east of the middle, whichever way the globe is turned. Then a column and a
/// row have their sines once, and a place takes a few multiplications. Worked
/// out place by place ([GlobeView.project]) it was half of what turning the
/// globe took.
class GlobeNet {
  GlobeNet(this.view) {
    final mx = view.middle.dx, my = view.middle.dy;
    for (var c = 0, each = view.perDegree; c <= columns && view.isFlat; c++) {
      for (var r = 0, i = c; r <= rows; r++, i += columns + 1) {
        positions[i * 2] = mx + east(c) * each;
        positions[i * 2 + 1] = my + (view.lat - north(r)) * each;
        front[i] = 1;
      }
    }
    if (view.isFlat) return;
    final patch = math.max(1e-3, 1 - view.flat);
    final size = lerpDouble(view.radius, view.perDegree / _degree, view.flat)! / patch;
    final sinA = Float64List(columns + 1), cosA = Float64List(columns + 1);
    for (var c = 0; c <= columns; c++) {
      sinA[c] = math.sin(east(c) * _degree * patch);
      cosA[c] = math.cos(east(c) * _degree * patch);
    }
    final sinM = math.sin(view.lat * _degree * patch), cosM = math.cos(view.lat * _degree * patch);
    for (var r = 0, i = 0; r <= rows; r++) {
      final b = north(r) * _degree * patch, sinB = math.sin(b), cosB = math.cos(b);
      for (var c = 0; c <= columns; c++, i++) {
        positions[i * 2] = mx + cosB * sinA[c] * size;
        positions[i * 2 + 1] = my - (cosM * sinB - sinM * cosB * cosA[c]) * size;
        front[i] = sinM * sinB + cosM * cosB * cosA[c];
      }
    }
  }

  static const columns = 120, rows = 60;
  static const places = (columns + 1) * (rows + 1);

  /// How far column [c] is east of the middle. Just short of half way round,
  /// so that both ends stay on their side.
  static double east(int c) => (c / columns * 2 - 1) * 179.999;

  /// How far north row [r] is.
  static double north(int r) => 90 - r / rows * 180;

  final GlobeView view;

  /// Where each place is on screen, row by row, and how far it is turned
  /// towards you.
  final positions = Float32List(places * 2), front = Float32List(places);

  static final _cells = Uint16List(columns * rows * 6);

  /// The cloth itself, without what is round the back: it would show through
  /// the front. [beyond] leaves out everything closer to the equator.
  Vertices vertices({Int32List? colors, Float32List? texture, double beyond = 0}) {
    var n = 0;
    for (var r = 0; r < rows; r++) {
      if (beyond > 0 && north(r).abs() <= beyond && north(r + 1).abs() <= beyond) continue;
      for (var c = 0, a = r * (columns + 1); c < columns; c++, a++) {
        final b = a + 1, d = a + columns + 1, e = d + 1;
        if (front[a] + front[b] + front[d] + front[e] <= 0) continue;
        _cells
          ..[n] = a
          ..[n + 1] = b
          ..[n + 2] = d
          ..[n + 3] = b
          ..[n + 4] = e
          ..[n + 5] = d;
        n += 6;
      }
    }
    return Vertices.raw(
      VertexMode.triangles,
      positions,
      colors: colors,
      textureCoordinates: texture,
      indices: Uint16List.sublistView(_cells, 0, n),
    );
  }
}

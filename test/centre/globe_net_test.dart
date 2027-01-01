import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/globe/globe_net.dart';
import 'package:holdfast/centre/globe/globe_view.dart';

void main() {
  for (final flat in [0.0, 0.01, 0.4, 0.97, 1.0]) {
    test('the net falls where the places do, $flat of the way to a map', () {
      for (final (lon, lat) in [(-82.4, 43.0), (179.5, -71.0), (0.0, 0.0)]) {
        final view = GlobeView(size: const Size(1280, 760), lon: lon, lat: lat, zoom: 1.7, flat: flat, covered: 84);
        final net = GlobeNet(view);
        for (var r = 0, i = 0; r <= GlobeNet.rows; r++) {
          for (var c = 0; c <= GlobeNet.columns; c++, i++) {
            final (at, front) = view.project(lon + GlobeNet.east(c), GlobeNet.north(r));
            expect(net.positions[i * 2], closeTo(at.dx, 0.02), reason: 'row $r, column $c');
            expect(net.positions[i * 2 + 1], closeTo(at.dy, 0.02), reason: 'row $r, column $c');
            expect(net.front[i], closeTo(front, 1e-5));
          }
        }
      }
    });
  }
}

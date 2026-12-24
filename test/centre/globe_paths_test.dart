import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/globe/globe_paths.dart';
import 'package:holdfast/centre/globe/globe_view.dart';
import 'package:holdfast/centre/globe/world_outline.dart';

void main() {
  final world = WorldOutline.decode(ByteData.sublistView(File('assets/world/outline.bin').readAsBytesSync()));
  const size = Size(900, 800);

  test('the bundled outline is the world', () {
    expect(world.isLand(-100, 45), isTrue, reason: 'North America');
    expect(world.isLand(90, 60), isTrue, reason: 'Siberia');
    expect(world.isLand(0, -89.5), isTrue, reason: 'the South Pole');
    expect(world.isLand(0, 89), isFalse, reason: 'the North Pole');
    expect(world.isLand(-150, 0), isFalse, reason: 'the Pacific');
    expect(world.borders.length, greaterThan(200));
  });

  /// How many of [tries] points of the screen are painted as something else
  /// than what is there. Within a quarter of a degree of a coast either will
  /// do: straight lines on a globe and on a map are not the same.
  int wrong(GlobeView view, math.Random random, int tries) {
    final path = landPath(world, view);
    var wrong = 0;
    for (var i = 0; i < tries; i++) {
      final point = Offset(random.nextDouble() * size.width, random.nextDouble() * size.height);
      final place = view.placeAt(point);
      if (place == null) continue;
      if (path.contains(point) == world.isLand(place.longitude, place.latitude)) continue;
      final off = world.shores.map((s) => s.distanceTo(place.longitude, place.latitude)).reduce(math.min);
      if (off * math.cos(place.latitude * math.pi / 180) > 0.25) wrong++;
    }
    return wrong;
  }

  test('land is where it is, from every side', () {
    final random = math.Random(7);
    for (var i = 0; i < 400; i++) {
      final view = GlobeView(size: size, lon: random.nextDouble() * 360 - 180, lat: random.nextDouble() * 180 - 90);
      expect(wrong(view, random, 12), 0, reason: 'from ${view.lon}, ${view.lat}');
    }
  });

  test('land is where it is over the poles and with a coast right behind', () {
    final random = math.Random(8);
    final coast = world.land.reduce((a, b) => a.length > b.length ? a : b);
    for (var i = 0; i < coast.length; i += coast.length ~/ 300) {
      // Exactly opposite a point of the coast, and right above one.
      for (final side in [180.0, 0.0]) {
        final view = GlobeView(
          size: size,
          lon: lonFrom(coast.lon[i] + side, 0),
          lat: side == 0 ? coast.lat[i] : -coast.lat[i],
        );
        expect(wrong(view, random, 12), 0, reason: 'from ${view.lon}, ${view.lat}');
      }
    }
    for (final lat in [90.0, -90.0, 89.99, -89.99]) {
      expect(wrong(GlobeView(size: size, lon: 12, lat: lat), random, 200), 0, reason: 'from $lat');
    }
  });

  test('land is where it is on the flat map, across the cut', () {
    final random = math.Random(9);
    for (final lon in [0.0, 100.0, 179.0, -179.0, -95.0]) {
      expect(wrong(GlobeView(size: size, lon: lon, lat: 10, flat: 1), random, 400), 0, reason: 'around $lon');
    }
  });

  test('a point goes to its place and back, on the globe and on the flat map', () {
    for (final flat in [0.0, 1.0]) {
      final view = GlobeView(size: size, lon: 170, lat: 20, zoom: 2, flat: flat);
      for (final (lon, lat) in [(170.0, 20.0), (-175.0, 5.0), (150.0, 45.0)]) {
        final back = view.placeAt(view.project(lon, lat).$1)!;
        expect(back.longitude, closeTo(lon, 1e-6));
        expect(back.latitude, closeTo(lat, 1e-6));
      }
    }
    expect(GlobeView(size: size).placeAt(Offset.zero), isNull, reason: 'beside the globe');
  });

  test('a view takes a moment to work out, not a frame', () {
    final watch = Stopwatch()..start();
    for (var i = 0; i < 60; i++) {
      final view = GlobeView(size: size, lon: i * 6.0, lat: 15);
      landPath(world, view);
      linePath(world.shores, view, closed: true);
      linePath(world.borders, view, closed: false);
    }
    // Generous, for a busy computer in a debug build.
    expect(watch.elapsedMilliseconds / 60, lessThan(16));
  });
}

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/map/map_layers.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/regions/region.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/terrain/height_shelf.dart';
import 'package:holdfast/terrain/height_shelf_io.dart';
import 'package:holdfast/terrain/height_tile.dart';
import 'package:holdfast/terrain/heights.dart';
import 'package:holdfast/terrain/relief.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryShelf implements HeightShelf {
  final Map<String, Uint8List> files = {};
  @override
  Future<bool> has(String name) async => files.containsKey(name);
  @override
  Future<Uint8List?> read(String name) async => files[name];
  @override
  Future<void> write(String name, Uint8List bytes) async => files[name] = bytes;
  @override
  Future<void> trim({int limit = 0}) async {}
}

const _ink = ReliefInk(
  shade: 0x000000,
  light: 0xFFFFFF,
  line: 0x804000,
  halo: 0xFFFFFF,
  shadeStrength: 1,
  lightStrength: 1,
  lineStrength: 1,
);

/// Ground that is [height] high at each spot, counted from the map's corner.
Future<HeightTile?> Function(int, int, int) _ground(double Function(double x, double y) height) =>
    (z, x, y) async {
      final out = Float32List(HeightTile.side * HeightTile.side);
      for (var r = 0; r < HeightTile.side; r++) {
        for (var c = 0; c < HeightTile.side; c++) {
          out[r * HeightTile.side + c] = height(x * 256.0 + c + 0.5, y * 256.0 + r + 0.5);
        }
      }
      return HeightTile(out);
    };

int _alpha(ReliefPicture p, int size, int x, int y) => p.pixels[(y * size + x) * 4 + 3];

void main() {
  test('reads a height out of a pixel', () {
    // 128 * 256 is sea level.
    final rgba = Uint8List(HeightTile.side * HeightTile.side * 4);
    for (var i = 0; i < rgba.length; i += 4) {
      rgba[i] = 128;
      rgba[i + 1] = 182;
      rgba[i + 2] = 128;
    }
    expect(HeightTile.fromPixels(rgba).at(10, 10), 182.5);
  });

  group('climbing', () {
    test('adds up the hills and leaves out the noise', () {
      final climb = Climb.over([100, 101, 99, 130, 160, 158, 161, 120, 119, 121, 150]);
      expect(climb.up, closeTo(92, 3));
      expect(climb.down, closeTo(42, 3));
      expect(climb.words, 'Climbs about 90 m, drops 40 m');
    });

    test('says when there is nothing to climb', () {
      expect(Climb.over([180, 182, 179, 181]).words, 'Flat all the way');
      expect(Climb.over([100, 90, 60]).words, 'Drops about 40 m');
      expect(Climb.over(const []).flat, isTrue);
    });
  });

  group('drawing', () {
    test('level ground stays clear', () async {
      final job = await planRelief(13, 2220, 3003, of: _ground((x, y) => 182), ink: _ink, size: 64);
      final picture = drawRelief(job!);
      expect(picture.pixels.every((v) => v == 0), isTrue);
      expect(picture.labels, isEmpty);
    });

    test('a slope away from the sun is dark, one towards it light', () async {
      // Ground that falls to the south-east lies away from the north-west.
      final away = await planRelief(8, 69, 93, of: _ground((x, y) => 60000 - (x + y) * 1.0 + 0.0), ink: _ink, size: 32);
      final towards = await planRelief(8, 69, 93, of: _ground((x, y) => (x + y) * 1.0), ink: _ink, size: 32);
      final dark = drawRelief(away!), light = drawRelief(towards!);
      int red(ReliefPicture p) => p.pixels[(16 * 32 + 16) * 4];
      expect(_alpha(dark, 32, 16, 16), greaterThan(0));
      expect(red(dark), 0);
      expect(_alpha(light, 32, 16, 16), greaterThan(0));
      expect(red(light), _alpha(light, 32, 16, 16));
    });

    test('two tiles side by side meet without a seam', () async {
      double hills(double x, double y) => 300 + 80 * math.sin(x / 40) + 60 * math.cos(y / 30);
      // The spline looks at the neighbours, so the last column of one and
      // the first of the next are a pixel apart, not a jump apart.
      final left = drawRelief((await planRelief(14, 100, 100, of: _ground(hills), ink: _ink, size: 128))!);
      final right = drawRelief((await planRelief(14, 101, 100, of: _ground(hills), ink: _ink, size: 128))!);
      final whole = drawRelief((await planRelief(13, 50, 50, of: _ground(hills), ink: _ink, size: 256))!);
      expect(whole.pixels, isNotEmpty);
      var jump = 0.0, inside = 0.0;
      for (var y = 0; y < 128; y++) {
        jump += (_alpha(left, 128, 127, y) - _alpha(right, 128, 0, y)).abs();
        inside += (_alpha(left, 128, 126, y) - _alpha(left, 128, 127, y)).abs();
      }
      expect(jump, lessThan(inside * 1.6 + 128));
    });

    test('lines carry their height', () async {
      // Half a height to a pixel: 0.5 m up with each one to the east.
      final job = await planRelief(13, 100, 100, of: _ground((x, y) => x - 50 * 256), ink: _ink, size: 256);
      final labels = drawRelief(job!).labels;
      expect(labels, isNotEmpty);
      for (final label in labels) {
        expect(label.meters % 50, 0);
        expect((label.x * 0.5 - label.meters).abs(), lessThan(3));
        // The line runs north to south, and so do its metres.
        expect(label.angle.abs(), closeTo(math.pi / 2, 0.05));
      }
    });

    test('uses coarser heights where the fine ones are missing', () async {
      final all = _ground((x, y) => 500 + x);
      final job = await planRelief(13, 2220, 3003, of: (z, x, y) async => z > 10 ? null : all(z, x, y), ink: _ink, size: 32);
      expect(job, isNotNull);
      expect(job!.span, 256 / 8);
      expect(await planRelief(13, 2220, 3003, of: (z, x, y) async => null, ink: _ink), isNull);
    });
  });

  group('heights', () {
    const sarnia = LatLng(42.975, -82.40);
    HeightTile level(double h) => HeightTile(Float32List(256 * 256)..fillRange(0, 256 * 256, h));

    test('come from the network once, then from the device', () async {
      var asked = 0;
      final shelf = _MemoryShelf();
      final gate = NetworkGate();
      Heights make() => Heights(
        gate: gate,
        shelf: shelf,
        client: GatedClient(gate, MockClient((request) async {
          asked++;
          expect(request.url.path, startsWith('/elevation-tiles-prod/terrarium/12/'));
          return http.Response.bytes([1], 200);
        })),
        decode: (_) async => level(182),
      );
      expect(await make().at(sarnia), 182);
      gate.online = false;
      expect(await make().at(sarnia), 182);
      expect(asked, 1);
    });

    test('send nothing in offline mode', () async {
      final gate = NetworkGate(online: false);
      final heights = Heights(
        gate: gate,
        shelf: _MemoryShelf(),
        client: MockClient((_) async => fail('asked the network')),
        decode: (_) async => level(1),
      );
      expect(await heights.at(sarnia), isNull);
      expect(await heights.climb([sarnia, const LatLng(42.98, -82.40)]), isNull);
    });

    test('two askers for one tile both get it', () async {
      final heights = Heights(
        gate: NetworkGate(),
        shelf: _MemoryShelf(),
        client: MockClient((_) async => http.Response.bytes([1], 200)),
        decode: (_) async => level(7),
      );
      final both = await Future.wait([heights.tile(12, 1, 1), heights.tile(12, 1, 1)]).timeout(const Duration(seconds: 5));
      expect(both.map((t) => t!.at(0, 0)), [7, 7]);
    });

    test('under a downloaded map are kept, and picked up again after the signal goes', () async {
      const town = Region(
        id: 'town',
        name: 'Town',
        level: RegionLevel.city,
        west: -82.5,
        south: 42.9,
        east: -82.3,
        north: 43.0,
        approxBytes: 0,
      );
      final wanted = Heights.tilesUnder(town).length;
      expect(wanted, inInclusiveRange(20, 700));
      final shelf = _MemoryShelf();
      final gate = NetworkGate();
      var left = 10;
      final heights = Heights(
        gate: gate,
        shelf: shelf,
        client: GatedClient(gate, MockClient((_) async => left-- > 0 ? http.Response.bytes([1], 200) : http.Response('', 503))),
        decode: (_) async => level(1),
      );
      await heights.keep([town]);
      expect(shelf.files.length, lessThan(wanted));
      expect(shelf.files.length, 10);
    });

    test('a country never fetches more than its share', () {
      const land = Region(
        id: 'land',
        name: 'Land',
        level: RegionLevel.country,
        west: -141,
        south: 41,
        east: -52,
        north: 83,
        approxBytes: 0,
      );
      expect(Heights.tilesUnder(land).length, lessThanOrEqualTo(700));
    });
  });

  test('the shelf lets go of the oldest when it is full', () async {
    final home = await Directory.systemTemp.createTemp('heights');
    addTearDown(() => home.delete(recursive: true));
    final shelf = DeviceHeightShelf(home: () async => home);
    for (var i = 0; i < 10; i++) {
      await shelf.write('$i.png', Uint8List(1000));
    }
    expect(await shelf.read('3.png'), hasLength(1000));
    expect(await shelf.read('missing.png'), isNull);
    await shelf.trim(limit: 5000);
    final left = [for (var i = 0; i < 10; i++) await shelf.has('$i.png')].where((has) => has).length;
    expect(left, inInclusiveRange(1, 5));
  });

  test('hills are off until asked for, and stay as you left them', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    expect(settings.showsLayer(MapLayer.terrain), isFalse);
    expect(settings.showsLayer(MapLayer.places), isTrue);
    settings.showLayer(MapLayer.terrain, true);
    expect((await AppSettings.load()).showsLayer(MapLayer.terrain), isTrue);
    settings.showLayer(MapLayer.terrain, false);
    expect(settings.showsLayer(MapLayer.terrain), isFalse);
  });
}

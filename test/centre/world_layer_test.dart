/// The ice on the sea: fetched once, kept, given up when it is too old, and
/// where it belongs on the globe, the map, and half way between them.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/globe/globe_look.dart';
import 'package:holdfast/centre/globe/globe_painter.dart';
import 'package:holdfast/centre/globe/globe_view.dart';
import 'package:holdfast/centre/globe/world_outline.dart';
import 'package:holdfast/centre/world_feed.dart';
import 'package:holdfast/centre/world_layer.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'centre_harness.dart';

/// Ice north of 75 degrees and south of 65, and nowhere else.
Future<ui.Image> _ice() {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..drawColor(const ui.Color(0xFF000000), ui.BlendMode.src)
    ..drawRect(const ui.Rect.fromLTWH(0, 0, 360, 15), ui.Paint()..color = const ui.Color(0xFFFFFFFF))
    ..drawRect(const ui.Rect.fromLTWH(0, 155, 360, 25), ui.Paint()..color = const ui.Color(0xFFFFFFFF));
  return recorder.endRecording().toImage(360, 180);
}

String _world(DateTime day, {String file = 'ice-20261228-00.png'}) => jsonEncode({
  'now': DateTime.now().toUtc().toIso8601String(),
  'from': DateTime.now().subtract(const Duration(days: 7)).toUtc().toIso8601String(),
  'sources': [
    {'name': 'Ash', 'kinds': ['eruption'], 'ok': DateTime.now().toUtc().toIso8601String()},
  ],
  'events': <Object>[],
  'layers': [
    {'id': 'ice', 'name': 'Ice center', 'day': day.toUtc().toIso8601String(), 'file': file},
    {'id': 'from the future', 'name': 'Someone', 'day': day.toUtc().toIso8601String(), 'file': 'later.png'},
  ],
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final outline = WorldOutline.decode(ByteData.sublistView(File('assets/world/outline.bin').readAsBytesSync()));

  group('getting it', () {
    late MemoryShelf shelf;
    late List<String> asked;
    late Uint8List png;
    var body = '', status = 200;

    Future<WorldFeed> feed() async => WorldFeed(
      prefs: await SharedPreferences.getInstance(),
      gate: NetworkGate(),
      server: 'http://server',
      shelf: shelf,
      client: MockClient((r) async {
        asked.add(r.url.path);
        return r.url.path == '/v1/world' ? http.Response(body, 200) : http.Response.bytes(png, status);
      }),
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      shelf = MemoryShelf();
      asked = [];
      status = 200;
      png = (await (await _ice()).toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      body = _world(DateTime.now().subtract(const Duration(days: 1)));
    });

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    test('once, and only while somebody looks at the globe', () async {
      final first = await feed();
      first.look(); // a line in a list, which has no use for it
      await until(() => first.picture != null);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(asked, ['/v1/world']);

      first.watched = true;
      await until(() => first.layer('ice') != null);
      expect(asked, ['/v1/world', '/v1/world/layers/ice-20261228-00.png']);
      expect(first.picturesOf('ice')!.width, 360);
      expect(first.layer('ice')!.source, 'Ice center');
      first.watched = false;
      expect(first.picturesOf('ice'), isNull);
      first.dispose();

      // The next time the app is opened: from the device, before any answer.
      asked.clear();
      final next = await feed();
      next.watched = true;
      await until(() => next.layer('ice') != null);
      expect(next.layer('ice'), isNotNull);
      expect(asked.where((path) => path.contains('layers')), isEmpty);
      next.dispose();
    });

    test('not when it is weeks old', () async {
      body = _world(DateTime.now().subtract(const Duration(days: 15)));
      final it = await feed();
      it.watched = true;
      await until(() => it.picture != null);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(it.picture!.layers.first.isLate(DateTime.now()), isTrue);
      expect(it.layer('ice'), isNull);
      expect(asked, ['/v1/world']);
      it.dispose();
    });

    test('a page that is no picture, or a name that leads elsewhere, does no harm', () async {
      status = 404;
      final it = await feed();
      it.watched = true;
      await until(() => asked.length > 1);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(it.layer('ice'), isNull);
      expect(shelf.files, isEmpty);
      it.dispose();
      for (final file in ['../settings.png', 'a/b.png', 'x.exe', '']) {
        expect(WorldLayer.fromJson({'id': 'ice', 'name': 'x', 'day': '2026-12-28T00:00:00Z', 'file': file}), isNull);
      }
      expect(WorldPicture.fromJson(jsonDecode(body)).layers, hasLength(2));
    });
  });

  test('it lies where there is ice, seen as a globe, as a map and in between', () async {
    final ice = await _ice(), artist = GlobeArtist(outline);
    const size = ui.Size(400, 400);
    Future<ByteData> draw(GlobeView view, GlobeLook look, {bool on = true}) async {
      final recorder = ui.PictureRecorder();
      artist.paint(
        ui.Canvas(recorder),
        GlobeFrame(
          view: view,
          look: look,
          layers: GlobeLayers(night: false, borders: false, ice: on),
          ice: ice,
          events: const [],
          time: DateTime.utc(2026, 6, 21, 12),
          seconds: 1,
          moving: false,
        ),
      );
      return (await (await recorder.endRecording().toImage(400, 400)).toByteData())!;
    }

    for (final look in GlobeLook.values) {
      for (final (how, flat) in [('globe', 0.0), ('unrolling', 0.5), ('map', 1.0)]) {
        for (final (lon, lat, isIce) in [
          (-160.0, 82.0, true), // the Arctic Ocean
          (-120.0, -70.0, true), // off Marie Byrd Land
          (-38.0, 20.0, false), // the Atlantic
          (-150.0, 60.0, false), // land in Alaska
          (170.0, 60.0, false), // the Bering Sea
          (-40.0, 77.0, false), // Greenland is land, whatever the ice says
        ]) {
          final view = GlobeView(size: size, lon: lon, lat: lat * 0.8, flat: flat);
          final at = view.spot(lon, lat).at;
          if (!(ui.Offset.zero & size).deflate(2).contains(at)) continue; // a map shows less of the poles
          final offset = (at.dy.round() * 400 + at.dx.round()) * 4;
          final withIce = await draw(view, look), without = await draw(view, look, on: false);
          expect(
            withIce.getUint32(offset) != without.getUint32(offset),
            isIce,
            reason: '$look as a $how at $lat, $lon',
          );
        }
      }
    }
    artist.dispose();
  });
}

/// Draws the command centre's globe, to look at.
///
///     flutter test tool/render_globe_test.dart --dart-define=WORLD=world.json --dart-define=ICE=ice.png --dart-define=SEA=currents.png
///
/// Writes build/globe-*.png: each look from a few sides, over a pole, half
/// way to a flat map, and flat. WORLD is a saved answer of /v1/world;
/// without it there are a few made-up events. ICE is the file of its layer
/// of sea ice, and SEA that of the currents.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/globe/globe_look.dart';
import 'package:holdfast/centre/globe/globe_painter.dart';
import 'package:holdfast/centre/globe/globe_view.dart';
import 'package:holdfast/centre/globe/world_outline.dart';
import 'package:holdfast/centre/sea_currents.dart';
import 'package:holdfast/centre/world_event.dart';
import 'package:holdfast/centre/world_feed.dart';
import 'package:material_ui/material_ui.dart' show Canvas, Paint;

const _world = String.fromEnvironment('WORLD'), _ice = String.fromEnvironment('ICE'), _sea = String.fromEnvironment('SEA');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('globe', () async {
    final font = FontLoader('Barlow')..addFont(rootBundle.load('assets/fonts/Barlow-SemiBold.ttf'));
    await font.load();
    final outline = WorldOutline.decode(ByteData.sublistView(File('assets/world/outline.bin').readAsBytesSync()));
    var now = DateTime.utc(2026, 12, 24, 15);
    var all = _madeUp(now);
    if (_world.isNotEmpty) {
      final picture = WorldPicture.fromJson(jsonDecode(File(_world).readAsStringSync()));
      now = picture.now;
      final fires = picture.events.where((e) => e.kind == WorldKind.fire).toList();
      all = [
        ...picture.events.where((e) => e.kind != WorldKind.fire && e.showsAt(now)),
        for (final g in FireGroup.of(fires)) ?g.at(now),
      ];
    }
    all.sort((a, b) => b.rank(now).compareTo(a.rank(now)));

    Future<ui.Image?> read(String file) async => file.isEmpty
        ? null
        : (await (await ui.instantiateImageCodec(File(file).readAsBytesSync())).getNextFrame()).image;
    final ice = await read(_ice), flowing = await read(_sea);
    final currents = flowing == null ? null : await SeaCurrents.read(flowing);

    const size = Size(780, 700);
    final views = [
      GlobeView(size: size, lon: 125, lat: 5),
      GlobeView(size: size, lon: -75, lat: 20, zoom: 1.6),
      GlobeView(size: size, lon: -72, lat: 80),
      GlobeView(size: size, lon: 20, lat: -80),
      GlobeView(size: size, lon: -45, lat: -62, zoom: 3),
      GlobeView(size: size, lon: -60, lat: 66, zoom: 3),
      GlobeView(size: size, lon: 125, lat: 5, flat: 0.2),
      GlobeView(size: size, lon: 125, lat: 5, flat: 0.55),
      GlobeView(size: size, lon: 125, lat: 5, flat: 1),
    ];
    for (final look in GlobeLook.values) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final artist = GlobeArtist(outline);
      GlobeFrame frame(GlobeView view) => GlobeFrame(
        view: view,
        look: look,
        layers: const GlobeLayers(),
        ice: ice,
        currents: currents,
        events: all,
        time: now,
        seconds: 4.2,
        pixelRatio: 2,
        selected: all.first.id,
        selectedFor: 1.8,
      );
      // It draws one kind of mark a frame until it has them all.
      for (var i = 0; i < 24; i++) {
        final spare = ui.PictureRecorder();
        artist.paint(Canvas(spare), frame(views[i % views.length]));
        spare.endRecording().dispose();
      }
      for (final (i, view) in views.indexed) {
        canvas
          ..save()
          ..translate(i % 3 * size.width, i ~/ 3 * size.height)
          ..drawRect(Offset.zero & size, Paint()..color = look.stage);
        artist.paint(canvas, frame(view));
        canvas.restore();
      }
      final image = await recorder.endRecording().toImage(size.width.toInt() * 3, size.height.toInt() * (views.length / 3).ceil());
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('build/globe-${look.name}.png').writeAsBytesSync(png!.buffer.asUint8List());
    }
  });
}

List<WorldEvent> _madeUp(DateTime now) => [
  for (final (i, (kind, name, lat, lon, level)) in const [
    (WorldKind.quake, 'Mindanao', 6.0, 126.0, 3),
    (WorldKind.eruption, 'Sangay', -2.0, -78.3, 2),
    (WorldKind.storm, 'Grant', -13.0, 100.0, 2),
    (WorldKind.flood, 'Indonesia', 3.0, 98.0, 2),
    (WorldKind.drought, 'Brazil', -10.0, -50.0, 2),
    (WorldKind.fire, 'Australia', -31.0, 146.0, 1),
    (WorldKind.solar, '', 80.8, -72.8, 2),
    (WorldKind.tsunami, 'Kuril Islands', 28.0, 146.0, 3),
    (WorldKind.weather, 'California, Nevada, Oregon', 40.0, -120.0, 2),
    (WorldKind.weather, 'Quebec', 52.0, -72.0, 1),
    (WorldKind.weather, 'Korea', 37.0, 110.0, 3),
  ].indexed)
    WorldEvent(
      id: '$i',
      kind: kind,
      name: name,
      lat: lat,
      lon: lon,
      level: level,
      from: now.subtract(const Duration(hours: 5)),
      at: now,
      facts: switch (kind) {
        WorldKind.quake => const {'magnitude': 7.1, 'depthKm': 33},
        WorldKind.solar => const {'g': 3},
        WorldKind.tsunami => const {'magnitude': 7.2, 'state': 'threat'},
        WorldKind.weather => const {'what': 'Blizzard warning', 'alerts': 7},
        _ => const {},
      },
    ),
];

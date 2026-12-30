/// The moving scenes on the globe: which event gets which, that they loop
/// without a jump, keep to reds at night, and leave each other room.
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/globe/globe_look.dart';
import 'package:holdfast/centre/globe/globe_marks.dart';
import 'package:holdfast/centre/globe/globe_painter.dart';
import 'package:holdfast/centre/globe/globe_view.dart';
import 'package:holdfast/centre/globe/world_outline.dart';
import 'package:holdfast/centre/world_event.dart';

final _now = DateTime.utc(2026, 12, 29, 12);

WorldEvent _event(String id, WorldKind kind, double lat, double lon, {int level = 2, Map<String, Object?> facts = const {}}) =>
    WorldEvent(
      id: id,
      kind: kind,
      name: 'Somewhere',
      lat: lat,
      lon: lon,
      level: level,
      from: _now.subtract(const Duration(hours: 2)),
      at: _now,
      facts: facts,
    );

/// [draw] on 120 by 120 pixels.
Future<Uint8List> _pixels(void Function(ui.Canvas canvas) draw) async {
  final recorder = ui.PictureRecorder();
  draw(ui.Canvas(recorder));
  final image = await recorder.endRecording().toImage(120, 120);
  final bytes = (await image.toByteData())!;
  image.dispose();
  return bytes.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a weather alert shows what it is about', () {
    for (final (what, scene) in [
      ('Blizzard warning', MarkScene.snow),
      ('Avalanche warning', MarkScene.snow),
      ('Freezing rain warning', MarkScene.snow),
      ('High wind watch', MarkScene.wind),
      ('Storm warning', MarkScene.wind),
      ('Dust storm warning', MarkScene.wind),
      ('Heat warning', MarkScene.heat),
      ('Fire weather warning', MarkScene.heat),
      ('Cold warning', MarkScene.cold),
      ('High waves warning', MarkScene.waves),
      ('Heavy rain warning', MarkScene.rain),
      ('Rainfall warning', MarkScene.rain),
      ('Tornado watch', MarkScene.tornado),
      ('Typhoon warning', MarkScene.storm),
      ('Thunderstorm warning', MarkScene.thunder),
      ('Something new', MarkScene.thunder),
    ]) {
      final event = _event('a', WorldKind.weather, 0, 0, facts: {'what': what, 'alerts': 3});
      expect(MarkScene.of(event), scene, reason: what);
    }
    expect(MarkScene.of(_event('a', WorldKind.weather, 0, 0)), MarkScene.thunder);
  });

  test('storms turn the way they do on their side of the equator', () {
    expect(MarkScene.of(_event('a', WorldKind.storm, 15, 0)), MarkScene.storm);
    expect(MarkScene.of(_event('a', WorldKind.storm, -15, 0)), MarkScene.stormSouth);
  });

  testWidgets('every scene moves, and ends as it began', (tester) async {
    await tester.runAsync(() async {
      for (final scene in MarkScene.values) {
        Future<Uint8List> at(double t) =>
            _pixels((c) => paintMark(c, scene, const Offset(60, 88), 40, t, GlobeLook.dusk));
        int apart(Uint8List a, Uint8List b) {
          var sum = 0;
          for (var i = 0; i < a.length; i++) {
            sum += (a[i] - b[i]).abs();
          }
          return sum;
        }

        final first = await at(0), last = await at(0.9995), half = await at(0.4);
        expect(apart(first, half), greaterThan(40000), reason: '$scene stands still');
        expect(apart(first, last), lessThan(apart(first, half) * 0.35), reason: '$scene jumps where its loop closes');
      }
    });
  });

  testWidgets('night vision has reds only', (tester) async {
    await tester.runAsync(() async {
      for (final scene in MarkScene.values) {
        final pixels = await _pixels((c) => paintMark(c, scene, const Offset(60, 88), 40, 0.6, GlobeLook.night));
        var brightest = 0;
        for (var i = 0; i < pixels.length; i += 4) {
          final (r, g, b) = (pixels[i], pixels[i + 1], pixels[i + 2]);
          brightest = math.max(brightest, r);
          expect(g, lessThanOrEqualTo(r * 0.4 + 3), reason: '$scene');
          expect(b, lessThanOrEqualTo(r * 0.2 + 3), reason: '$scene');
        }
        expect(brightest, greaterThan(150), reason: '$scene can be seen');
      }
    });
  });

  group('on the globe', () {
    final outline = WorldOutline.decode(File('assets/world/outline.bin').readAsBytesSync().buffer.asByteData());
    const size = Size(390, 500);

    /// Draws [events] until everything is there.
    GlobeArtist draw(List<WorldEvent> events, {double zoom = 1, String? selected, bool moving = true, int frames = 30}) {
      final artist = GlobeArtist(outline);
      addTearDown(artist.dispose);
      for (var i = 0; i < frames; i++) {
        final recorder = ui.PictureRecorder();
        artist.paint(
          ui.Canvas(recorder),
          GlobeFrame(
            view: GlobeView(size: size, zoom: zoom),
            look: GlobeLook.dusk,
            layers: const GlobeLayers(),
            events: events,
            time: _now,
            seconds: i * 0.1,
            moving: moving,
            pixelRatio: 3,
            selected: selected,
            selectedFor: i * 0.1,
          ),
        );
        recorder.endRecording().dispose();
      }
      return artist;
    }

    final crowd = [for (var i = 0; i < 6; i++) _event('$i', WorldKind.flood, i * 0.5, i * 1.0)];

    test('where there is no room the strongest has its scene, and the rest are sparks', () {
      final artist = draw(crowd);
      expect(artist.drawn, hasLength(6), reason: 'each can still be tapped');
      expect(artist.drawn.where((d) => !d.isSpark).map((d) => d.event.id), ['0']);
      expect(draw(crowd, zoom: 8).drawn.where((d) => !d.isSpark).length, greaterThan(2), reason: 'closer by there is room');
    });

    test('the chosen one always has its scene', () {
      final artist = draw(crowd, selected: '4');
      expect(artist.drawn.where((d) => !d.isSpark).map((d) => d.event.id), ['4']);
    });

    test('a tap on the picture means it, and not only one on the ground under it', () {
      final artist = draw([_event('v', WorldKind.eruption, 0, 0, level: 3)]), mark = artist.drawn.single;
      expect(artist.eventAt(mark.spot.at)?.event.id, 'v');
      expect(artist.eventAt(mark.spot.at + mark.spot.up * (mark.size * 1.4))?.event.id, 'v');
      expect(artist.eventAt(mark.spot.at + Offset(mark.size * 3, 0)), isNull);
    });

    test('all kinds at once take less than 50 MB, and standing still hardly any', () {
      final all = [
        for (final (i, kind) in WorldKind.values.indexed) _event('k$i', kind, -40 + i * 7.0, i.isEven ? -30 : 30),
        for (final (i, what) in const [
          'Rain', 'High waves', 'Blizzard', 'Cold', 'Heat', 'Wind', 'Tornado', 'Typhoon', //
        ].indexed)
          _event('w$i', WorldKind.weather, -45 + i * 12.0, 0, facts: {'what': what}),
      ];
      expect(draw(all).marks.bytes, inExclusiveRange(20e6, 50e6));
      expect(draw(all, moving: false, frames: 1).marks.bytes, lessThan(1.5e6));
    });

    test('another theme lets go of the pictures of the last one', () {
      final artist = GlobeArtist(outline);
      addTearDown(artist.dispose);
      final events = [_event('v', WorldKind.eruption, 0, 0), _event('f', WorldKind.fire, 40, 30)];
      final took = <int>{};
      for (final look in [GlobeLook.dusk, GlobeLook.night, GlobeLook.day]) {
        for (var i = 0; i < 4; i++) {
          final recorder = ui.PictureRecorder();
          artist.paint(
            ui.Canvas(recorder),
            GlobeFrame(
              view: GlobeView(size: size),
              look: look,
              layers: const GlobeLayers(),
              events: events,
              time: _now,
              seconds: i * 0.1,
              pixelRatio: 3,
            ),
          );
          recorder.endRecording().dispose();
        }
        took.add(artist.marks.bytes);
      }
      expect(took, hasLength(1), reason: '$took');
    });

    test('no frame has to draw more than one sheet', () {
      final two = [_event('a', WorldKind.eruption, 30, 0), _event('b', WorldKind.fire, -30, 0)];
      final one = draw([two.first], frames: 1).marks.bytes;
      expect(draw(two, frames: 1).marks.bytes, one);
      expect(draw(two, frames: 2).marks.bytes, one * 2);
    });
  });
}

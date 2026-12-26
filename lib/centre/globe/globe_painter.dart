/// Draws the world: a globe with air around it, or a flat map, or one
/// turning into the other, with night on the side that has it and every
/// event moving in its place.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/animation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/rendering.dart' show Matrix4;

import '../../weather/solar_storm.dart' show StormLevel;
import '../world_event.dart';
import 'globe_look.dart';
import 'globe_paths.dart';
import 'globe_scenes.dart';
import 'globe_view.dart';
import 'world_outline.dart';

const _tau = 2 * math.pi;

/// What to leave on or off the globe.
class GlobeLayers {
  const GlobeLayers({this.night = true, this.borders = true, this.names = true, this.minor = true});

  /// All but what is named in [off].
  GlobeLayers.without(Set<String> off)
    : this(
        night: !off.contains('night'),
        borders: !off.contains('borders'),
        names: !off.contains('names'),
        minor: !off.contains('minor'),
      );
  final bool night, borders, names, minor;
}

/// An event as it was last drawn, to find what is under the pointer.
class DrawnEvent {
  const DrawnEvent(this.event, this.spot, this.size, this.reach, {this.along = const []});
  final WorldEvent event;
  final Spot spot;

  /// Of its picture, and how far around it a click still means it.
  final double size, reach;

  /// More places on screen where it is, for one that is a line.
  final List<Offset> along;

  double distanceTo(Offset point) =>
      along.fold((spot.at - point).distance, (least, at) => math.min(least, (at - point).distance));
}

/// Everything one frame is made of.
class GlobeFrame {
  const GlobeFrame({
    required this.view,
    required this.look,
    required this.layers,
    required this.events,
    required this.time,
    required this.seconds,
    this.moving = true,
    this.selected,
    this.selectedFor = 0,
    this.hovered,
  });

  final GlobeView view;
  final GlobeLook look;
  final GlobeLayers layers;

  /// The most important first.
  final List<WorldEvent> events;

  /// The moment shown, for the sun and for how fresh an earthquake is.
  final DateTime time;

  /// The clock everything moves by.
  final double seconds;
  final bool moving;

  final String? selected, hovered;

  /// Seconds since it was chosen.
  final double selectedFor;
}

/// Draws frames, and keeps what the next one can use again: the names, and
/// the world itself while it stands still.
class GlobeArtist {
  GlobeArtist(this.world);

  final WorldOutline world;

  /// What the last frame showed, on top last.
  List<DrawnEvent> drawn = const [];

  final _names = <(String, GlobeLook), (TextPainter, TextPainter)>{};
  ui.Picture? _still, _night;
  Object? _stillKey, _nightKey;
  ui.Image? _sheet;
  Object? _sheetKey;

  void dispose() {
    _still?.dispose();
    _night?.dispose();
    _sheet?.dispose();
    for (final (a, b) in _names.values) {
      a.dispose();
      b.dispose();
    }
    _names.clear();
  }

  DrawnEvent? eventAt(Offset point, {double slack = 6}) {
    DrawnEvent? best;
    var least = double.infinity;
    for (final d in drawn) {
      final off = d.distanceTo(point);
      if (off < d.reach + slack && off < least) {
        least = off;
        best = d;
      }
    }
    return best;
  }

  void paint(Canvas canvas, GlobeFrame f) {
    canvas
      ..save()
      ..clipRect(Offset.zero & f.view.size);
    _paintWorld(canvas, f);
    if (f.layers.night) _paintNight(canvas, f);
    _paintEvents(canvas, f);
    if (f.view.grown > 0.95) _paintNames(canvas, f);
    canvas.restore();
  }

  // ---- The world -------------------------------------------------------------

  static Object _viewKey(GlobeView v) => (v.size, v.lon, v.lat, v.zoom, v.flat, v.grown, v.covered);

  void _paintWorld(Canvas canvas, GlobeFrame f) {
    final v = f.view;
    if (!v.isGlobe && !v.isFlat) return _paintUnrolling(canvas, f);
    final key = (_viewKey(v), f.look, f.layers.borders);
    if (key != _stillKey) {
      _still?.dispose();
      final recorder = ui.PictureRecorder();
      _drawWorld(Canvas(recorder), v, f.look, borders: f.layers.borders);
      _still = recorder.endRecording();
      _stillKey = key;
    }
    canvas.drawPicture(_still!);
  }

  void _drawWorld(Canvas canvas, GlobeView v, GlobeLook look, {required bool borders}) {
    final ball = Rect.fromCircle(center: v.middle, radius: v.radius);
    final water = Paint();
    canvas.save();
    if (v.isGlobe) {
      _air(canvas, v, look, 1);
      water.shader = RadialGradient(
        center: const Alignment(-0.35, -0.4),
        radius: 0.8,
        colors: [look.sea, look.deep],
      ).createShader(ball);
      canvas
        ..drawOval(ball, water)
        ..clipPath(Path()..addOval(ball));
    } else {
      final top = v.onFlat(v.lon, 90).dy, bottom = v.onFlat(v.lon, -90).dy;
      final band = Rect.fromLTRB(0, top, v.size.width, bottom);
      water.shader = RadialGradient(radius: 0.9, colors: [look.sea, look.deep]).createShader(band);
      canvas
        ..drawRect(band, water)
        ..clipRect(band);
    }
    final fine = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    canvas
      ..drawPath(linePath(_grid, v, closed: false), fine..color = look.grid)
      ..drawPath(landPath(world, v), Paint()..color = look.land)
      ..drawPath(
        linePath(world.shores, v, closed: true),
        fine
          ..color = look.coast
          ..strokeWidth = 0.8,
      );
    if (borders) {
      canvas.drawPath(
        linePath(world.borders, v, closed: false),
        fine
          ..color = look.border
          ..strokeWidth = 1,
      );
    }
    canvas.restore();
  }

  static final _grid = [
    for (var lon = -180; lon < 180; lon += 15) OutlineLine([lon.toDouble(), -80, lon.toDouble(), 80]),
    for (var lat = -75; lat <= 75; lat += 15) OutlineLine([-180, lat.toDouble(), 180, lat.toDouble()]),
  ];

  void _air(Canvas canvas, GlobeView v, GlobeLook look, double strength) {
    final wide = Rect.fromCircle(center: v.middle, radius: v.radius * 1.17);
    canvas.drawOval(
      wide,
      Paint()
        ..shader = RadialGradient(
          colors: [
            look.air.withValues(alpha: 0),
            look.air.withValues(alpha: 0.42 * strength),
            look.air.withValues(alpha: 0),
          ],
          stops: const [0.7, 0.97 / 1.17, 1],
        ).createShader(wide),
    );
  }

  /// Between a globe and a map: a picture of the flat map on a net, bent as
  /// far as the world is ([GlobeView.project]).
  void _paintUnrolling(Canvas canvas, GlobeFrame f) {
    final v = f.view;
    final flat = GlobeView(size: const Size(2048, 1024), flat: 1);
    if (_sheetKey != (f.look, f.layers.borders)) {
      _sheet?.dispose();
      final recorder = ui.PictureRecorder();
      _drawWorld(Canvas(recorder), flat, f.look, borders: f.layers.borders);
      final picture = recorder.endRecording();
      _sheet = picture.toImageSync(2048, 1024);
      picture.dispose();
      _sheetKey = (f.look, f.layers.borders);
    }
    _air(canvas, v, f.look, math.max(0, 1 - v.flat * 3));
    // The sheet is exactly the world wide, so going past an edge of it comes
    // in again at the other.
    final net = _Net(v), texture = Float32List(net.positions.length);
    for (var i = 0; i < net.lons.length; i++) {
      texture[i * 2] = (net.lons[i] + 180) * flat.perDegree;
      texture[i * 2 + 1] = ((90 - net.lats[i]) * flat.perDegree).clamp(1, flat.size.height - 1);
    }
    final paint = Paint()
      ..shader = ImageShader(
        _sheet!,
        TileMode.repeated,
        TileMode.clamp,
        Matrix4.identity().storage,
        filterQuality: FilterQuality.medium,
      );
    canvas.drawVertices(net.vertices(texture: texture), BlendMode.srcOver, paint);
  }

  // ---- Night -----------------------------------------------------------------

  void _paintNight(Canvas canvas, GlobeFrame f) {
    final v = f.view;
    final key = (_viewKey(v), f.look, f.time.millisecondsSinceEpoch ~/ 60000);
    if (key != _nightKey) {
      _night?.dispose();
      final recorder = ui.PictureRecorder();
      _drawNight(Canvas(recorder), v, f.look, f.time);
      _night = recorder.endRecording();
      _nightKey = key;
    }
    canvas.drawPicture(_night!);
  }

  void _drawNight(Canvas canvas, GlobeView v, GlobeLook look, DateTime time) {
    final sun = sunAbove(time);
    final a = sun.$1 * math.pi / 180, b = sun.$2 * math.pi / 180;
    final sx = math.cos(b) * math.cos(a), sy = math.cos(b) * math.sin(a), sz = math.sin(b);
    final net = _Net(v), colors = Int32List(net.lons.length);
    for (var i = 0; i < colors.length; i++) {
      final p = net.lons[i] * math.pi / 180, q = net.lats[i] * math.pi / 180, c = math.cos(q);
      final high = c * math.cos(p) * sx + c * math.sin(p) * sy + math.sin(q) * sz;
      // From the last of the sun to 12 degrees under, when it is dark.
      final dark = ((0.02 - high) / 0.228).clamp(0.0, 1.0);
      colors[i] = look.dark.withValues(alpha: look.darkness * dark * dark * (3 - 2 * dark)).toARGB32();
    }
    if (v.isGlobe) canvas.clipPath(Path()..addOval(Rect.fromCircle(center: v.middle, radius: v.radius)));
    canvas.drawVertices(net.vertices(colors: colors), BlendMode.dst, Paint());
  }

  // ---- Events ----------------------------------------------------------------

  void _paintEvents(Canvas canvas, GlobeFrame f) {
    final v = f.view, short = math.min(v.size.width, v.size.height);
    final scale = math.pow(v.zoom, 0.4) * (short / 620).clamp(0.72, 1.25);
    final now = <DrawnEvent>[];
    // The weakest first, so that the strongest end up on top.
    for (final event in f.events.reversed) {
      if (event.isMinor && !f.layers.minor && event.id != f.selected) continue;
      if (event.kind == WorldKind.solar) {
        if (_paintAurora(canvas, f, event) case final lights?) now.add(lights);
        continue;
      }
      final spot = v.spot(event.lon, event.lat);
      if (spot.facing <= 0 || !(Offset.zero & v.size).inflate(80).contains(spot.at)) continue;
      // They come up one after the other as the globe arrives.
      final turn = (event.id.hashCode & 0xFF) / 0xFF;
      final grown = (v.grown * 2.4 - 0.9 - turn * 0.5).clamp(0.0, 1.0);
      final size = (event.isMinor ? 6 : 7 + event.level * 3) * scale * Curves.easeOutBack.transform(grown);
      if (size < 0.2) continue;
      final age = f.time.difference(event.from).inMinutes / 60;
      paintWorldEvent(canvas, spot, size, f.moving ? f.seconds : stillGlobe, event, f.look, age);
      if (spot.facing > 0.5) {
        final reach = switch (event.kind) {
          _ when event.isMinor => 9.0,
          WorldKind.storm || WorldKind.tsunami => size * 3,
          WorldKind.drought || WorldKind.outage => size * 2.2,
          _ => size * 1.7,
        };
        now.add(DrawnEvent(event, spot, size, reach));
      }
      if (event.id == f.selected) _mark(canvas, spot, size, f);
    }
    drawn = now;
  }

  /// A solar storm: lights in a ring around each magnetic pole, as far out as
  /// it reaches. Null when none of it is in sight.
  DrawnEvent? _paintAurora(Canvas canvas, GlobeFrame f, WorldEvent event) {
    final v = f.view, level = event.solarLevel ?? StormLevel.g1;
    final shown = Curves.easeOut.transform((v.grown * 2.4 - 1.2).clamp(0.0, 1.0));
    if (shown == 0) return null;
    final seen = paintAurora(
      canvas,
      v,
      f.look,
      reaches: level.reaches,
      strength: shown * (event.id == f.selected ? 1 : 0.8),
      t: f.moving ? f.seconds : stillGlobe,
    );
    if (seen.isEmpty) return null;
    // Its name goes by the part that is the most towards you.
    final near = seen.reduce((a, b) => (a.at - v.middle).distance < (b.at - v.middle).distance ? a : b);
    return DrawnEvent(event, near, 10, 10, along: [for (final s in seen) s.at]);
  }

  /// Around the chosen one: a wave going out as it is chosen, then a ring
  /// that turns.
  void _mark(Canvas canvas, Spot spot, double size, GlobeFrame f) {
    final wave = f.selectedFor / 2.2;
    onGround(canvas, spot, () {
      final ring = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = f.look.ink.withValues(alpha: spot.facing);
      final r = size * 2.6 + 4, turn = f.moving ? f.seconds * 0.4 : 0.0;
      for (var i = 0; i < 4; i++) {
        canvas.drawArc(Rect.fromCircle(center: Offset.zero, radius: r), i * _tau / 4 + turn, 0.7, false, ring);
      }
      if (f.moving && wave > 0 && wave < 1) {
        canvas.drawCircle(
          Offset.zero,
          r + wave * f.view.radius / f.view.zoom * 0.55,
          ring
            ..strokeWidth = 3
            ..color = (f.look.colorOf(f.events.firstWhere((e) => e.id == f.selected).kind)).withValues(
              alpha: (1 - wave) * spot.facing,
            ),
        );
      }
    });
  }

  /// Names the few that matter most, never one over another.
  void _paintNames(Canvas canvas, GlobeFrame f) {
    final size = f.view.size, taken = <Rect>[], most = size.width < 560 ? 3 : 7;
    // What is chosen or pointed at has its name first.
    final order = [
      ...drawn.where((d) => d.event.id == f.hovered || d.event.id == f.selected),
      if (f.layers.names) ...drawn.reversed.where((d) => !d.event.isMinor && d.event.id != f.hovered && d.event.id != f.selected),
    ];
    if (_names.length > 300) {
      for (final (a, b) in _names.values) {
        a.dispose();
        b.dispose();
      }
      _names.clear();
    }
    for (final d in order) {
      if (taken.length >= most) break;
      // Over the edge a name is far from what it names.
      if (d.spot.tilt < 0.25 && d.event.id != f.selected) continue;
      final (halo, text) = _names.putIfAbsent((d.event.title, f.look), () {
        TextPainter make(TextStyle style) => TextPainter(
          text: TextSpan(
            text: d.event.title,
            style: style.copyWith(fontFamily: 'Barlow', fontWeight: FontWeight.w600, fontSize: 15),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        return (
          make(
            TextStyle(
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 5
                ..strokeJoin = StrokeJoin.round
                ..color = f.look.halo.withValues(alpha: 0.85),
            ),
          ),
          make(TextStyle(color: f.look.ink)),
        );
      });
      var x = d.spot.at.dx + d.reach + 8;
      if (x + text.width > size.width - 8) x = d.spot.at.dx - d.reach - 8 - text.width;
      final box = Rect.fromLTWH(x, d.spot.at.dy - text.height / 2, text.width, text.height).inflate(4);
      if (box.left < 0 || box.right > size.width || box.top < 4 || box.bottom > size.height - f.view.covered) continue;
      if (taken.any(box.overlaps)) continue;
      taken.add(box);
      halo.paint(canvas, box.topLeft + const Offset(4, 4));
      text.paint(canvas, box.topLeft + const Offset(4, 4));
    }
  }
}

/// The place the sun is straight above at [time]: longitude and latitude.
/// To within a degree, which is a hair on a globe.
(double, double) sunAbove(DateTime time) {
  final u = time.toUtc(), day = u.difference(DateTime.utc(u.year)).inMinutes / 1440;
  final lat = -23.44 * math.cos(_tau / 365 * (day + 10));
  // The sun runs up to a quarter of an hour ahead of the clock, or behind.
  final b = _tau / 365 * (day - 81);
  final early = 9.87 * math.sin(2 * b) - 7.53 * math.cos(b) - 1.5 * math.sin(b);
  final hours = u.hour + (u.minute + early) / 60;
  return (lonFrom(180 - hours * 15, 0), lat);
}

/// A net of places over the world and where they fall on screen.
class _Net {
  _Net(this.view) {
    final n = (columns + 1) * (rows + 1);
    positions = Float32List(n * 2);
    lons = Float32List(n);
    lats = Float32List(n);
    front = Float32List(n);
    for (var r = 0, i = 0; r <= rows; r++) {
      for (var c = 0; c <= columns; c++, i++) {
        // Just short of half way round, so that both ends stay on their side.
        final off = (c / columns * 2 - 1) * 179.999;
        lons[i] = view.lon + off;
        lats[i] = 90 - r / rows * 180;
        final (at, towards) = view.project(lons[i], lats[i]);
        positions[i * 2] = at.dx;
        positions[i * 2 + 1] = at.dy;
        front[i] = towards;
      }
    }
  }

  final GlobeView view;
  static const columns = 120, rows = 60;
  late final Float32List positions, lons, lats, front;

  ui.Vertices vertices({Int32List? colors, Float32List? texture}) {
    final near = <int>[];
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < columns; c++) {
        final a = r * (columns + 1) + c, b = a + 1, d = a + columns + 1, e = d + 1;
        // Not what is round the back: it would show through the front.
        if (front[a] + front[b] + front[d] + front[e] > 0) near.addAll([a, b, d, b, e, d]);
      }
    }
    return ui.Vertices.raw(
      VertexMode.triangles,
      positions,
      colors: colors,
      textureCoordinates: texture,
      indices: Uint16List.fromList(near),
    );
  }
}

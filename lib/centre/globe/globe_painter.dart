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
import 'package:latlong2/latlong.dart' show LatLng;

import '../../weather/solar_storm.dart' show StormLevel;
import '../sea_currents.dart';
import '../world_event.dart';
import 'globe_currents.dart';
import 'globe_look.dart';
import 'globe_marks.dart';
import 'globe_paths.dart';
import 'globe_scenes.dart';
import 'globe_view.dart';
import 'mark_sheets.dart';
import 'world_outline.dart';

const _tau = 2 * math.pi;

/// What to leave on or off the globe.
class GlobeLayers {
  const GlobeLayers({this.night = true, this.borders = true, this.names = true, this.minor = true, this.ice = true, this.currents = true});

  /// All but what is named in [off].
  GlobeLayers.without(Set<String> off)
    : this(
        night: !off.contains('night'),
        borders: !off.contains('borders'),
        names: !off.contains('names'),
        minor: !off.contains('minor'),
        ice: !off.contains('ice'),
        currents: !off.contains('currents'),
      );
  final bool night, borders, names, minor, ice, currents;
}

/// An event as it was last drawn, to find what is under the pointer.
class DrawnEvent {
  const DrawnEvent(this.event, this.spot, this.size, this.reach, {this.along = const [], this.isSpark = false});
  final WorldEvent event;
  final Spot spot;

  /// Of its picture, and how far around it a click still means it.
  final double size, reach;

  /// More places on screen where it is, for one that is a line.
  final List<Offset> along;

  /// It is only a point of light for now, for want of room.
  final bool isSpark;

  /// What its scene covers.
  Rect get box => Rect.fromCircle(center: along.length == 1 ? along.first : spot.at, radius: reach * 0.8);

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
    this.ice,
    this.currents,
    this.spot,
    this.moving = true,
    this.pixelRatio = 1,
    this.selected,
    this.selectedFor = 0,
    this.hovered,
    this.under = const [],
  });

  final GlobeView view;
  final GlobeLook look;
  final GlobeLayers layers;

  /// Where the sea is ice: the whole world as a flat picture, white for ice.
  final ui.Image? ice;

  /// How the sea flows.
  final SeaCurrents? currents;

  /// The place in the sea that was asked about.
  final LatLng? spot;

  /// The most important first.
  final List<WorldEvent> events;

  /// The moment shown, for the sun and for how fresh an earthquake is.
  final DateTime time;

  /// The clock everything moves by.
  final double seconds;
  final bool moving;

  /// Of the screen, for how sharp the marks have to be.
  final double pixelRatio;

  final String? selected, hovered;

  /// Where buttons lie over it: a name under them can't be read.
  final List<Rect> under;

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

  /// The ice in the colour of a look.
  ui.Image? _ice;
  Object? _iceKey;

  final marks = MarkSheets();

  /// How far each event has grown from a spark to its scene, 0 to 1.
  final _opened = <String, double>{};
  double _openedAt = 0;

  void dispose() {
    _still?.dispose();
    _night?.dispose();
    _sheet?.dispose();
    _ice?.dispose();
    marks.dispose();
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
    if (f.currents case final sea? when f.layers.currents && f.view.grown > 0.95) {
      paintCurrents(canvas, sea, f.view, color: f.look.current, seconds: f.seconds, moving: f.moving);
    }
    if (f.spot case final spot?) _paintSpot(canvas, f, spot);
    _paintEvents(canvas, f);
    if (f.view.grown > 0.95) _paintNames(canvas, f);
    canvas.restore();
  }

  /// A ring around what was asked about.
  void _paintSpot(Canvas canvas, GlobeFrame f, LatLng spot) {
    final (at, turned) = f.view.project(spot.longitude, spot.latitude);
    if (turned < 0.05) return;
    final paint = Paint()..style = PaintingStyle.stroke;
    canvas
      ..drawCircle(
        at,
        11,
        paint
          ..strokeWidth = 5
          ..color = f.look.halo,
      )
      ..drawCircle(
        at,
        11,
        paint
          ..strokeWidth = 2.4
          ..color = f.look.ink,
      );
  }

  // ---- The world -------------------------------------------------------------

  static Object _viewKey(GlobeView v) => (v.size, v.lon, v.lat, v.zoom, v.flat, v.grown, v.covered);

  void _paintWorld(Canvas canvas, GlobeFrame f) {
    final v = f.view, ice = _iceOf(f);
    if (!v.isGlobe && !v.isFlat) return _paintUnrolling(canvas, f, ice);
    final key = (_viewKey(v), f.look, f.layers.borders, ice);
    if (key != _stillKey) {
      _still?.dispose();
      final recorder = ui.PictureRecorder();
      _drawWorld(Canvas(recorder), v, f.look, borders: f.layers.borders, ice: ice);
      _still = recorder.endRecording();
      _stillKey = key;
    }
    canvas.drawPicture(_still!);
  }

  /// The ice of [f] in its look's colour; null where there is none to draw.
  ui.Image? _iceOf(GlobeFrame f) {
    final from = f.layers.ice ? f.ice : null, key = (from, f.look);
    if (key == _iceKey) return _ice;
    _ice?.dispose();
    _ice = null;
    _iceKey = key;
    if (from == null) return null;
    final recorder = ui.PictureRecorder(), color = f.look.ice;
    // As much of the colour as there is ice. A few percent is open water
    // with noise in it.
    const least = 0.08;
    final slope = color.a / (0.8 - least);
    Canvas(recorder).drawImage(
      from,
      Offset.zero,
      Paint()
        ..colorFilter = ColorFilter.matrix([
          0, 0, 0, 0, color.r * 255, //
          0, 0, 0, 0, color.g * 255,
          0, 0, 0, 0, color.b * 255,
          slope, 0, 0, 0, -least * slope * 255,
        ]),
    );
    final picture = recorder.endRecording();
    _ice = picture.toImageSync(from.width, from.height);
    picture.dispose();
    return _ice;
  }

  /// Lays [ice] over the sea. The land comes over it, for a sharp coast.
  void _drawIce(Canvas canvas, GlobeView v, ui.Image ice) {
    // Bohai Bay freezes, at 38 degrees. No sea closer to the equator does.
    final net = _Net(v, beyond: 36), texture = Float32List(net.positions.length);
    for (var i = 0; i < net.lons.length; i++) {
      texture[i * 2] = (net.lons[i] + 180) / 360 * ice.width;
      texture[i * 2 + 1] = ((90 - net.lats[i]) / 180 * ice.height).clamp(1, ice.height - 1);
    }
    final sheet = net.vertices(texture: texture);
    canvas.drawVertices(
      sheet,
      BlendMode.srcOver,
      Paint()
        ..shader = ImageShader(
          ice,
          TileMode.repeated,
          TileMode.clamp,
          Matrix4.identity().storage,
          filterQuality: FilterQuality.medium,
        ),
    );
    sheet.dispose();
  }

  void _drawWorld(Canvas canvas, GlobeView v, GlobeLook look, {required bool borders, ui.Image? ice}) {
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
    if (ice != null) _drawIce(canvas, v, ice);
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
  void _paintUnrolling(Canvas canvas, GlobeFrame f, ui.Image? ice) {
    final v = f.view;
    final flat = GlobeView(size: const Size(2048, 1024), flat: 1);
    if (_sheetKey != (f.look, f.layers.borders, ice)) {
      _sheet?.dispose();
      final recorder = ui.PictureRecorder();
      _drawWorld(Canvas(recorder), flat, f.look, borders: f.layers.borders, ice: ice);
      final picture = recorder.endRecording();
      _sheet = picture.toImageSync(2048, 1024);
      picture.dispose();
      _sheetKey = (f.look, f.layers.borders, ice);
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

  /// The scenes of what is going on. Where many are close together there is
  /// room for the strongest, and the rest are sparks until you come closer.
  void _paintEvents(Canvas canvas, GlobeFrame f) {
    final v = f.view, short = math.min(v.size.width, v.size.height);
    final scale = math.pow(v.zoom, 0.4) * (short / 620).clamp(0.72, 1.25);
    // What a scene measures at most, and so how sharp its sheet has to be.
    final room = (short / 420).clamp(1.0, 1.4), largest = 18 * 1.2 * room;
    // The clock starts over when motion is switched on again.
    final since = math.max(0.0, f.seconds - _openedAt);
    _openedAt = f.seconds;

    // The strongest come first, and take their room; after the chosen one.
    final order = [
      ...f.events.where((e) => e.id == f.selected),
      ...f.events.where((e) => e.id != f.selected),
    ];
    final taken = <Rect>[], now = <DrawnEvent>[], stamps = <MarkScene, List<Stamp>>{};
    final sparks = <void Function()>[], onTop = <void Function()>[];
    final seen = <String>{};
    for (final event in order) {
      final chosen = event.id == f.selected;
      if (event.isMinor && !f.layers.minor && !chosen) continue;
      if (event.kind == WorldKind.solar) {
        if (_paintAurora(canvas, f, event) case final lights?) now.add(lights);
        continue;
      }
      final spot = v.spot(event.lon, event.lat);
      if (spot.facing <= 0 || !(Offset.zero & v.size).inflate(80).contains(spot.at)) continue;
      // They come up one after the other as the globe arrives.
      final turn = (event.id.hashCode & 0xFF) / 0xFF;
      final grown = Curves.easeOutBack.transform((v.grown * 2.4 - 0.9 - turn * 0.5).clamp(0.0, 1.0));
      if (grown < 0.02) continue;
      final age = f.time.difference(event.from).inMinutes / 60;

      final scene = event.isMinor ? null : MarkScene.of(event);
      if (scene == null) {
        final size = (event.isMinor ? 6 : 7 + event.level * 3) * scale * grown;
        // Pins stand on top of all else: they are there to be confirmed.
        void draw() => paintWorldEvent(canvas, spot, size, f.moving ? f.seconds : stillGlobe, event, f.look, age);
        event.isMinor ? draw() : onTop.add(draw);
        if (spot.facing > 0.5) now.add(DrawnEvent(event, spot, size, event.isMinor ? 9 : size * 1.7));
        if (chosen) _mark(canvas, spot, size * 2.6, f, event.kind);
        continue;
      }

      final near = 0.72 + 0.28 * spot.tilt.clamp(0.0, 1.0);
      // An earthquake of days ago is news no more.
      final fresh = event.kind == WorldKind.quake ? (1 - age / 240).clamp(0.78, 1.0) : 1.0;
      final size = (9 + event.level * 3) * room * math.min(1.45, math.pow(v.zoom, 0.45)) * near * fresh;
      final full = chosen ? 27 * room * near : size;
      final middle = spot.at + spot.up * (full * 0.72);
      // One that has its room keeps it a little longer, or it would flicker
      // between the two while the globe turns.
      final was = _opened[event.id];
      final box = Rect.fromCircle(center: middle, radius: full * ((was ?? 0) > 0.5 ? 0.76 : 0.86));
      final fits = chosen || !taken.any(box.overlaps);
      if (fits) taken.add(box);
      final target = fits ? 1.0 : 0.0, step = f.moving && was != null ? since / 0.28 : 1.0;
      final open = was == null || step >= 1 ? target : was + (target - was).clamp(-step, step);
      seen.add(event.id);
      _opened[event.id] = open;

      if (open < 1) {
        sparks.add(() => _spark(canvas, spot, f, event, (1 - open) * grown.clamp(0.0, 1.0)));
      }
      final lean = v.isFlat ? 0.0 : math.atan2(spot.up.dx, -spot.up.dy) * 0.6;
      final t = f.moving ? (f.seconds / markLoop + turn) % 1 : stillMark;
      if (chosen) {
        // It jumps up when it is chosen, drawn afresh to be sharp.
        final jump = f.moving ? (f.selectedFor / 0.52).clamp(0.0, 1.0) : 1.0;
        final large = size + (full - size) * Curves.easeOutBack.transform(jump);
        _mark(canvas, spot, full * 1.15, f, event.kind);
        onTop.add(() => paintMark(canvas, scene, spot.at, large * grown, t, f.look, lean: lean, alpha: spot.facing));
      } else if (open > 0.02) {
        (stamps[scene] ??= []).add((at: spot.at, size: size * grown * open, lean: lean, alpha: spot.facing, turn: t));
      }
      if (spot.facing > 0.5) {
        now.add(
          fits
              ? DrawnEvent(event, spot, full, full * 0.95, along: [middle])
              : DrawnEvent(event, spot, 4, 10, isSpark: true),
        );
      }
    }
    _opened.removeWhere((id, _) => !seen.contains(id));

    for (final draw in sparks) {
      draw();
    }
    marks.beginFrame();
    for (final MapEntry(key: scene, value: all) in stamps.entries) {
      marks.stamp(canvas, scene, f.look, all, size: largest, pixelRatio: f.pixelRatio, moving: f.moving);
    }
    for (final draw in onTop.reversed) {
      draw();
    }
    drawn = now.reversed.toList();
  }

  /// A point of light with a ring going out from it: there is something here,
  /// and more to see from closer by.
  void _spark(Canvas canvas, Spot spot, GlobeFrame f, WorldEvent event, double shown) {
    final color = f.look.colorOf(event.kind), alpha = shown * spot.facing;
    final beat = f.moving ? (f.seconds / markLoop * 2 + (event.id.hashCode & 0xFF) / 0xFF) % 1 : 0.4;
    canvas
      ..drawCircle(spot.at, 3.8, Paint()..color = f.look.halo.withValues(alpha: alpha * 0.8))
      ..drawCircle(spot.at, 2.6, Paint()..color = color.withValues(alpha: alpha))
      ..drawCircle(
        spot.at,
        3 + beat * 6,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = color.withValues(alpha: alpha * (1 - beat) * 0.8),
      );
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

  /// Around the chosen one, on the ground: a ring that turns, and waves going
  /// out from it.
  void _mark(Canvas canvas, Spot spot, double r, GlobeFrame f, WorldKind kind) {
    final color = f.look.colorOf(kind), ring = Paint()..style = PaintingStyle.stroke;
    canvas
      ..save()
      ..translate(spot.at.dx, spot.at.dy)
      // As the scenes are seen: from the front, and a little from above.
      ..scale(1, 0.42);
    if (f.moving) {
      for (var i = 0; i < 3; i++) {
        final gone = f.selectedFor / 2.4 - i / 3;
        if (gone < 0) continue; // still to set out
        final out = gone % 1;
        canvas.drawCircle(
          Offset.zero,
          r * (0.8 + out * 1.7),
          ring
            ..strokeWidth = 3.4 * (1 - out) + 1
            ..color = color.withValues(alpha: (1 - out) * spot.facing),
        );
      }
    }
    final turn = f.moving ? f.seconds * 0.4 : 0.0;
    ring
      ..strokeWidth = 2.5
      ..color = f.look.ink.withValues(alpha: spot.facing);
    for (var i = 0; i < 4; i++) {
      canvas.drawArc(Rect.fromCircle(center: Offset.zero, radius: r), i * _tau / 4 + turn, 0.7, false, ring);
    }
    canvas.restore();
  }

  /// Names the few that matter most, never one over another.
  void _paintNames(Canvas canvas, GlobeFrame f) {
    final size = f.view.size, taken = <Rect>[], most = size.width < 560 ? 3 : 7;
    // What is chosen or pointed at has its name first.
    final order = [
      ...drawn.where((d) => d.event.id == f.hovered || d.event.id == f.selected),
      if (f.layers.names) ...drawn.reversed.where((d) => !d.isSpark && !d.event.isMinor && d.event.id != f.hovered && d.event.id != f.selected),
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
      final (halo, text) = _names.putIfAbsent((d.event.short, f.look), () {
        TextPainter make(TextStyle style) => TextPainter(
          text: TextSpan(
            text: d.event.short,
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
      final asked = d.event.id == f.selected || d.event.id == f.hovered;
      Rect? box;
      // Right of it, or else left of it, where it hides nothing.
      for (final x in [d.spot.at.dx + d.reach + 8, d.spot.at.dx - d.reach - 8 - text.width]) {
        final here = Rect.fromLTWH(x, d.spot.at.dy - text.height / 2, text.width, text.height).inflate(4);
        if (here.left < 0 || here.right > size.width || here.top < 4 || here.bottom > size.height - f.view.covered) continue;
        if (taken.any(here.overlaps) || f.under.any(here.overlaps) || (!asked && drawn.any((o) => o != d && !o.isSpark && o.box.overlaps(here)))) continue;
        box = here;
        break;
      }
      if (box == null) continue;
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

/// A net of places over the world and where they fall on screen, or of the
/// part [beyond] that many degrees from the equator.
class _Net {
  _Net(this.view, {this.beyond = 0}) {
    final n = (columns + 1) * (rows + 1);
    positions = Float32List(n * 2);
    lons = Float32List(n);
    lats = Float32List(n);
    front = Float32List(n);
    for (var r = 0, i = 0; r <= rows; r++) {
      if (!_has(r) && !_has(r - 1)) {
        i += columns + 1;
        continue;
      }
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
  final double beyond;

  /// Whether the net has the cells under row [r].
  bool _has(int r) => beyond == 0 || (90 - (r + 0.5) / rows * 180).abs() > beyond;

  static const columns = 120, rows = 60;
  late final Float32List positions, lons, lats, front;

  ui.Vertices vertices({Int32List? colors, Float32List? texture}) {
    final near = <int>[];
    for (var r = 0; r < rows; r++) {
      if (!_has(r)) continue;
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

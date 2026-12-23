/// Hazards from the official lists where there are too many for full
/// markers: a small flame for every wildfire, a small trace for every
/// earthquake, hundreds of them moving at once.
///
/// One kind of hazard is drawn [_frames] times over into one small picture,
/// 0.4 MB on a phone. After that the graphics chip stamps the right frame
/// for all of them in a single call, so five hundred flames cost about what
/// one does.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../hazards/hazard.dart';
import '../../hazards/hazard_details.dart';
import '../../outlook/outlook_text.dart' show describeFire;
import 'hazard_scene.dart';
import 'scene_clock.dart';

/// From this zoom on (a phone shows about 150 km) every hazard gets the full
/// marker.
const fullMarkerZoom = 8.0;

/// Markers closer together on the screen than this would hide each other.
const _crowdedPixels = 60.0;

/// The official hazards among [hazards] to draw small at [zoom], by id: the
/// ones whose markers would overlap.
///
/// Hundreds of fires burn at once in summer, and full markers would cover a
/// continent with one orange heap. One on its own keeps its marker, however
/// far out the map is, and so does what people report, since it is there to
/// be confirmed.
Set<String> crowdedIds(Iterable<Hazard> hazards, double zoom) {
  if (zoom >= fullMarkerZoom) return const {};
  // Sorted into squares, so each is only compared with those around it.
  final squares = <(int, int), List<({String id, Offset at})>>{};
  for (final hazard in hazards) {
    if (!hazard.official) continue;
    final at = const Epsg3857().latLngToOffset(LatLng(hazard.latitude, hazard.longitude), zoom);
    squares.putIfAbsent((at.dx ~/ _crowdedPixels, at.dy ~/ _crowdedPixels), () => []).add((id: hazard.id, at: at));
  }
  bool crowded((int, int) square, ({String id, Offset at}) one) {
    for (var x = square.$1 - 1; x <= square.$1 + 1; x++) {
      for (var y = square.$2 - 1; y <= square.$2 + 1; y++) {
        for (final other in squares[(x, y)] ?? const <({String id, Offset at})>[]) {
          if (other.id != one.id && (other.at - one.at).distance < _crowdedPixels) return true;
        }
      }
    }
    return false;
  }

  return {
    for (final MapEntry(key: square, value: members) in squares.entries)
      for (final one in members)
        if (crowded(square, one)) one.id,
  };
}

/// How large the picture of [hazard] is at [zoom], in logical pixels.
///
/// A flame is 13 across for 1 ha, 20 for 1,000 ha and 27 for a million; the
/// rest go by how severe they are. All shrink the further out the map is: at
/// the size of a continent they are flickers, so a bad summer still reads as
/// where the fires are.
double crowdSize(Hazard hazard, double zoom) {
  final near = switch (hazard.wildfire) {
    final fire? => 13 + 7 / 3 * math.log(math.max(1, fire.hectares)) / math.ln10,
    null => 18.0 + 3 * hazard.severity.index,
  };
  return near * ((zoom - 1) / 6).clamp(0.5, 1.0);
}

/// Fire stands on the bare map. The other scenes need their disc to be read.
bool _bare(HazardType type) => type == HazardType.fire;

const _frames = 24;

/// The largest any picture gets, in logical pixels.
const _cell = 28.0;

/// One kind of hazard, every frame of its loop side by side. Kept for as
/// long as the app runs: there are at most a few kinds on the lists.
class _Sheet {
  _Sheet(this.image, this.cell);
  final ui.Image image;
  final double cell;

  static final _made = <(HazardType, bool, int), _Sheet>{};

  static _Sheet of(HazardType type, {required bool night, required double pixelRatio}) {
    final cell = (_cell * pixelRatio.clamp(1.0, 3.0)).ceil();
    return _made.putIfAbsent((type, night, cell), () {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      for (var i = 0; i < _frames; i++) {
        final box = Rect.fromLTWH(i * cell.toDouble(), 0, cell.toDouble(), cell.toDouble());
        canvas
          ..save()
          ..clipRect(box);
        // A pixel of air, so no frame bleeds into the next.
        paintHazardScene(canvas, box.center, cell / 2 - 1, type, i / _frames, night: night, disc: !_bare(type));
        canvas.restore();
      }
      final picture = recorder.endRecording();
      final image = picture.toImageSync(cell * _frames, cell);
      picture.dispose();
      return _Sheet(image, cell.toDouble());
    });
  }
}

/// The [crowd] on the map, the largest on top. Pressing one calls [onTap].
class CrowdLayer extends StatelessWidget {
  const CrowdLayer({
    super.key,
    required this.crowd,
    required this.zoom,
    required this.onTap,
    required this.animate,
    this.night = false,
  });

  final List<Hazard> crowd;
  final double zoom;
  final void Function(Hazard) onTap;
  final bool animate, night;

  @override
  Widget build(BuildContext context) {
    if (crowd.isEmpty) return const SizedBox.shrink();
    final sorted = [for (final h in crowd) (hazard: h, size: crowdSize(h, zoom))]
      ..sort((a, b) => a.size.compareTo(b.size));
    final camera = MapCamera.of(context);
    final moving = animate && TickerMode.valuesOf(context).enabled;
    final types = {for (final one in sorted) one.hazard.type};
    return Stack(
      children: [
        for (final type in types)
          MobileLayerTransformer(
            child: RepaintBoundary(
              child: CustomPaint(
                size: camera.size,
                painter: _CrowdPainter(
                  sheet: _Sheet.of(type, night: night, pixelRatio: MediaQuery.devicePixelRatioOf(context)),
                  bare: _bare(type),
                  moving: moving,
                  members: [
                    for (final one in sorted)
                      if (one.hazard.type == type)
                        (
                          at: camera.getOffsetFromOrigin(LatLng(one.hazard.latitude, one.hazard.longitude)),
                          size: one.size,
                          phase: phaseOf(one.hazard.id),
                        ),
                  ],
                ),
              ),
            ),
          ),
        // What a finger or a screen reader finds; the map drops those out of view.
        MarkerLayer(
          markers: [
            for (final (:hazard, size: _) in sorted)
              Marker(
                key: ValueKey('crowd-${hazard.id}'),
                point: LatLng(hazard.latitude, hazard.longitude),
                width: 28,
                height: 28,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onTap(hazard),
                  child: Semantics(button: true, label: _label(hazard), child: const SizedBox.expand()),
                ),
              ),
          ],
        ),
      ],
    );
  }

  static String _label(Hazard hazard) => switch (hazard) {
    Hazard(:final wildfire?) => sentenceCase(describeFire(wildfire)),
    Hazard(:final quake?) => '${hazard.type.label}, ${quake.label.toLowerCase()}',
    _ => '${hazard.type.label}, ${hazard.severity.label.toLowerCase()} severity',
  };
}

typedef _Member = ({Offset at, double size, double phase});

class _CrowdPainter extends CustomPainter {
  _CrowdPainter({required this.sheet, required this.members, required this.bare, required this.moving})
    : places = _place(sheet, members, bare),
      frames = Float32List(members.length * 4),
      super(repaint: moving ? SceneClock.instance : null);

  final _Sheet sheet;
  final List<_Member> members;
  final bool bare, moving;

  /// Where each stamp goes: worked out once, for every frame of the loop.
  final Float32List places;

  /// Which part of the sheet it takes, filled in again each time.
  final Float32List frames;

  static Float32List _place(_Sheet sheet, List<_Member> members, bool bare) {
    final places = Float32List(members.length * 4);
    for (final (i, m) in members.indexed) {
      final scale = m.size / sheet.cell;
      places
        ..[i * 4] = scale
        ..[i * 4 + 2] = m.at.dx - m.size / 2
        // A flame stands on the place; anything else is centred on it.
        ..[i * 4 + 3] = m.at.dy - m.size * (bare ? 0.85 : 0.5);
    }
    return places;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final turn = moving ? SceneClock.instance.turn(sceneLoop) : stillScene;
    for (final (i, m) in members.indexed) {
      final frame = ((moving ? (turn + m.phase) % 1.0 : turn) * _frames).floor() % _frames;
      frames
        ..[i * 4] = frame * sheet.cell
        ..[i * 4 + 1] = 0
        ..[i * 4 + 2] = (frame + 1) * sheet.cell
        ..[i * 4 + 3] = sheet.cell;
    }
    canvas.drawRawAtlas(sheet.image, places, frames, null, null, null, Paint()..filterQuality = FilterQuality.medium);
  }

  @override
  bool shouldRepaint(_CrowdPainter old) => true;
}

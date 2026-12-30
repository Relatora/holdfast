/// Keeps the globe's moving scenes as pictures.
///
/// A scene takes a hundred strokes or more, and there are dozens on the globe
/// at once. So each is drawn once, all its moments side by side on one sheet.
/// After that the graphics chip stamps the right moment for every mark of a
/// kind in one call.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'globe_look.dart';
import 'globe_marks.dart';

/// One mark to stamp.
typedef Stamp = ({Offset at, double size, double lean, double alpha, double turn});

class MarkSheets {
  /// Moments of the loop on a sheet: fourteen a second.
  static const moments = 40;
  static const _columns = 8;

  /// Pixels to a unit of the scene. Sharper than this is not seen on
  /// something so small that moves, and costs memory: 2.6 MB a sheet.
  static const _sharpest = 44.0;

  final _sheets = <(MarkScene, GlobeLook, int, bool), _Sheet>{};
  bool _drewOne = false;

  /// Of graphics memory they take.
  int get bytes => _sheets.values.fold(0, (sum, s) => sum + s.image.width * s.image.height * 4);

  /// Call before the stamps of a frame.
  void beginFrame() => _drewOne = false;

  /// Stamps [marks], all of [scene]. False when its sheet has to wait for the
  /// next frame: no frame draws more than one, or the globe would arrive
  /// with a jolt.
  bool stamp(
    Canvas canvas,
    MarkScene scene,
    GlobeLook look,
    List<Stamp> marks, {
    required double size,
    required double pixelRatio,
    required bool moving,
  }) {
    final unit = math.min(_sharpest, size * pixelRatio).ceil(), key = (scene, look, unit, moving);
    var sheet = _sheets[key];
    if (sheet == null) {
      if (_drewOne && moving) return false;
      _drewOne = true;
      // Nothing of another look or size comes back soon.
      _sheets.removeWhere((k, old) {
        final gone = (k.$2, k.$3, k.$4) != (look, unit, moving);
        if (gone) old.image.dispose();
        return gone;
      });
      sheet = _sheets[key] = _Sheet.draw(scene, look, unit, moving ? moments : 1);
    }
    final places = Float32List(marks.length * 4), frames = Float32List(marks.length * 4), tints = Int32List(marks.length);
    for (final (i, m) in marks.indexed) {
      final scale = m.size / unit, cos = math.cos(m.lean) * scale, sin = math.sin(m.lean) * scale;
      final ax = sheet.wide / 2, ay = markUp * unit;
      places
        ..[i * 4] = cos
        ..[i * 4 + 1] = sin
        ..[i * 4 + 2] = m.at.dx - cos * ax + sin * ay
        ..[i * 4 + 3] = m.at.dy - sin * ax - cos * ay;
      final n = moving ? (m.turn % 1 * moments).floor() % moments : 0;
      final left = n % _columns * sheet.wide.toDouble(), top = n ~/ _columns * sheet.high.toDouble();
      frames
        ..[i * 4] = left
        ..[i * 4 + 1] = top
        ..[i * 4 + 2] = left + sheet.wide
        ..[i * 4 + 3] = top + sheet.high;
      tints[i] = Color.fromRGBO(255, 255, 255, m.alpha.clamp(0.0, 1.0)).toARGB32();
    }
    final paint = Paint()..filterQuality = FilterQuality.medium;
    canvas.drawRawAtlas(sheet.image, places, frames, tints, BlendMode.modulate, null, paint);
    return true;
  }

  void dispose() {
    for (final sheet in _sheets.values) {
      sheet.image.dispose();
    }
    _sheets.clear();
  }
}

class _Sheet {
  _Sheet(this.image, this.wide, this.high);

  factory _Sheet.draw(MarkScene scene, GlobeLook look, int unit, int moments) {
    final wide = (markWide * unit).ceil(), high = (markHigh * unit).ceil();
    final columns = math.min(moments, MarkSheets._columns), rows = (moments / columns).ceil();
    final recorder = PictureRecorder(), canvas = Canvas(recorder);
    for (var i = 0; i < moments; i++) {
      final box = Rect.fromLTWH(i % columns * wide.toDouble(), i ~/ columns * high.toDouble(), wide.toDouble(), high.toDouble());
      canvas
        ..save()
        // A pixel of air, so that none bleeds into the next.
        ..clipRect(box.deflate(1));
      final t = moments == 1 ? stillMark : i / moments;
      paintMark(canvas, scene, Offset(box.center.dx, box.top + markUp * unit), unit.toDouble(), t, look);
      canvas.restore();
    }
    final picture = recorder.endRecording(), image = picture.toImageSync(columns * wide, rows * high);
    picture.dispose();
    return _Sheet(image, wide, high);
  }

  final Image image;

  /// Of one moment, in pixels.
  final int wide, high;
}

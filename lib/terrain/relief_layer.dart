import 'dart:async';
import 'dart:collection';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import '../theme/app_theme_mode.dart';
import 'heights.dart';
import 'relief.dart';

/// Hills and height lines over the basemap. It only ever darkens, lightens
/// and draws thin lines, so streets and names stay readable through it.
class ReliefLayer extends StatefulWidget {
  const ReliefLayer({super.key, required this.heights, required this.mode, this.animate = true});

  final Heights heights;

  /// Already resolved (never [AppThemeMode.system]).
  final AppThemeMode mode;
  final bool animate;

  static ReliefInk inkFor(AppThemeMode mode) => switch (mode) {
    AppThemeMode.nightVision => const ReliefInk(
      shade: 0x000000,
      light: 0xA02010,
      line: 0xC8301C,
      halo: 0x000000,
      shadeStrength: 0.8,
      lightStrength: 0.5,
      lineStrength: 0.7,
    ),
    AppThemeMode.dark => const ReliefInk(
      shade: 0x000A0C,
      light: 0xCFE8DC,
      line: 0xE0B878,
      halo: 0x000A0C,
      shadeStrength: 1,
      lightStrength: 0.34,
      lineStrength: 0.62,
    ),
    _ => const ReliefInk(
      shade: 0x1E3A34,
      light: 0xFFFFFF,
      line: 0x8A5A24,
      halo: 0xFFFFFF,
      shadeStrength: 0.72,
      lightStrength: 0.75,
      lineStrength: 0.7,
    ),
  };

  @override
  State<ReliefLayer> createState() => _ReliefLayerState();
}

class _ReliefLayerState extends State<ReliefLayer> {
  late ReliefTiles _tiles = ReliefTiles(widget.heights, ReliefLayer.inkFor(widget.mode));

  @override
  void didUpdateWidget(ReliefLayer old) {
    super.didUpdateWidget(old);
    if (old.mode != widget.mode || old.heights != widget.heights) {
      _tiles = ReliefTiles(widget.heights, ReliefLayer.inkFor(widget.mode));
    }
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: TileLayer(
      key: ObjectKey(_tiles),
      tileProvider: _tiles,
      minZoom: 4,
      minNativeZoom: 4,
      maxNativeZoom: 17,
      // Pictures of a megabyte each: no more of them than the screen shows.
      keepBuffer: 1,
      panBuffer: 0,
      tileDisplay: widget.animate ? const TileDisplay.fadeIn() : const TileDisplay.instantaneous(),
    ),
  );
}

class ReliefTiles extends TileProvider {
  ReliefTiles(this.heights, this.ink);

  final Heights heights;
  final ReliefInk ink;

  @override
  bool get supportsCancelLoading => true;

  @override
  ImageProvider getImageWithCancelLoadingSupport(
    TileCoordinates coordinates,
    TileLayer options,
    Future<void> cancelLoading,
  ) => _ReliefImage(this, coordinates, cancelLoading);

  /// Two at a time: drawing takes a processor for a moment, and the map
  /// needs one as well.
  static int _busy = 0;
  static final Queue<Completer<void>> _queue = Queue();

  /// One tile's picture, or an empty one where the heights can't be had.
  Future<ui.Image> draw(int z, int x, int y, bool Function() cancelled) async {
    if (_busy >= 2) {
      final turn = Completer<void>();
      // The newest first: that is what the screen shows now.
      _queue.addFirst(turn);
      await turn.future;
    }
    _busy++;
    try {
      if (cancelled()) return await _empty();
      final job = await planRelief(z, x, y, of: heights.tile, ink: ink);
      if (job == null || cancelled()) return await _empty();
      final picture = await _drawBeside(job);
      return await _withLabels(picture, job.size);
    } finally {
      _busy--;
      if (_queue.isNotEmpty) _queue.removeFirst().complete();
    }
  }

  /// Off the app's own thread. On its own, so that nothing but the job goes
  /// along.
  static Future<ReliefPicture> _drawBeside(ReliefJob job) => Isolate.run(() => drawRelief(job));

  static Future<ui.Image> _empty() => _image(Uint8List(4), 1);

  static Future<ui.Image> _image(Uint8List pixels, int size) {
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(pixels, size, size, ui.PixelFormat.rgba8888, done.complete);
    return done.future;
  }

  Future<ui.Image> _withLabels(ReliefPicture picture, int size) async {
    final relief = await _image(picture.pixels, size);
    if (picture.labels.isEmpty) return relief;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..drawImage(relief, Offset.zero, Paint());
    final color = Color(0xFF000000 | ink.line), halo = Color(0xE6000000 | ink.halo);
    for (final label in picture.labels) {
      canvas.save();
      canvas.translate(label.x, label.y);
      canvas.rotate(label.angle);
      for (final outline in [true, false]) {
        final text = TextPainter(
          textDirection: TextDirection.ltr,
          text: TextSpan(
            text: '${label.meters} m',
            style: TextStyle(
              fontFamily: AppTheme.bodyFamily,
              fontSize: size / 256 * 10.5,
              fontWeight: FontWeight.w700,
              color: outline ? null : color,
              foreground: outline
                  ? (Paint()
                      ..style = PaintingStyle.stroke
                      ..strokeWidth = size / 256 * 3
                      ..strokeJoin = StrokeJoin.round
                      ..color = halo)
                  : null,
            ),
          ),
        )..layout();
        text.paint(canvas, Offset(-text.width / 2, -text.height / 2));
        text.dispose();
      }
      canvas.restore();
    }
    final whole = recorder.endRecording();
    final out = await whole.toImage(size, size);
    whole.dispose();
    relief.dispose();
    return out;
  }
}

@immutable
class _ReliefImage extends ImageProvider<_ReliefImage> {
  const _ReliefImage(this.tiles, this.at, this.cancel);

  final ReliefTiles tiles;
  final TileCoordinates at;
  final Future<void> cancel;

  @override
  Future<_ReliefImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_ReliefImage key, ImageDecoderCallback decode) {
    var cancelled = false;
    unawaited(cancel.then((_) => cancelled = true));
    return OneFrameImageStreamCompleter(
      tiles.draw(at.z, at.x, at.y, () => cancelled).then((image) => ImageInfo(image: image)),
    );
  }

  @override
  bool operator ==(Object other) => other is _ReliefImage && identical(other.tiles, tiles) && other.at == at;

  @override
  int get hashCode => Object.hash(tiles, at);
}

/// Draws the names over the map, each the right way up. See map_names.dart.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'map_names.dart';
import 'map_palette.dart';
import 'resilient_tile_provider.dart';

/// The names for a map whose tiles [provider] has, in the colours of [palette].
class MapNamesLayer extends StatefulWidget {
  const MapNamesLayer({super.key, required this.provider, required this.palette});

  final ResilientTileProvider provider;
  final MapPalette palette;

  @override
  State<MapNamesLayer> createState() => _MapNamesLayerState();
}

typedef _Tile = (int z, int x, int y);

class _MapNamesLayerState extends State<MapNamesLayer> {
  /// Tiles that were read, the last used at the end.
  final _read = <_Tile, List<MapName>>{};
  static const _mostRead = 96;

  final _reading = <_Tile>{};
  final _waiting = <_Tile>[];

  /// Tiles that couldn't be had, and when that was.
  final _failed = <_Tile, DateTime>{};

  /// How large names are in letters of [_measured] pixels: laying one out is
  /// most of the work, and at another zoom it only grows or shrinks.
  final _sizes = <(bool display, bool isPoint, String), Size>{};
  static const _measured = 16.0;

  final _letters = <(NameKind, String, double), _Letters>{};
  List<PlacedName> _placed = const [];

  /// What [_placed] was worked out for.
  ({double zoom, double rotation, Rect within, int tiles})? _for;
  int _tiles = 0;

  /// The zoom of the tiles [_placed] came out of.
  int? _from;

  @override
  void initState() {
    super.initState();
    PaintingBinding.instance.systemFonts.addListener(_onLetters);
  }

  /// The letters of another alphabet have come, which a browser only gets when
  /// it first needs them. What was laid out without them is a row of boxes.
  void _onLetters() {
    if (!mounted) return;
    setState(() {
      _sizes.clear();
      _forgetLetters();
    });
  }

  @override
  void didUpdateWidget(MapNamesLayer old) {
    super.didUpdateWidget(old);
    if (old.palette != widget.palette) _forgetLetters();
  }

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_onLetters);
    _forgetLetters();
    super.dispose();
  }

  void _forgetLetters() {
    for (final l in _letters.values) {
      l.dispose();
    }
    _letters.clear();
    _placed = const [];
    _for = null;
  }

  /// The tiles under [view], which is in worlds, nearest to its middle first.
  List<_Tile> _under(Rect view, double zoom) {
    final z = zoom.round().clamp(widget.provider.minimumZoom, widget.provider.maximumZoom), size = 1 << z;
    final middle = view.center * size.toDouble();
    final spots = [
      for (var x = (view.left * size).floor(); x <= (view.right * size).floor(); x++)
        for (var y = math.max(0, (view.top * size).floor()); y <= math.min(size - 1, (view.bottom * size).floor()); y++)
          Offset(x.toDouble(), y.toDouble()),
    ]..sort((a, b) => (a - middle).distanceSquared.compareTo((b - middle).distanceSquared));
    return {for (final s in spots) (z, s.dx.toInt() % size, s.dy.toInt())}.toList();
  }

  void _want(List<_Tile> tiles) {
    final now = DateTime.now();
    _waiting
      ..clear()
      ..addAll([
        for (final t in tiles)
          if (!_read.containsKey(t) &&
              !_reading.contains(t) &&
              !(_failed[t]?.isAfter(now.subtract(const Duration(seconds: 20))) ?? false))
            t,
      ]);
    _readOn();
  }

  void _readOn() {
    while (_reading.length < 4 && _waiting.isNotEmpty) {
      unawaited(_readOne(_waiting.removeAt(0)));
    }
  }

  Future<void> _readOne(_Tile tile) async {
    final provider = widget.provider;
    _reading.add(tile);
    List<MapName>? names;
    try {
      final (z, x, y) = tile;
      final packed = (z: z, x: x, y: y, bytes: await provider.shared(z, x, y));
      // A city takes longer than a frame of the map.
      names = await compute(readNames, packed);
    } catch (_) {
      // No tile there, or no connection. The map around it shows which.
    }
    _reading.remove(tile);
    if (!mounted) return;
    if (names == null) {
      _failed[tile] = DateTime.now();
    } else {
      _failed.remove(tile);
      _read[tile] = names;
    }
    _readOn();
    setState(() => _tiles++);
  }

  /// Which names go where, worked out again only when it has to be: this runs
  /// for every frame in which the map moves.
  void _place(MapCamera camera, Rect view) {
    final zoom = (camera.zoom * 4).round() / 4, last = _for;
    final turned = last == null ? 0.0 : (camera.rotationRad - last.rotation).abs();
    if (last != null &&
        last.zoom == zoom &&
        turned < math.pi / 8 &&
        last.tiles == _tiles &&
        last.within.expandToInclude(view) == last.within) {
      return;
    }
    final tiles = _under(view, camera.zoom);
    _want(tiles);
    // From tiles of another zoom the names so far still stand where they belong.
    // They stay until there are others to take their place.
    final z = tiles.firstOrNull?.$1;
    if (_placed.isNotEmpty && z != _from && tiles.any((t) => _reading.contains(t) || _waiting.contains(t))) return;
    _from = z;
    final within = view.inflate(view.shortestSide * 0.3);
    final names = <MapName>[];
    for (final t in tiles) {
      if (_read.remove(t) case final found?) {
        _read[t] = found; // used last
        names.addAll(found);
      }
    }
    while (_read.length > math.max(_mostRead, tiles.length)) {
      _read.remove(_read.keys.first);
    }
    if (_sizes.length > 6000) _sizes.clear();
    _placed = placeNames(
      names,
      zoom: zoom,
      rotation: camera.rotationRad,
      within: within,
      before: _placed,
      measure: (name) =>
          (_sizes[(name.kind.display, name.isPoint, name.text)] ??= _Letters.sizeOf(name, _measured)) *
          (name.kind.sizeAt(zoom) / _measured),
    );
    final used = {for (final p in _placed) (p.name.kind, p.name.text, p.name.kind.sizeAt(zoom)): p.name};
    for (final MapEntry(:key, value: name) in used.entries) {
      _letters[key] ??= _Letters(name, key.$3, widget.palette);
    }
    _letters.removeWhere((key, letters) {
      if (used.containsKey(key)) return false;
      letters.dispose();
      return true;
    });
    _for = (zoom: zoom, rotation: camera.rotationRad, within: within, tiles: _tiles);
  }

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final world = 256 * math.pow(2, camera.zoom).toDouble();
    final view = Rect.fromLTWH(
      camera.pixelOrigin.dx / world,
      camera.pixelOrigin.dy / world,
      camera.size.width / world,
      camera.size.height / world,
    );
    _place(camera, view);
    final zoom = _for?.zoom ?? camera.zoom;
    return MobileLayerTransformer(
      child: IgnorePointer(
        child: CustomPaint(
          size: camera.size,
          painter: _NamesPainter(
            [
              for (final p in _placed)
                if (_letters[(p.name.kind, p.name.text, p.name.kind.sizeAt(zoom))] case final letters?) (p, letters),
            ],
            origin: camera.pixelOrigin,
            world: world,
            rotation: camera.rotationRad,
          ),
        ),
      ),
    );
  }
}

/// A name in its letters: the outline that keeps it readable over the streets,
/// and the name itself on top.
class _Letters {
  _Letters(MapName name, double size, MapPalette palette)
    : _outline = _lay(
        name,
        size,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2
          ..strokeJoin = StrokeJoin.round
          ..color = palette.halo,
      ),
      _inside = _lay(name, size, Paint()..color = palette.text);

  final TextPainter _outline, _inside;

  Size get size => _inside.size;

  static Size sizeOf(MapName name, double size) {
    final laid = _lay(name, size, Paint());
    final result = laid.size;
    laid.dispose();
    return result;
  }

  static TextPainter _lay(MapName name, double size, Paint paint) => TextPainter(
    text: TextSpan(
      text: name.text,
      style: TextStyle(
        fontFamily: name.kind.display ? AppTheme.displayFamily : AppTheme.bodyFamily,
        fontSize: size,
        height: 1.1,
        foreground: paint,
      ),
    ),
    textAlign: TextAlign.center,
    textDirection: TextDirection.ltr,
    maxLines: name.isPoint ? 3 : 1,
  )..layout(maxWidth: name.isPoint ? size * 9 : double.infinity);

  void paint(Canvas canvas) {
    final corner = Offset(-size.width / 2, -size.height / 2);
    _outline.paint(canvas, corner);
    _inside.paint(canvas, corner);
  }

  void dispose() {
    _outline.dispose();
    _inside.dispose();
  }
}

class _NamesPainter extends CustomPainter {
  _NamesPainter(this.names, {required this.origin, required this.world, required this.rotation});

  final List<(PlacedName, _Letters)> names;
  final Offset origin;
  final double world, rotation;

  @override
  void paint(Canvas canvas, Size size) {
    final screen = (Offset.zero & size).inflate(120);
    // The least important first: they are under the others where a map between
    // two zooms brings them together.
    for (final (name, letters) in names.reversed) {
      final at = name.at * world - origin;
      if (!screen.contains(at)) continue;
      canvas
        ..save()
        ..translate(at.dx, at.dy)
        ..rotate(name.angle(rotation));
      letters.paint(canvas);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_NamesPainter old) => true;
}

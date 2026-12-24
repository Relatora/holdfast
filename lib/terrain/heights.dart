import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../net/network_gate.dart';
import '../regions/region.dart';
import 'height_shelf.dart';
import 'height_tile.dart';

/// How high the ground is, anywhere.
///
/// The heights come from Terrain Tiles, an open data set on AWS that needs
/// no account and no key. Every tile seen is kept on the device, and the
/// ones under your downloaded maps are fetched ahead ([keep]), so hills and
/// height lines are there without a signal as well.
class Heights {
  Heights({required this._gate, http.Client? client, HeightShelf? shelf, Future<HeightTile?> Function(Uint8List)? decode})
    : _client = client ?? GatedClient(_gate),
      _shelf = shelf ?? HeightShelf(),
      _decode = decode ?? _fromPng {
    unawaited(_shelf.trim());
  }

  final NetworkGate _gate;
  final http.Client _client;
  final HeightShelf _shelf;
  final Future<HeightTile?> Function(Uint8List) _decode;

  static Uri _url(int z, int x, int y) =>
      Uri.https('s3.amazonaws.com', '/elevation-tiles-prod/terrarium/$z/$x/$y.png');

  static String _name(int z, int x, int y) => '$z-$x-$y.png';

  /// The latest ones, ready to use: about a screen's worth and its edges.
  final LinkedHashMap<String, HeightTile> _ready = LinkedHashMap();
  static const _readyCount = 24;
  final Map<String, Future<HeightTile?>> _coming = {};

  /// Not to be asked for again for a while: it failed just now.
  final Map<String, DateTime> _failed = {};

  bool get online => _gate.online;

  /// One tile, from memory, the device or the network; null when it can't
  /// be had now.
  Future<HeightTile?> tile(int z, int x, int y) {
    final n = 1 << z;
    if (y < 0 || y >= n) return Future.value();
    final name = _name(z, x % n, y);
    if (_ready.remove(name) case final tile?) {
      _ready[name] = tile;
      return Future.value(tile);
    }
    return _coming[name] ??= _load(name, _url(z, x % n, y)).whenComplete(() {
      // A block, not an arrow: what this returns is waited for, and remove
      // returns the very future that is waiting.
      _coming.remove(name);
    });
  }

  Future<HeightTile?> _load(String name, Uri url) async {
    final bytes = await _shelf.read(name) ?? await _fetch(name, url);
    if (bytes == null) return null;
    final tile = await _decode(bytes);
    if (tile == null) return null;
    _ready[name] = tile;
    if (_ready.length > _readyCount) _ready.remove(_ready.keys.first);
    return tile;
  }

  Future<Uint8List?> _fetch(String name, Uri url) async {
    if (!_gate.online) return null;
    final failed = _failed[name];
    if (failed != null && DateTime.now().difference(failed) < const Duration(seconds: 30)) return null;
    try {
      final answer = await _client.get(url).timeout(const Duration(seconds: 15));
      if (answer.statusCode == 200) {
        _failed.remove(name);
        await _shelf.write(name, answer.bodyBytes);
        return answer.bodyBytes;
      }
    } catch (_) {
      // No signal, or no answer.
    }
    _failed[name] = DateTime.now();
    return null;
  }

  static Future<HeightTile?> _fromPng(Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final image = (await codec.getNextFrame()).image;
      final pixels = await image.toByteData();
      final fits = image.width == HeightTile.side && image.height == HeightTile.side;
      image.dispose();
      codec.dispose();
      return pixels == null || !fits ? null : HeightTile.fromPixels(pixels.buffer.asUint8List());
    } catch (_) {
      return null;
    }
  }

  /// The height of a spot in metres, from the finest tile there is.
  Future<double?> at(LatLng point) async {
    for (var z = HeightTile.finest; z >= 8; z--) {
      if (await _atZoom(point, z) case final height?) return height;
    }
    return null;
  }

  Future<double?> _atZoom(LatLng point, int z) async {
    final spot = tileSpot(point, z);
    final tile = await this.tile(z, spot.x.floor(), spot.y.floor());
    return tile?.between((spot.x % 1) * HeightTile.side, (spot.y % 1) * HeightTile.side);
  }

  /// The ups and downs of a way through [points]; null when the heights of
  /// some of it can't be had.
  Future<Climb?> climb(List<LatLng> points) async {
    if (points.length < 2) return null;
    const distance = Distance(roundResult: false);
    var length = 0.0;
    for (var i = 1; i < points.length; i++) {
      length += distance(points[i - 1], points[i]);
    }
    // Finer than the survey adds nothing; the profile is drawn from no more
    // than a few hundred.
    final step = math.max(30.0, length / 400);
    // One zoom for the whole way: going from a fine survey to a coarse one
    // half way would look like a step.
    var zoom = HeightTile.finest;
    while (await _atZoom(points.first, zoom) == null) {
      if (--zoom < 8) return null;
    }
    final heights = <double>[];
    var next = 0.0, walked = 0.0;
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      final leg = distance(a, b);
      while (next <= walked + leg) {
        final t = leg == 0 ? 0.0 : (next - walked) / leg;
        final h = await _atZoom(
          LatLng(a.latitude + (b.latitude - a.latitude) * t, a.longitude + (b.longitude - a.longitude) * t),
          zoom,
        );
        if (h == null) return null;
        heights.add(h);
        next += step;
      }
      walked += leg;
    }
    return Climb.over(heights);
  }

  /// The tiles under [region], coarsest first, as deep as [most] goes.
  static List<(int, int, int)> tilesUnder(Region region, {int most = 700}) {
    final out = <(int, int, int)>[];
    for (var z = 5; z <= HeightTile.finest; z++) {
      final a = tileSpot(LatLng(region.north, region.west), z), b = tileSpot(LatLng(region.south, region.east), z);
      // One more all round: the shading at an edge needs its neighbour.
      final x0 = a.x.floor() - 1, x1 = b.x.floor() + 1, y0 = a.y.floor() - 1, y1 = b.y.floor() + 1;
      if (out.length + (x1 - x0 + 1) * (y1 - y0 + 1) > most) break;
      for (var x = x0; x <= x1; x++) {
        for (var y = y0; y <= y1; y++) {
          out.add((z, x, y));
        }
      }
    }
    return out;
  }

  final Set<String> _kept = {};

  /// Fetches the heights under the downloaded maps, for when there is no
  /// signal: a few megabytes for a city. Goes on where it left off.
  Future<void> keep(Iterable<Region> regions) async {
    for (final region in regions) {
      if (!_gate.online || !_kept.add(region.id)) continue;
      final missing = [
        for (final (z, x, y) in tilesUnder(region))
          if (y >= 0 && y < 1 << z) (z, x % (1 << z), y),
      ];
      for (var i = 0; i < missing.length; i += 4) {
        final got = await Future.wait([
          for (final (z, x, y) in missing.skip(i).take(4))
            () async {
              final name = _name(z, x, y);
              return await _shelf.has(name) || await _fetch(name, _url(z, x, y)) != null;
            }(),
        ]);
        if (got.contains(false)) {
          // The signal went: try again another time.
          _kept.remove(region.id);
          break;
        }
      }
    }
  }
}

import '../map/map_files.dart';
import '../map/resilient_tile_provider.dart';
import 'square.dart';

/// Many squares read as one map.
///
/// A square is found from the tile's position, not by trying them one after
/// another, and its file is opened when the first tile from it is needed: a
/// phone can have hundreds, and looks at a handful.
class SquareTileArchive implements TileArchive {
  SquareTileArchive(SquareFiles files, {Future<TileArchive> Function(String)? open})
    : _overview = files.overview,
      _open = open ?? PmTilesTileArchive.open,
      _files = {
        for (final MapEntry(:key, :value) in files.maps.entries) ?Square.parse(key): value,
      };

  /// The squares hold zoom 7 to 14, the overview what is before that.
  static const _firstZoom = 7;

  final Map<Square, String> _files;
  final String? _overview;
  final Future<TileArchive> Function(String) _open;
  final Map<String, Future<TileArchive>> _opened = {};

  late final Set<int> _zooms = {for (final s in _files.keys) s.z};

  @override
  int get minZoom => _overview == null ? _firstZoom : 0;

  @override
  int get maxZoom => 14;

  /// The file with this tile. The coarse tiles around a square are whole in
  /// each of the squares inside them, so any will do.
  String? _fileOf(int z, int x, int y) {
    if (z < _firstZoom) return _overview;
    for (final size in _zooms) {
      if (z >= size) {
        final square = Square(size, x >> (z - size), y >> (z - size));
        if (_files[square] case final file?) return file;
      }
    }
    for (final MapEntry(key: square, value: file) in _files.entries) {
      if (z < square.z && square.hasTile(z, x, y)) return file;
    }
    return null;
  }

  @override
  Future<List<int>> tileBytes(int z, int x, int y) async {
    final file = _fileOf(z, x, y);
    if (file == null) throw const MissingTileException();
    for (var again = false; ; again = true) {
      final opening = _opened[file] ??= _open(file);
      try {
        return await (await opening).tileBytes(z, x, y);
      } on MissingTileException {
        rethrow;
      } on Object {
        // An update may have put another file in its place since it was
        // opened. Forget what was read of it and look again, once.
        if (identical(_opened[file], opening)) _opened.remove(file);
        if (again) rethrow;
      }
    }
  }
}

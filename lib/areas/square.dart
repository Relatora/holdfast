/// The grid that places are prepared in: the squares of a web map at one
/// zoom, the same for everybody. See `server/osm/square.go`.
library;

/// One square of the grid, by its web map position.
///
/// The zoom is part of the id, so squares of another size could be used one
/// day next to the ones people already have.
class Square {
  const Square(this.z, this.x, this.y);

  final int z, x, y;

  /// Reads "9-454-201", or gives null for anything else.
  static Square? parse(String id) {
    final parts = _form.firstMatch(id);
    if (parts == null) return null;
    final [z, x, y] = [for (var i = 1; i <= 3; i++) int.parse(parts.group(i)!)];
    return z > 14 || x >= 1 << z || y >= 1 << z ? null : Square(z, x, y);
  }

  static final _form = RegExp(r'^(\d{1,2})-(\d{1,5})-(\d{1,5})$');

  /// What its files are called, here and on the server.
  String get id => '$z-$x-$y';

  /// Whether the map tile [tz]/[tx]/[ty] is in this square's file: it lies
  /// inside the square, or is one of the coarser ones around it.
  bool hasTile(int tz, int tx, int ty) =>
      tz >= z ? tx >> (tz - z) == x && ty >> (tz - z) == y : x >> (z - tz) == tx && y >> (z - tz) == ty;

  @override
  bool operator ==(Object other) => other is Square && other.z == z && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(z, x, y);

  @override
  String toString() => id;
}

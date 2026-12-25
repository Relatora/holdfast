import 'package:flutter/foundation.dart';

/// Every basemap on this device: the downloaded regions, a file each, and
/// the squares of the saved areas.
@immutable
class MapFiles {
  const MapFiles(this.regions, {this.squares});

  static const none = MapFiles([]);

  /// Paths or URLs `PmTilesArchive.from` can open, read in this order.
  final List<String> regions;
  final SquareFiles? squares;

  bool get isEmpty => regions.isEmpty && squares == null;

  @override
  bool operator ==(Object other) =>
      other is MapFiles && listEquals(other.regions, regions) && other.squares == squares;

  @override
  int get hashCode => Object.hash(Object.hashAll(regions), squares);
}

/// Where the squares' map files are, by square id, and the file with the
/// whole world at low zoom.
@immutable
class SquareFiles {
  const SquareFiles(this.maps, {this.overview});

  final Map<String, String> maps;
  final String? overview;

  @override
  bool operator ==(Object other) =>
      other is SquareFiles && other.overview == overview && mapEquals(other.maps, maps);

  @override
  int get hashCode => Object.hash(overview, Object.hashAllUnordered(maps.keys));
}

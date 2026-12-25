import '../areas/square_tiles.dart';
import 'map_files.dart';
import 'resilient_tile_provider.dart';

/// Opens everything in [files] as one map, with [remote], the streamed
/// planet build, for wherever they end. See [LayeredTileArchive].
Future<TileArchive> openMaps(MapFiles files, {String? remote}) async => LayeredTileArchive(
  [
    for (final region in files.regions) await PmTilesTileArchive.open(region),
    if (files.squares case final squares?) SquareTileArchive(squares),
  ],
  openRemote: remote == null ? null : () => PmTilesTileArchive.open(remote),
);

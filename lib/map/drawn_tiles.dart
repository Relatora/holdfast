import 'drawn_tiles_stub.dart' if (dart.library.io) 'drawn_tiles_io.dart' as impl;

/// Where the map layer keeps the tiles it has read and drawn.
///
/// The layer's package stores both on disk and, for the first seconds of a
/// new layer, uses whatever is there without asking how old it is or which
/// maps it came from. In one folder for everything, a square drawn before
/// its map was here would come back after it was. So each set of maps that
/// is opened gets a folder of its own.
typedef DrawnTiles = impl.DrawnTiles;

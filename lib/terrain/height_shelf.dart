import 'dart:typed_data';

import 'height_shelf_stub.dart' if (dart.library.io) 'height_shelf_io.dart' as impl;

/// Where the height tiles are kept on the device, as the pictures they
/// came as (a few kilobytes each). Another [folder] keeps other pictures, for
/// themselves.
abstract interface class HeightShelf {
  factory HeightShelf({String folder}) = impl.DeviceHeightShelf;

  Future<Uint8List?> read(String name);
  Future<void> write(String name, Uint8List bytes);
  Future<bool> has(String name);

  /// Lets go of the ones not used for the longest, once there is more than
  /// [limit] bytes of them.
  Future<void> trim({int limit});
}

import 'dart:typed_data';

import 'height_shelf.dart';

/// Where there are no files, nothing is kept: heights are only there online.
class DeviceHeightShelf implements HeightShelf {
  DeviceHeightShelf({String folder = ''});

  @override
  Future<Uint8List?> read(String name) async => null;
  @override
  Future<void> write(String name, Uint8List bytes) async {}
  @override
  Future<bool> has(String name) async => false;
  @override
  Future<void> trim({int limit = 0}) async {}
}

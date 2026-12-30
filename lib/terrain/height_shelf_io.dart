import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'height_shelf.dart';

/// One small file for each tile, in a folder beside the maps.
class DeviceHeightShelf implements HeightShelf {
  DeviceHeightShelf({Future<Directory> Function()? home, this.folder = 'terrain'})
    : _home = home ?? getApplicationSupportDirectory;

  final String folder;

  final Future<Directory> Function() _home;
  Future<Directory>? _dir;

  Future<File> _file(String name) async {
    final dir = await (_dir ??= _home().then(
      (home) => Directory('${home.path}${Platform.pathSeparator}$folder').create(recursive: true),
    ));
    return File('${dir.path}${Platform.pathSeparator}$name');
  }

  @override
  Future<Uint8List?> read(String name) async {
    try {
      return await (await _file(name)).readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<bool> has(String name) async => (await _file(name)).exists();

  @override
  Future<void> write(String name, Uint8List bytes) async {
    try {
      // Whole or not at all: a half-written tile would be a wrong height.
      final part = await _file('$name.part');
      await part.writeAsBytes(bytes, flush: true);
      await part.rename((await _file(name)).path);
    } on FileSystemException {
      // A full disk only means that it is fetched again.
    }
  }

  @override
  Future<void> trim({int limit = 160 << 20}) async {
    try {
      final dir = (await _file('x')).parent;
      final files = <(File, FileStat)>[];
      var total = 0;
      await for (final entry in dir.list()) {
        if (entry is! File) continue;
        final stat = await entry.stat();
        total += stat.size;
        files.add((entry, stat));
      }
      if (total <= limit) return;
      files.sort((a, b) => a.$2.accessed.compareTo(b.$2.accessed));
      for (final (file, stat) in files) {
        if (total <= limit * 0.8) break;
        await file.delete();
        total -= stat.size;
      }
    } on FileSystemException {
      // Next time.
    }
  }
}

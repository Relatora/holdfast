import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

class DrawnTiles {
  static int _count = 0;

  /// What earlier runs of the app left behind goes first: their maps may
  /// have changed, and nothing else deletes it.
  static Future<Directory>? _root;

  static Future<Directory> _swept() async {
    final temp = await getTemporaryDirectory();
    final root = Directory('${temp.path}/holdfast_tiles');
    // The second is where they were kept before 0.23.1.
    for (final old in [root, Directory('${temp.path}/.vector_map')]) {
      await _delete(old);
    }
    return root;
  }

  /// A new "first run", for tests.
  @visibleForTesting
  static void startOver() => _root = null;

  final _name = '${_count++}';

  Future<Directory> folder() async => Directory('${(await (_root ??= _swept())).path}/$_name');

  /// Deletes them. A tile still being drawn can put the folder back; the
  /// next run sweeps that up.
  void clear() => unawaited(folder().then(_delete, onError: (_) {}));

  static Future<void> _delete(Directory folder) async {
    try {
      if (await folder.exists()) await folder.delete(recursive: true);
    } on FileSystemException {
      // In use, on Windows. Next time, then.
    }
  }
}

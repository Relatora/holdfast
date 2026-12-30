/// What covers a part of the world and has no one place, laid over the globe
/// under everything that is going on: the ice on the sea, and how it flows.
///
/// The server makes a picture of the whole world of it about once a day
/// (server/world_layers.go). It is fetched once, kept beside the maps, and in
/// memory only while somebody looks at the globe.
library;

import 'package:flutter/foundation.dart';

import '../terrain/height_shelf.dart';

/// What the picture of the world says about a layer.
@immutable
class WorldLayer {
  const WorldLayer({required this.id, required this.source, required this.day, required this.file});

  /// Null for what isn't one.
  static WorldLayer? fromJson(Object? json) {
    if (json case {'id': final String id, 'name': final String name, 'day': final String day, 'file': final String file}) {
      final at = DateTime.tryParse(day);
      // It becomes the name of a file here.
      if (at == null || !RegExp(r'^[\w-]+\.png$').hasMatch(file)) return null;
      return WorldLayer(id: id, source: name, day: at, file: file);
    }
    return null;
  }

  static const seaIce = 'ice', seaCurrents = 'currents';

  final String id;

  /// Whose word it is.
  final String source;

  /// The day it shows.
  final DateTime day;
  final String file;

  /// Too old to be shown at all. The edge of the ice moves some ten
  /// kilometres a day, which on a globe is nothing much for two weeks. The
  /// great currents stay, but what turns off from them has moved on in one.
  bool isWorthless(DateTime now) => now.difference(day) > Duration(days: id == seaCurrents ? 8 : 14);

  /// The newest should have come by now. They are a day or two old at best.
  bool isLate(DateTime now) => now.difference(day) > const Duration(days: 5);
}

/// The files of the layers on this device. The heights of the land are kept
/// in the same way, in a folder of their own.
HeightShelf layerShelf() => HeightShelf(folder: 'layers');

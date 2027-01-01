/// Platform-specific storage for downloaded regions.
///
/// Phones and desktops save regions as real files so they work with no
/// connection. Browsers can't hold multi-gigabyte files reliably, so the web
/// build streams tiles from the server instead; it exists for previews and
/// demos, and says so in the UI.
library;

import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'region_files_stub.dart'
    if (dart.library.io) 'region_files_io.dart'
    if (dart.library.js_interop) 'region_files_web.dart' as impl;

/// Lets a running download be stopped from the UI.
class DownloadCancel {
  bool _cancelled = false;
  final _listeners = <void Function()>[];

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final listener in _listeners) {
      listener();
    }
  }

  void onCancel(void Function() listener) => _listeners.add(listener);
}

/// Thrown when a download stops because the user cancelled it.
class DownloadCancelledException implements Exception {
  const DownloadCancelledException();
}

/// Small binary files that travel with a region's map, each built by a tool
/// in `tool/` and decoded by the app.
enum SidePack {
  /// Road and rail network for directions (`RoutingGraph`).
  routing('routing.bin', 'routingBytes'),

  /// People per grid cell, for casualty estimates (`PopulationGrid`).
  population('population.bin', 'populationBytes'),

  /// Where the region's cell towers are, for offline positioning when GPS
  /// can't get a fix (`CellPack`).
  cells('cells.bin', 'cellsBytes'),

  /// House numbers, for finding an address offline (`address_book.dart`).
  addresses('addresses.bin', 'addressesBytes'),

  /// Shops, restaurants and offices, for finding one offline
  /// (`business_book.dart`).
  businesses('businesses.bin', 'businessesBytes'),

  /// The streets of a country, divided in squares so that only those of a trip
  /// are read (`streets_file.dart`). A city has [routing] instead.
  streets('streets.bin', 'streetsBytes');

  const SidePack(this.extension, this.indexKey);

  /// File name after the region id: `<id>.<extension>`.
  final String extension;

  /// The size field for this pack in the server's `index.json`.
  final String indexKey;

  String fileName(String regionId) => '$regionId.$extension';
}

/// All of a file that [RegionFiles.packSource] named; null when it is gone.
/// Reads while everything waits, so not for the isolate that draws.
///
/// A source can also be a part of a file, as [partOf] names it.
Uint8List? readSource(String source) {
  final part = _part.firstMatch(source);
  if (part == null) return impl.readSource(source);
  return impl.readPart(part[1]!, int.parse(part[2]!), int.parse(part[3]!));
}

/// The [length] bytes from [start] of the file [source], for [readSource].
String partOf(String source, int start, int length) => '$source|$start|$length';

/// No file name has this sign on Windows, and none of ours anywhere.
final _part = RegExp(r'^(.*)\|(\d+)\|(\d+)$', dotAll: true);

/// Said when a map doesn't fit.
const noRoom = "There isn't enough room on this device";

/// Whether [error] is a full disk: 28 on Android, 39 or 112 on Windows.
bool isFull(Object error) => RegExp(r'errno = (28|39|112)\b').hasMatch('$error');

abstract class RegionFiles {
  /// [newClient] makes the HTTP clients downloads use (by default plain
  /// ones); the app passes gated clients, so offline mode stops downloads
  /// too.
  factory RegionFiles({http.Client Function()? newClient}) = impl.PlatformRegionFiles;

  /// False on the web, where regions are streamed rather than stored.
  bool get storesOffline;

  /// Downloads a region's basemap and, when the server has them, its POI
  /// pack and side [packs]. [onProgress] receives basemap bytes so far and
  /// the expected total; [onPacks] the bytes so far of all the rest, which
  /// comes first.
  ///
  /// Partial downloads resume where they stopped, unless [restart] is set:
  /// the caller sets it when the server has rebuilt the region since the
  /// partial download began, because resuming would splice two different
  /// builds into one corrupt file.
  ///
  /// Everything downloads beside the region's current files and replaces
  /// them only once all of it has arrived, so updating a map that is on
  /// screen never leaves it half old, half new.
  ///
  /// Without a [basemap] the one that is already here stays.
  Future<void> download({
    required String regionId,
    required Uri? basemap,
    Uri? pois,
    Map<SidePack, Uri> packs = const {},
    required void Function(int received, int total) onProgress,
    void Function(int received)? onPacks,
    required DownloadCancel cancel,
    bool restart = false,
  });

  Future<bool> isDownloaded(String regionId);

  /// Whether a file of [regionId] is here with nothing in it, as a device
  /// that loses power right after a download can leave it. It counts as not
  /// being here everywhere else.
  Future<bool> isDamaged(String regionId);

  /// A path or URL that `PmTilesArchive.from` can open.
  Future<String> basemapSource(String regionId);

  /// The region's POI pack JSON, or null if it has none.
  Future<String?> readPois(String regionId);

  /// One of the region's side packs, or null if it has none.
  Future<Uint8List?> readPack(String regionId, SidePack pack);

  /// Where one of the region's side packs is, for [readSource] in another
  /// isolate; null if it has none.
  Future<String?> packSource(String regionId, SidePack pack);

  /// Stores a side pack fetched after the region itself was downloaded
  /// (maps saved before that pack existed), so it works offline next time.
  Future<void> savePack(String regionId, SidePack pack, Uint8List bytes);

  Future<void> delete(String regionId);

  /// Deletes what has arrived of a download that isn't finished. The map
  /// itself stays.
  Future<void> discardParts(String regionId);
}

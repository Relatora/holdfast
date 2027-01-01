import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'region_files.dart';

Uint8List? readSource(String source) {
  final file = File(source);
  return file.existsSync() ? file.readAsBytesSync() : null;
}

/// Null as well when the file is too short for it.
Uint8List? readPart(String source, int start, int length) {
  final file = File(source);
  if (!file.existsSync()) return null;
  final open = file.openSync();
  try {
    if (start + length > open.lengthSync()) return null;
    open.setPositionSync(start);
    return open.readSync(length);
  } finally {
    open.closeSync();
  }
}

/// Phones and desktops: regions live under the app-support directory as
/// `<id>.pmtiles`, `<id>.pois.json` and one file per [SidePack].
///
/// Files download to a `.part` name and are renamed only when complete, so a
/// half-finished download can never be mistaken for a usable map. If the app
/// is killed mid-download, the next attempt sends an HTTP `Range` header and
/// continues from the bytes already on disk, which matters for multi-gigabyte
/// country and continent files on flaky connections.
class PlatformRegionFiles implements RegionFiles {
  PlatformRegionFiles({http.Client Function()? newClient}) : _newClient = newClient ?? http.Client.new;

  final http.Client Function() _newClient;
  Directory? _dir;

  Future<Directory> _regionsDir() async {
    final existing = _dir;
    if (existing != null) return existing;
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}${Platform.pathSeparator}regions');
    await dir.create(recursive: true);
    return _dir = dir;
  }

  Future<File> _file(String name) async =>
      File('${(await _regionsDir()).path}${Platform.pathSeparator}$name');

  @override
  bool get storesOffline => true;

  @override
  Future<void> download({
    required String regionId,
    required Uri? basemap,
    Uri? pois,
    Map<SidePack, Uri> packs = const {},
    required void Function(int received, int total) onProgress,
    void Function(int received)? onPacks,
    required DownloadCancel cancel,
    bool restart = false,
  }) async {
    // Every file lands as "<name>.part" first. Only when all of them have
    // arrived are they renamed into place, so an update of the map on
    // screen swaps old for new in one step, and a cancelled or failed
    // update leaves the old map whole.
    final staged = <File>[];
    // What is left of an older build must not be continued: not now, and not by
    // the next try either, should this one be cut off before it gets to them.
    if (restart) await discardParts(regionId);

    // The side packs first: an update may have nothing else.
    final client = _newClient();
    cancel.onCancel(client.close);
    var received = 0;
    var lastReport = DateTime.now();
    try {
      for (final (url, name) in [
        (pois, '$regionId.pois.json'),
        for (final MapEntry(key: pack, value: url) in packs.entries) (url, pack.fileName(regionId)),
      ]) {
        if (url == null) continue;
        if (cancel.isCancelled) throw const DownloadCancelledException();
        // Straight to the file: a big city's streets are 40 MB, a country's 80,
        // and what is here of them already isn't fetched again.
        final part = File('${(await _file(name)).path}.part');
        final here = await part.exists() ? await part.length() : 0;
        final request = http.Request('GET', url);
        if (here > 0) request.headers['Range'] = 'bytes=$here-';
        var response = await client.send(request);
        if (response.statusCode == 416 && !_isAll(response, here)) {
          // More than there is: not the same file.
          await response.stream.drain<void>();
          response = await client.send(http.Request('GET', url));
        }
        if (response.statusCode == 416) {
          // All of it is here: there is nothing from there on.
          await response.stream.drain<void>();
          staged.add(part);
          onPacks?.call(received += here);
        } else if (response.statusCode == 200 || response.statusCode == 206) {
          final goesOn = response.statusCode == 206;
          if (goesOn) received += here;
          final sink = part.openWrite(mode: goesOn ? FileMode.append : FileMode.write);
          try {
            await for (final chunk in response.stream) {
              sink.add(chunk);
              received += chunk.length;
              final now = DateTime.now();
              if (now.difference(lastReport).inMilliseconds > 100) {
                onPacks?.call(received);
                lastReport = now;
              }
            }
          } finally {
            await sink.close();
          }
          staged.add(part);
          onPacks?.call(received);
        } else if (response.statusCode != 404) {
          // 404: this map has none. Anything else is a server in trouble,
          // and a map that silently lacks its places is worse than waiting.
          throw HttpException('Download failed (${response.statusCode})', uri: url);
        }
      }
    } on http.ClientException {
      if (cancel.isCancelled) throw const DownloadCancelledException();
      rethrow;
    } finally {
      client.close();
    }

    final basemapPart = File('${(await _file('$regionId.pmtiles')).path}.part');
    if (basemap == null && await basemapPart.exists()) await basemapPart.delete();
    if (basemap != null) {
      await _resumableDownload(basemap, basemapPart, onProgress, cancel);
      staged.add(basemapPart);
    }

    // All of them on the disk itself before any gets its name: a phone that
    // dies just after an update would otherwise keep the names, and nothing
    // in the files.
    for (final part in staged) {
      // Opening it for this would make one that isn't there, with nothing in it.
      if (!await part.exists() || await part.length() == 0) throw FileSystemException('Nothing arrived', part.path);
      final file = await part.open(mode: FileMode.append);
      try {
        await file.flush();
      } finally {
        await file.close();
      }
    }
    for (final part in staged) {
      await replaceFile(part, File(part.path.substring(0, part.path.length - '.part'.length)));
    }
  }

  /// Whether the [here] bytes that are here are the whole file, by what a
  /// server says that has none after them: `Content-Range: bytes */1234`.
  static bool _isAll(http.BaseResponse response, int here) =>
      here > 0 && response.headers['content-range']?.split('/').last == '$here';

  /// Downloads [url] into [part], continuing from whatever is already there.
  Future<void> _resumableDownload(
    Uri url,
    File part,
    void Function(int received, int total) onProgress,
    DownloadCancel cancel,
  ) async {
    var received = await part.exists() ? await part.length() : 0;

    final client = _newClient();
    cancel.onCancel(client.close);
    try {
      final request = http.Request('GET', url);
      if (received > 0) request.headers['Range'] = 'bytes=$received-';
      var response = await client.send(request);
      if (response.statusCode == 416) {
        await response.stream.drain<void>();
        if (_isAll(response, received)) return onProgress(received, received);
        response = await client.send(http.Request('GET', url));
      }

      if (response.statusCode == 200) {
        received = 0; // server ignored the Range header: start over
      } else if (response.statusCode != 206) {
        throw HttpException('Download failed (${response.statusCode})', uri: url);
      }
      final total = received + (response.contentLength ?? 0);

      final sink = part.openWrite(mode: received > 0 ? FileMode.append : FileMode.write);
      try {
        var lastReport = DateTime.now();
        await for (final chunk in response.stream) {
          sink.add(chunk);
          received += chunk.length;
          // Throttle UI updates to ~10/s; a fast link delivers thousands of chunks.
          final now = DateTime.now();
          if (now.difference(lastReport).inMilliseconds > 100) {
            onProgress(received, total);
            lastReport = now;
          }
        }
      } finally {
        await sink.close();
      }
      onProgress(received, total);
    } on http.ClientException {
      if (cancel.isCancelled) throw const DownloadCancelledException();
      rethrow;
    } finally {
      client.close();
    }
  }

  @override
  Future<bool> isDownloaded(String regionId) async => await _whole('$regionId.pmtiles') != null;

  @override
  Future<bool> isDamaged(String regionId) async {
    for (final name in _namesOf(regionId)) {
      final file = await _file(name);
      if (await file.exists() && await file.length() == 0) return true;
    }
    return false;
  }

  /// The file called [name], if it is here with something in it.
  Future<File?> _whole(String name) async {
    final file = await _file(name);
    return await file.exists() && await file.length() > 0 ? file : null;
  }

  @override
  Future<String> basemapSource(String regionId) async => (await _file('$regionId.pmtiles')).path;

  @override
  Future<String?> readPois(String regionId) async => (await _whole('$regionId.pois.json'))?.readAsString();

  @override
  Future<Uint8List?> readPack(String regionId, SidePack pack) async =>
      (await _whole(pack.fileName(regionId)))?.readAsBytes();

  @override
  Future<String?> packSource(String regionId, SidePack pack) async => (await _whole(pack.fileName(regionId)))?.path;

  @override
  Future<void> savePack(String regionId, SidePack pack, Uint8List bytes) async {
    final file = await _file(pack.fileName(regionId));
    // Under a name of its own: an update may be writing to the usual one.
    final part = File('${file.path}.${_saves++}.part');
    try {
      await part.writeAsBytes(bytes, flush: true);
      await replaceFile(part, file);
    } finally {
      if (await part.exists()) await part.delete();
    }
  }

  int _saves = 0;

  @override
  Future<void> delete(String regionId) async {
    final names = _namesOf(regionId);
    await _delete(names.expand((name) => [name, '$name.part']));
    // What a save that was cut short has left.
    await for (final file in (await _regionsDir()).list()) {
      final name = file.uri.pathSegments.last;
      if (name.endsWith('.part') && names.any((n) => name.startsWith('$n.'))) await file.delete();
    }
  }

  @override
  Future<void> discardParts(String regionId) => _delete(_namesOf(regionId).map((name) => '$name.part'));

  static List<String> _namesOf(String regionId) => [
    '$regionId.pmtiles',
    '$regionId.pois.json',
    for (final pack in SidePack.values) pack.fileName(regionId),
  ];

  Future<void> _delete(Iterable<String> names) async {
    for (final name in names) {
      final file = await _file(name);
      if (await file.exists()) await file.delete();
    }
  }
}

/// Renames [part] over [target], which is there, old or new, at any moment.
///
/// On Windows a file can't be replaced while something is reading it, and
/// the map reads its archive a tile at a time (opening and closing the
/// file for each read). So a swap that collides with a read is retried a
/// few times; the reads are short, and the next one finds the new file.
Future<void> replaceFile(File part, File target) async {
  for (var attempt = 1;; attempt++) {
    try {
      await part.rename(target.path);
      return;
    } on FileSystemException {
      if (attempt >= 10) rethrow;
      await Future<void>.delayed(Duration(milliseconds: 50 * attempt));
    }
  }
}

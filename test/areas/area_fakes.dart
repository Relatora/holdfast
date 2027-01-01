import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:holdfast/regions/region_files.dart';
import 'package:http/http.dart' as http;

/// Keeps what is "downloaded" in memory. Hand the same one to a second store
/// and it is the same device after a restart.
class FakeFiles implements RegionFiles {
  /// The files there are, by region or square id, with their places.
  final saved = <String, String?>{};

  /// Those that lost what was in their file, until the next download.
  final damaged = <String>{};

  /// Every download, in order, and whether it had to start afresh.
  final fetched = <({String id, String? map, bool restart})>[];
  final deleted = <String>[];

  /// The squares whose streets are here.
  final streets = <String>{};

  /// And those whose house numbers are, and the file they are all in.
  final addresses = <String>{}, businesses = <String>{};
  String? addressesIn, businessesIn;

  /// The real file with them, for tests that read it.
  String? streetsIn;

  /// The size each file turns out to have, and what goes wrong getting it.
  int Function(String id) sizeOf = (_) => 1000;
  Future<void> Function(String id, DownloadCancel cancel)? before;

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
    fetched.add((id: regionId, map: basemap?.toString(), restart: restart));
    await before?.call(regionId, cancel);
    if (cancel.isCancelled) throw const DownloadCancelledException();
    if (packs.containsKey(SidePack.routing)) {
      onPacks?.call(5000);
      streets.add(regionId);
    }
    if (packs.containsKey(SidePack.addresses)) {
      onPacks?.call(packs.containsKey(SidePack.routing) ? 5700 : 700);
      addresses.add(regionId);
    }
    if (packs.containsKey(SidePack.businesses)) businesses.add(regionId);
    if (basemap == null) return;
    damaged.remove(regionId);
    final size = sizeOf(regionId);
    onProgress(size ~/ 2, size);
    onProgress(size, size);
    saved[regionId] = pois == null
        ? null
        : jsonEncode({
            'pois': [
              {
                'id': 'n$regionId',
                'cat': 'medical',
                'name': 'Clinic of $regionId',
                'lat': 35.6,
                'lon': 139.7,
                'tags': {'amenity': 'clinic'},
              },
            ],
            'parking': [
              [35.6, 139.7],
            ],
          });
  }

  @override
  Future<bool> isDownloaded(String regionId) async => saved.containsKey(regionId) && !damaged.contains(regionId);
  @override
  Future<bool> isDamaged(String regionId) async => damaged.contains(regionId);
  @override
  Future<String> basemapSource(String regionId) async => 'files/$regionId';
  @override
  Future<String?> readPois(String regionId) async => saved[regionId];
  @override
  Future<String?> packSource(String regionId, SidePack pack) async => switch (pack) {
    SidePack.routing when streets.contains(regionId) => streetsIn ?? 'files/$regionId.streets',
    SidePack.addresses when addresses.contains(regionId) => addressesIn ?? 'files/$regionId.addresses',
    SidePack.businesses when businesses.contains(regionId) => businessesIn ?? 'files/$regionId.businesses',
    _ => null,
  };

  @override
  Future<Uint8List?> readPack(String regionId, SidePack pack) async => null;
  @override
  Future<void> savePack(String regionId, SidePack pack, Uint8List bytes) async {}
  @override
  Future<void> discardParts(String regionId) async {}

  @override
  Future<void> delete(String regionId) async {
    saved.remove(regionId);
    streets.remove(regionId);
    addresses.remove(regionId);
    businesses.remove(regionId);
    deleted.add(regionId);
  }
}

/// A map server that prepares areas: `server/areas.go` in miniature.
class FakeAreaServer {
  /// Which squares an area has, by its latitude as asked for.
  final squares = <String, List<String>>{};

  /// How each square is doing, "missing" unless it says so here.
  final state = <String, String>{};
  final builtAt = <String, DateTime>{};
  int world = 45;

  /// It makes house numbers, and lists of businesses.
  bool addresses = false, businesses = false;

  /// Squares take this many looks to be prepared once asked for.
  int looks = 2;
  final _left = <String, int>{};

  /// Every question about an area: "POST 35.0000 50".
  final asked = <String>[];

  /// Answers this instead, while set.
  http.Response? Function(http.Request)? instead;

  static final built = DateTime.utc(2027, 1, 1, 3);

  Future<http.Response> handle(http.Request request) async {
    if (request.url.path.endsWith('/index.json')) {
      return http.Response(jsonEncode({'regions': <String, Object>{}}), 200);
    }
    if (request.url.path != '/v1/areas') return http.Response('404 page not found', 404);
    final q = request.url.queryParameters;
    asked.add('${request.method} ${q['lat']} ${q['km']}');
    if (instead?.call(request) case final answer?) return answer;
    final all = squares[q['lat']] ?? const [];
    for (final id in all) {
      if (request.method == 'POST' && (state[id] ?? 'missing') != 'ready') {
        state[id] = 'waiting';
        _left.putIfAbsent(id, () => looks);
      } else if (state[id] == 'waiting' && (_left[id] = _left[id]! - 1) <= 0) {
        state[id] = 'ready';
      }
    }
    return http.Response(
      jsonEncode({
        'squares': [
          for (final id in all)
            {
              'id': id,
              'state': state[id] ?? 'missing',
              if (state[id] == 'ready') ...{
                'bytes': {'map': 1000, 'places': 10, 'streets': 5000, if (addresses) 'addresses': 700, if (businesses) 'businesses': 300},
                'builtAt': (builtAt[id] ?? built).toIso8601String(),
              },
              if (state[id] == 'failed') 'error': 'no data there',
            },
        ],
        'world': world,
        'ready': false,
        'ahead': 3,
      }),
      200,
    );
  }
}

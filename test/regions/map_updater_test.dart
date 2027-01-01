import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/notify/notifications.dart';
import 'package:holdfast/regions/map_updater.dart';
import 'package:holdfast/regions/region_files.dart';
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/regions/update_watcher.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Bundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(utf8.encode('''
{"regions": [
  {"id": "ottawa", "name": "Ottawa", "level": "city", "bbox": [-76.4, 45.2, -75.3, 45.6], "approxBytes": 1000},
  {"id": "sarnia", "name": "Sarnia", "level": "city", "bbox": [-82.5, 42.9, -82.2, 43.1], "approxBytes": 1000}
]}'''));
}

/// Downloads that end when the test says so.
class _Files implements RegionFiles {
  final begun = <String>[], discarded = <String>[];

  /// Null: at once.
  Completer<void>? ends;
  Object? fails;
  int cancelled = 0;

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
    begun.add(regionId);
    if (fails case final error?) throw error;
    if (ends case final ends?) {
      cancel.onCancel(() => ends.isCompleted ? null : ends.complete());
      await ends.future;
    }
    if (cancel.isCancelled) {
      cancelled++;
      throw const DownloadCancelledException();
    }
  }

  @override
  Future<bool> isDownloaded(String regionId) async => true;
  @override
  Future<bool> isDamaged(String regionId) async => false;
  @override
  Future<String> basemapSource(String regionId) async => regionId;
  @override
  Future<String?> readPois(String regionId) async => null;
  @override
  Future<String?> packSource(String regionId, SidePack pack) async => null;
  @override
  Future<Uint8List?> readPack(String regionId, SidePack pack) async => null;
  @override
  Future<void> savePack(String regionId, SidePack pack, Uint8List bytes) async {}
  @override
  Future<void> discardParts(String regionId) async => discarded.add(regionId);

  @override
  Future<void> delete(String regionId) async {}
}

class _Notices implements Notifications {
  final shown = <String>[];
  @override
  Future<void> show(NoticeKind kind, {required String title, required String body}) async => shown.add('$title. $body');
  @override
  Future<bool> requestPermission() async => true;
}

void main() {
  const tick = Duration(milliseconds: 5);
  late _Files files;
  late RegionStore store;
  late AppSettings settings;
  late _Notices notices;
  late MapUpdater updater;
  late UpdateWatcher watcher;
  late DateTime now;
  var free = true, busy = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'readyRegions': ['ottawa', 'sarnia'],
      'regionBuiltAt': '{}',
    });
    var built = DateTime.utc(2026, 12, 1);
    files = _Files();
    free = true;
    busy = false;
    now = DateTime.utc(2026, 12, 26, 12);
    store = RegionStore(
      files: files,
      client: MockClient(
        (request) async => http.Response(
          request.url.path.endsWith('/index.json')
              ? jsonEncode({
                  'regions': {
                    for (final id in ['ottawa', 'sarnia'])
                      id: {'pmtilesBytes': 1000, 'builtAt': built.toIso8601String()},
                  },
                })
              : '',
          200,
        ),
      ),
    );
    await store.load(bundle: _Bundle());
    settings = await AppSettings.load();
    // From here on the server has newer ones.
    built = DateTime.utc(2026, 12, 20);
    notices = _Notices();
    updater = MapUpdater(
      regions: store,
      settings: settings,
      busy: () => busy,
      isFree: () async => free,
      look: tick,
      watch: tick,
      clock: () => now,
    )..start();
    watcher = UpdateWatcher(regions: store, settings: settings, notifications: notices, updater: updater)..start();
  });

  tearDown(() {
    updater.dispose();
    watcher.dispose();
    store.dispose();
  });

  Future<void> wait() => Future<void>.delayed(tick * 8);

  test('on Wi-Fi all maps are updated, once, and nobody has to be told', () async {
    await store.refreshHosted();
    await wait();
    expect(files.begun, ['ottawa', 'sarnia']);
    expect(store.updatable, isEmpty);
    expect(notices.shown, isEmpty);
  });

  test('on mobile data they wait for Wi-Fi, and the notification says so', () async {
    free = false;
    await store.refreshHosted();
    await wait();
    expect(files.begun, isEmpty);
    expect(notices.shown.single, contains('by itself on Wi-Fi'));
    free = true;
    await wait();
    expect(files.begun, ['ottawa', 'sarnia']);
  });

  test('not when that is off, and then it is told as ever', () async {
    settings.updateMapsOnWifi = false;
    await store.refreshHosted();
    await wait();
    expect(files.begun, isEmpty);
    expect(notices.shown.single, isNot(contains('by itself')));
    settings.updateMapsOnWifi = true;
    await wait();
    expect(files.begun, hasLength(2));
  });

  test('not on a trip, but right after it', () async {
    busy = true;
    await store.refreshHosted();
    await wait();
    expect(files.begun, isEmpty);
    busy = false;
    await wait();
    expect(files.begun, hasLength(2));
  });

  for (final (why, stop, again) in [
    ('Wi-Fi is gone', () => free = false, () => free = true),
    ('a trip begins', () => busy = true, () => busy = false),
  ]) {
    test('one under way stops when $why, and goes on later', () async {
      files.ends = Completer();
      await store.refreshHosted();
      await wait();
      expect(files.begun, ['ottawa']);
      stop();
      await wait();
      expect(files.cancelled, 1);
      expect(files.begun, ['ottawa']);
      files.ends = null;
      again();
      await wait();
      expect(files.begun, ['ottawa', 'ottawa', 'sarnia']);
    });
  }

  test('one that they started themselves is left alone', () async {
    free = false;
    files.ends = Completer();
    await store.refreshHosted();
    unawaited(store.download(store.byId('ottawa')!));
    await wait();
    expect(files.cancelled, 0);
    files.ends!.complete();
    await wait();
    expect(files.begun, ['ottawa']);
  });

  test('one that they stop stays stopped', () async {
    files.ends = Completer();
    await store.refreshHosted();
    await wait();
    store.cancelDownload(store.byId('ottawa')!);
    files.ends = null;
    await wait();
    expect(files.begun, ['ottawa', 'sarnia']);
  });

  test('one there is no room for is not tried again and again', () async {
    files.fails = Exception('FileSystemException: OS Error, errno = 28');
    await store.refreshHosted();
    await wait();
    expect(files.begun, ['ottawa', 'sarnia']);
    expect(files.discarded, ['ottawa', 'sarnia'], reason: 'half a map would keep the last room there is');
    expect(store.updateError(store.byId('ottawa')!), noRoom);
    now = now.add(const Duration(days: 2));
    await wait();
    expect(files.begun, hasLength(2));
  });

  test('one that fails is tried again later, and then later still', () async {
    files.fails = StateError('no room');
    await store.refreshHosted();
    await wait();
    expect(files.begun, ['ottawa', 'sarnia']);
    now = now.add(const Duration(minutes: 6));
    await wait();
    expect(files.begun, hasLength(4));
    now = now.add(const Duration(minutes: 6));
    await wait();
    expect(files.begun, hasLength(4), reason: 'the second rest is ten minutes');
    files.fails = null;
    now = now.add(const Duration(minutes: 6));
    await wait();
    expect(files.begun, hasLength(6));
    expect(store.updatable, isEmpty);
  });

  test('a download that broke with the Wi-Fi has not failed', () async {
    files.fails = StateError('connection closed');
    await store.refreshHosted();
    free = false;
    await wait();
    files.fails = null;
    free = true;
    await wait();
    expect(store.updatable, isEmpty);
  });

  group('a new map whose download was cut off', () {
    setUp(() async {
      // Sarnia isn't here yet, and somebody asks for it while on the road.
      await store.remove(store.byId('sarnia')!);
      free = false;
      files.fails = StateError('connection closed');
      await store.download(store.byId('sarnia')!);
      files.fails = null;
      files.begun.clear();
      await store.refreshHosted();
    });

    test('goes on by itself on Wi-Fi, before any update', () async {
      await wait();
      expect(files.begun, isEmpty);
      free = true;
      await wait();
      expect(files.begun, ['sarnia', 'ottawa']);
      expect(store.unfinished, isEmpty);
    });

    test('pauses for a trip, and then goes on', () async {
      files.ends = Completer();
      free = true;
      await wait();
      busy = true;
      await wait();
      expect(files.cancelled, 1);
      files.ends = null;
      busy = false;
      await wait();
      expect(files.begun, ['sarnia', 'sarnia', 'ottawa']);
    });

    test('stays stopped when they stop it', () async {
      files.ends = Completer();
      free = true;
      await wait();
      store.cancelDownload(store.byId('sarnia')!);
      files.ends = null;
      await wait();
      expect(files.begun, ['sarnia', 'ottawa']);
      expect(store.unfinished, isEmpty);
    });
  });
}

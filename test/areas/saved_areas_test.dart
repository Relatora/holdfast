import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/areas/saved_area.dart';
import 'package:holdfast/areas/saved_areas.dart';
import 'package:holdfast/net/network_gate.dart';
import 'package:holdfast/regions/map_updater.dart';
import 'package:holdfast/regions/region_files.dart' show SidePack;
import 'package:holdfast/regions/region_store.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'area_fakes.dart';

class _NoCatalog extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(Uint8List.fromList('{"regions": []}'.codeUnits));
}

const _tokyo = LatLng(35, 139), _chiba = LatLng(36, 140);

void main() {
  late FakeAreaServer server;
  late FakeFiles files;
  late NetworkGate gate;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SavedAreas.pollInterval = SavedAreas.retryInterval = const Duration(milliseconds: 1);
    gate = NetworkGate();
    files = FakeFiles()..sizeOf = (id) => id == 'overview' ? 45 : 1000;
    server = FakeAreaServer()
      ..squares['35.0000'] = ['9-1-1', '9-1-2']
      ..squares['36.0000'] = ['9-1-2', '9-1-3'];
  });

  /// The app on this device; again for after a restart.
  Future<RegionStore> open() async {
    final store = RegionStore(files: files, client: GatedClient(gate, MockClient(server.handle)), network: gate);
    addTearDown(store.dispose);
    await store.load(bundle: _NoCatalog());
    return store;
  }

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 2000 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(done(), isTrue, reason: 'waited two seconds');
  }

  RegionPhase phase(RegionStore store, SavedArea area) => store.stateOf(store.byId(area.id)!).phase;

  test('an area nobody asked for is prepared, downloaded and then the map in use', () async {
    final store = await open(), seen = <RegionPhase>{};
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    store.addListener(() {
      if (store.byId(area.id) case final a?) seen.add(store.stateOf(a).phase);
    });
    await until(() => phase(store, area) == RegionPhase.ready);
    expect(seen, containsAll([RegionPhase.preparing, RegionPhase.downloading, RegionPhase.ready]));
    expect(files.saved.keys, ['overview', '9-1-1', '9-1-2']);
    expect(files.fetched.first.map, endsWith('/squares/world.pmtiles'));
    // The only map there is, so it is the one in use, like any first map.
    expect(store.activeRegion?.id, area.id);
    expect(store.readyRegions.single.name, 'Tokyo');
    expect(store.sizeOf(store.activeRegion!), 12020);
    expect(store.activeRegion!.hasStreets, isTrue);
    expect((await store.streetsOf(store.activeRegion!))!.sources.keys, ['9-1-1', '9-1-2']);
    final maps = await store.mapFiles();
    expect(maps.regions, isEmpty);
    expect(maps.squares!.maps.keys, ['9-1-1', '9-1-2']);
    expect(maps.squares!.overview, 'files/overview');
    final places = await store.placesOf(store.activeRegion!);
    expect(places!.pois.map((p) => p.name), ['Clinic of 9-1-1', 'Clinic of 9-1-2']);
    expect(places.knowsParking, isTrue);
  });

  test('it asks once to prepare, and only looks after that', () async {
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => phase(store, area) == RegionPhase.ready);
    expect(server.asked.where((a) => a.startsWith('POST')), ['POST 35.0000 50']);
  });

  test('closed half way, it goes on, and has no square twice', () async {
    server.state.addAll({'9-1-1': 'ready', '9-1-2': 'ready'});
    files.before = (id, cancel) async {
      if (id == '9-1-2') throw http.ClientException('gone');
    };
    final first = await open();
    final area = await first.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => files.fetched.any((f) => f.id == '9-1-2'));
    await first.areas.stop(area);
    // As if the app had been closed instead of the download stopped.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('savedAreas', prefs.getString('savedAreas')!.replaceAll('"wanted":false', '"wanted":true'));

    files
      ..before = null
      ..fetched.clear();
    final again = await open();
    await until(() => phase(again, area) == RegionPhase.ready);
    expect(files.fetched.map((f) => f.id), ['9-1-2']);
    expect(files.fetched.single.restart, isFalse, reason: 'the half that is there is of the same build');

    // Later, with no network at all: still the map in use, places and all.
    files.fetched.clear();
    gate.online = false;
    final offline = await open();
    expect(offline.activeRegion?.id, area.id);
    expect(offline.readyRegions, hasLength(1));
    expect((await offline.placesOf(offline.activeRegion!))!.pois, hasLength(2));
    expect(files.fetched, isEmpty);
  });

  test('half of an older build is not continued', () async {
    server.state.addAll({'9-1-1': 'ready', '9-1-2': 'ready'});
    files.before = (id, cancel) async {
      if (id == '9-1-1') throw http.ClientException('gone');
    };
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => files.fetched.any((f) => f.id == '9-1-1'));
    server.builtAt['9-1-1'] = DateTime.utc(2027, 1, 30);
    files
      ..before = null
      ..fetched.clear();
    await until(() => phase(store, area) == RegionPhase.ready);
    expect(files.fetched.first, (id: '9-1-1', map: 'http://localhost:8787/squares/9-1-1.pmtiles', restart: true));
  });

  test('a file of another size than the server said is fetched again', () async {
    server.state.addAll({'9-1-1': 'ready', '9-1-2': 'ready'});
    var wrong = true;
    files.sizeOf = (id) {
      if (id == 'overview') return 45;
      if (id != '9-1-1' || !wrong) return 1000;
      wrong = false;
      return 999;
    };
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => phase(store, area) == RegionPhase.ready);
    expect(files.fetched.where((f) => f.id == '9-1-1'), hasLength(2));
  });

  test('areas share squares, and a shared one stays until the last goes', () async {
    final store = await open();
    final one = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => phase(store, one) == RegionPhase.ready);
    final two = await store.areas.save(_chiba, 50, 'Chiba');
    await until(() => phase(store, two) == RegionPhase.ready);
    expect(files.fetched.map((f) => f.id), ['overview', '9-1-1', '9-1-2', '9-1-3']);

    await store.remove(one);
    expect(files.saved.keys, ['overview', '9-1-2', '9-1-3']);
    expect(store.activeRegion?.id, two.id);
    await store.remove(two);
    expect(files.saved, isEmpty);
    expect(store.activeRegion, isNull);
  });

  test('one nobody could size waits for a yes when it is big', () async {
    server
      ..squares['35.0000'] = ['9-1-1']
      ..world = SavedAreas.quietBytes;
    files.sizeOf = (id) => id == 'overview' ? SavedAreas.quietBytes : 1000;
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => phase(store, area) == RegionPhase.available);
    expect(files.fetched, isEmpty);
    await store.areas.refresh();
    expect(files.fetched, isEmpty, reason: 'not by itself either');
    await store.download(store.byId(area.id)!);
    expect(phase(store, area), RegionPhase.ready);
  });

  test('a no from the server is shown in its words, and can be tried again', () async {
    server.instead = (_) => http.Response('{"error": "too many areas are waiting; try again later"}', 429);
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => phase(store, area) == RegionPhase.failed);
    expect(store.stateOf(area).error, 'Too many areas are waiting; try again later');
    server.instead = null;
    await store.download(area);
    expect(phase(store, area), RegionPhase.ready);
  });

  test('a square that can\'t be prepared says so', () async {
    server.state.addAll({'9-1-1': 'ready', '9-1-2': 'failed'});
    server.instead = (r) => r.method == 'POST' ? http.Response('{"squares": [{"id": "9-1-1", "state": "ready"}, '
        '{"id": "9-1-2", "state": "failed", "error": "no data there"}], "world": 45}', 200) : null;
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => phase(store, area) == RegionPhase.failed);
    expect(store.stateOf(area).error, 'no data there');
  });

  test('without a connection it waits and goes on by itself', () async {
    var down = true;
    server.instead = (_) => down ? throw http.ClientException('no route') : null;
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => store.stateOf(area).note?.startsWith('No connection') ?? false);
    down = false;
    await until(() => phase(store, area) == RegionPhase.ready);
  });

  test('offline mode stops it, and it goes on when that is off', () async {
    server.state.addAll({'9-1-1': 'ready', '9-1-2': 'ready'});
    files.before = (id, cancel) async {
      while (id == '9-1-2' && !cancel.isCancelled && files.before != null) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    };
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => files.fetched.any((f) => f.id == '9-1-2'));
    gate.online = false;
    await until(() => phase(store, area) == RegionPhase.unavailable);
    files.before = null;
    gate.online = true;
    await until(() => phase(store, area) == RegionPhase.ready);
  });

  test('stopped by hand, it stays stopped', () async {
    server.looks = 1000000;
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => server.asked.length > 2);
    store.cancelDownload(area);
    await until(() => phase(store, area) == RegionPhase.available);
    final asked = server.asked.length;
    await store.areas.refresh();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(server.asked, hasLength(asked));
  });

  test('deleted while it is on its way, nothing of it is left', () async {
    files.before = (id, cancel) async {
      while (id == '9-1-2' && !cancel.isCancelled) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    };
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => files.fetched.any((f) => f.id == '9-1-2'));
    await store.remove(area);
    expect(store.areas.list, isEmpty);
    expect(files.saved, isEmpty);
    expect(files.deleted, contains('9-1-2'), reason: 'half a file is a file too');
  });

  test('a square prepared anew is offered, and replaces only itself', () async {
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => phase(store, area) == RegionPhase.ready);
    final region = store.byId(area.id)!, before = store.dataKey(region);
    expect(store.updateAvailable(region), isFalse);

    server.builtAt['9-1-2'] = DateTime.utc(2027, 1, 30);
    files.fetched.clear();
    await store.refreshHosted();
    expect(store.updatable, [region]);
    expect(store.updateSizeOf(region), 6010, reason: 'its map, places and streets');
    expect(store.updateKey(region), '${area.id}@2027-01-30T00:00:00.000Z');
    await store.update(region);
    expect(files.fetched.map((f) => f.id), ['9-1-2']);
    expect(store.dataKey(region), isNot(before));
    expect(store.updateAvailable(region), isFalse);
  });

  test('an area from before it could give directions gets its streets, and nothing twice', () async {
    var store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => phase(store, area) == RegionPhase.ready);
    // As 0.22.0 left it. The app starts without a connection.
    files.streets.clear();
    gate.online = false;
    store = await open();
    final before = store.byId(area.id)!;
    expect(store.stateOf(before).phase, RegionPhase.ready, reason: 'the map works as it did');
    expect(before.hasStreets, isFalse);
    expect(await store.streetsOf(before), isNull);
    expect(store.updateAvailable(before), isFalse);

    gate.online = true;
    await store.refreshHosted();
    expect(store.updatable.map((r) => r.id), [area.id]);
    expect(store.updateBrings(store.byId(area.id)!), 'for directions');
    expect(store.updateKey(store.byId(area.id)!), startsWith('${area.id}@'), reason: 'it can be announced');
    expect(store.updateSizeOf(store.byId(area.id)!), 10000);
    files.fetched.clear();
    final seen = <int>{};
    store.addListener(() {
      final state = store.stateOf(store.byId(area.id)!);
      if (state.phase == RegionPhase.updating) {
        expect(state.total, 10000);
        seen.add(state.received);
      }
    });
    await store.update(store.byId(area.id)!);
    expect(files.fetched.map((f) => (f.id, f.map)), [('9-1-1', null), ('9-1-2', null)]);
    expect(seen, containsAll([5000, 10000]));
    expect(store.byId(area.id)!.hasStreets, isTrue);
    expect(store.updateAvailable(store.byId(area.id)!), isFalse);
  });

  test('an area from before there were house numbers gets those, and nothing twice', () async {
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => phase(store, area) == RegionPhase.ready);
    server.asked.clear();
    await store.refreshHosted();
    expect(server.asked.last, startsWith('POST'), reason: 'a server only makes what it is asked for');
    expect(store.updateAvailable(store.byId(area.id)!), isFalse, reason: 'this one has none');

    server.addresses = true;
    await store.refreshHosted();
    final now = store.byId(area.id)!;
    expect(store.updateBrings(now), 'with house numbers');
    expect(store.updateSizeOf(now), 1400);
    files.fetched.clear();
    await store.update(now);
    expect(files.fetched.map((f) => (f.id, f.map)), [('9-1-1', null), ('9-1-2', null)]);
    expect(files.addresses, {'9-1-1', '9-1-2'});
    expect(await store.packSources(store.byId(area.id)!, SidePack.addresses), hasLength(2));
    expect(store.updateAvailable(store.byId(area.id)!), isFalse);

    // Complete, it only looks. And that is still so after a restart.
    server.businesses = true;
    files.businesses.addAll(['9-1-1', '9-1-2']);
    server.asked.clear();
    final again = await open();
    await again.refreshHosted();
    expect(server.asked, everyElement(startsWith('GET')));
    expect(again.updatable, isEmpty);
  });

  test('an area from before there were English names asks for them', () async {
    server.addresses = server.businesses = true;
    server.builtAt['9-1-1'] = server.builtAt['9-1-2'] = DateTime.utc(2026, 12, 31);
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => phase(store, area) == RegionPhase.ready);
    await store.refreshHosted();
    expect(server.asked.last, startsWith('POST'));

    server.builtAt.clear(); // made again
    await store.refreshHosted();
    expect(store.updateAvailable(store.byId(area.id)!), isTrue);
    await store.update(store.byId(area.id)!);
    server.asked.clear();
    await store.refreshHosted();
    expect(server.asked, everyElement(startsWith('GET')));
  });

  test('an area without businesses is offered those, by name', () async {
    server.addresses = true;
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => phase(store, area) == RegionPhase.ready);
    server.businesses = true;
    await store.refreshHosted();
    final now = store.byId(area.id)!;
    expect(store.updateBrings(now), 'with businesses');
    expect(store.updateSizeOf(now), 600);
    files.fetched.clear();
    await store.update(now);
    expect(files.fetched.map((f) => (f.id, f.map)), [('9-1-1', null), ('9-1-2', null)]);
    expect(await store.packSources(store.byId(area.id)!, SidePack.businesses), hasLength(2));
    expect(store.updateBrings(store.byId(area.id)!), isNull);
    // One that lacks both gets both in one go.
    files.addresses.clear();
    files.businesses.clear();
    final again = await open();
    await again.refreshHosted();
    expect(again.updateBrings(again.byId(area.id)!), 'with house numbers and businesses');
  });

  test('a new area comes with its house numbers', () async {
    server.addresses = true;
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => phase(store, area) == RegionPhase.ready);
    expect(files.addresses, {'9-1-1', '9-1-2'});
    expect(store.updateAvailable(store.byId(area.id)!), isFalse);
    await store.remove(store.byId(area.id)!);
    expect(files.addresses, isEmpty);
  });

  test('areas saved at the same moment are two areas', () async {
    gate.online = false;
    final store = await open();
    final saved = [for (var i = 0; i < 50; i++) await store.areas.save(_tokyo, 50, 'Tokyo $i')];
    expect({for (final a in saved) a.id}, hasLength(50));
  });

  test('two areas with a square in common have its streets once', () async {
    final store = await open();
    final tokyo = await store.areas.save(_tokyo, 50, 'Tokyo'), chiba = await store.areas.save(_chiba, 50, 'Chiba');
    await until(() => phase(store, tokyo) == RegionPhase.ready && phase(store, chiba) == RegionPhase.ready);
    await store.remove(store.byId(tokyo.id)!);
    expect(files.streets, {'9-1-2', '9-1-3'});
    expect(store.byId(chiba.id)!.hasStreets, isTrue);
  });

  test('an update that fails leaves the map as it is', () async {
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => phase(store, area) == RegionPhase.ready);
    server.builtAt['9-1-2'] = DateTime.utc(2027, 1, 30);
    await store.refreshHosted();
    files.before = (id, cancel) async => throw http.ClientException('gone');
    await store.update(store.byId(area.id)!);
    expect(phase(store, area), RegionPhase.ready);
    expect(store.updateError(area), 'No connection to the map server');
  });

  test('an area you saved is updated by itself on Wi-Fi, and only there', () async {
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => phase(store, area) == RegionPhase.ready);
    var free = false;
    const tick = Duration(milliseconds: 5);
    final updater = MapUpdater(
      regions: store,
      settings: await AppSettings.load(),
      busy: () => false,
      isFree: () async => free,
      look: tick,
      watch: tick,
    )..start();
    addTearDown(updater.dispose);
    server.builtAt['9-1-2'] = DateTime.utc(2027, 1, 30);
    files.fetched.clear();
    await store.refreshHosted();
    await Future<void>.delayed(tick * 10);
    expect(files.fetched, isEmpty);
    expect(store.updateAvailable(store.byId(area.id)!), isTrue);
    free = true;
    await until(() => !store.updateAvailable(store.byId(area.id)!));
    expect(files.fetched, hasLength(1));
  });

  test('a square lost in a power cut is still part of the area, and comes with an update', () async {
    var store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => phase(store, area) == RegionPhase.ready);
    files.damaged.add('9-1-2');
    files.fetched.clear();
    store = await open();
    expect(phase(store, area), RegionPhase.ready);
    expect((await store.mapFiles()).squares!.maps.keys, ['9-1-1'], reason: 'the other one still draws');
    await until(() => store.updateAvailable(store.byId(area.id)!));
    expect(files.fetched, isEmpty, reason: 'not on whatever connection there is');
    await store.updateAll();
    expect(files.fetched.single.map, endsWith('/9-1-2.pmtiles'));
    expect((await store.mapFiles()).squares!.maps.keys, ['9-1-1', '9-1-2']);
    expect(store.updateAvailable(store.byId(area.id)!), isFalse);
  });

  test('no room left is said in words', () async {
    files.before = (id, cancel) async => throw Exception('FileSystemException: OS Error, errno = 112');
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => phase(store, area) == RegionPhase.failed);
    expect(store.stateOf(area).error, "There isn't enough room on this device");
  });

  test('files that were cleared are not taken to be there', () async {
    final store = await open();
    final area = await store.areas.save(_tokyo, 50, 'Tokyo');
    await until(() => phase(store, area) == RegionPhase.ready);
    files.saved.remove('9-1-1');
    files.fetched.clear();
    final again = await open();
    expect(phase(again, area), RegionPhase.available);
    expect(again.activeRegion, isNull);
    expect(files.fetched, isEmpty, reason: 'whoever cleared them may want the room');
  });
}

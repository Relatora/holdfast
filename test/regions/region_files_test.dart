@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/regions/region_files.dart';
import 'package:holdfast/regions/region_files_io.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory dir, maps;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('holdfast_files');
    maps = await Directory('${dir.path}/regions').create();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
  });
  tearDown(() => dir.delete(recursive: true));

  test('dropping half a download leaves the map you have, and every other one, alone', () async {
    List<String> namesOf(String id) => [
      '$id.pmtiles',
      '$id.pois.json',
      for (final pack in SidePack.values) pack.fileName(id),
    ];
    // Two towns whose names begin alike, each with its map and half an update.
    for (final name in [...namesOf('york'), ...namesOf('york-region')]) {
      File('${maps.path}/$name').writeAsStringSync('whole');
      File('${maps.path}/$name.part').writeAsStringSync('half');
    }

    await PlatformRegionFiles().discardParts('york');

    final left = {for (final file in maps.listSync()) file.uri.pathSegments.last};
    expect(left, {
      ...namesOf('york'),
      for (final name in namesOf('york-region')) ...[name, '$name.part'],
    });
    expect(File('${maps.path}/york.pmtiles').readAsStringSync(), 'whole');
  });

  test('an empty file is a damaged map, and as good as not there', () async {
    final files = PlatformRegionFiles();
    for (final name in ['town.pmtiles', 'town.pois.json', 'town.routing.bin']) {
      File('${maps.path}/$name').writeAsStringSync('whole');
    }
    expect(await files.isDamaged('town'), isFalse, reason: 'a map without house numbers is a whole map');
    for (final name in ['town.pmtiles', 'town.pois.json', 'town.routing.bin']) {
      File('${maps.path}/$name').writeAsStringSync('');
    }
    expect(await files.isDamaged('town'), isTrue);
    expect(await files.isDownloaded('town'), isFalse);
    expect(await files.readPois('town'), isNull);
    expect(await files.readPack('town', SidePack.routing), isNull);
    expect(await files.packSource('town', SidePack.routing), isNull);
  });

  test('a download replaces every file, and leaves nothing half-done', () async {
    File('${maps.path}/town.pmtiles').writeAsStringSync('old');
    final server = MockClient((request) async => http.Response('new ${request.url.pathSegments.last}', 200));
    await PlatformRegionFiles(newClient: () => server).download(
      regionId: 'town',
      basemap: Uri.parse('http://maps/town.pmtiles'),
      pois: Uri.parse('http://maps/town.pois.json'),
      packs: {SidePack.routing: Uri.parse('http://maps/town.routing.bin')},
      onProgress: (_, _) {},
      cancel: DownloadCancel(),
    );
    expect({for (final f in maps.listSync().cast<File>()) f.uri.pathSegments.last: f.readAsStringSync()}, {
      for (final name in ['town.pmtiles', 'town.pois.json', 'town.routing.bin']) name: 'new $name',
    });
  });

  test('a file somebody asks for while its update is coming spoils neither', () async {
    final half = Completer<void>(), rest = Completer<void>();
    final server = MockClient.streaming((request, _) async {
      if (!request.url.path.endsWith('.bin')) return http.StreamedResponse(Stream.value(utf8.encode('new map')), 200);
      return http.StreamedResponse(() async* {
        yield utf8.encode('new ');
        half.complete();
        await rest.future;
        yield utf8.encode('streets');
      }(), 200);
    });
    final files = PlatformRegionFiles(newClient: () => server);
    final update = files.download(
      regionId: 'town',
      basemap: Uri.parse('http://maps/town.pmtiles'),
      packs: {SidePack.routing: Uri.parse('http://maps/town.routing.bin')},
      onProgress: (_, _) {},
      cancel: DownloadCancel(),
    );
    await half.future;
    // Two at once, as the map and a trip may both want the streets.
    final streets = utf8.encode('streets of now');
    await Future.wait([for (var i = 0; i < 2; i++) files.savePack('town', SidePack.routing, streets)]);
    expect(utf8.decode((await files.readPack('town', SidePack.routing))!), 'streets of now');
    rest.complete();
    await update;
    expect({for (final f in maps.listSync().cast<File>()) f.uri.pathSegments.last: f.readAsStringSync()}, {
      'town.pmtiles': 'new map',
      'town.routing.bin': 'new streets',
    });
  });

  test('a file that came with nothing in it is no update', () async {
    File('${maps.path}/town.routing.bin').writeAsStringSync('old streets');
    final server = MockClient((request) async => http.Response(request.url.path.endsWith('.bin') ? '' : 'new', 200));
    final update = PlatformRegionFiles(newClient: () => server).download(
      regionId: 'town',
      basemap: Uri.parse('http://maps/town.pmtiles'),
      packs: {SidePack.routing: Uri.parse('http://maps/town.routing.bin')},
      onProgress: (_, _) {},
      cancel: DownloadCancel(),
    );
    await expectLater(update, throwsA(isA<FileSystemException>()));
    expect(File('${maps.path}/town.routing.bin').readAsStringSync(), 'old streets');
    expect(File('${maps.path}/town.pmtiles').existsSync(), isFalse, reason: 'all of it or nothing');
  });

  group('a download that goes on', () {
    // As a server does: the rest of the file, or that there is none.
    late List<String?> ranges;
    http.Client serving(Map<String, String> bodies) => MockClient((request) async {
      final body = bodies[request.url.pathSegments.last]!;
      final range = request.headers['Range'];
      ranges.add(range);
      if (range == null) return http.Response(body, 200);
      final from = int.parse(RegExp(r'\d+').stringMatch(range)!);
      if (from >= body.length) return http.Response('', 416, headers: {'content-range': 'bytes */${body.length}'});
      return http.Response(body.substring(from), 206);
    });
    setUp(() => ranges = []);

    Future<List<int>> get(http.Client server, {bool restart = false}) async {
      final told = <int>[];
      await PlatformRegionFiles(newClient: () => server).download(
        regionId: 'land',
        basemap: Uri.parse('http://maps/land.pmtiles'),
        packs: {SidePack.streets: Uri.parse('http://maps/land.streets.bin')},
        onProgress: (_, _) {},
        onPacks: told.add,
        cancel: DownloadCancel(),
        restart: restart,
      );
      return told;
    }

    const whole = {'land.pmtiles': 'the whole map', 'land.streets.bin': 'all streets'};
    Map<String, String> here() => {
      for (final f in maps.listSync().cast<File>()) f.uri.pathSegments.last: f.readAsStringSync(),
    };

    for (final (what, streets, map) in [
      ('fetches only the rest', 'all st', 'the wh'),
      ('fetches nothing of what is all here', 'all streets', 'the whole map'),
      ('does not trust a part longer than the file', 'something else, longer', 'another map, which is longer'),
    ]) {
      test(what, () async {
        File('${maps.path}/land.streets.bin.part').writeAsStringSync(streets);
        File('${maps.path}/land.pmtiles.part').writeAsStringSync(map);
        final told = await get(serving(whole));
        expect(here(), whole);
        expect(told.last, 'all streets'.length);
        expect(ranges, contains('bytes=${streets.length}-'));
      });
    }

    test('starts over when it is of an older one', () async {
      File('${maps.path}/land.streets.bin.part').writeAsStringSync('old st');
      File('${maps.path}/land.pmtiles.part').writeAsStringSync('old ma');
      await get(serving(whole), restart: true);
      expect(here(), whole);
      expect(ranges, [null, null]);
    });

    test('mixes nothing old in when the new start is cut off as well', () async {
      File('${maps.path}/land.streets.bin.part').writeAsStringSync('old st');
      File('${maps.path}/land.pmtiles.part').writeAsStringSync('old ma');
      await expectLater(
        get(MockClient((_) async => throw http.ClientException('connection closed')), restart: true),
        throwsA(isA<http.ClientException>()),
      );
      await get(serving(whole));
      expect(here(), whole);
    });
  });

  test('a full device is known by its number, on Android and on Windows', () {
    for (final (number, full) in [(28, true), (39, true), (112, true), (2, false), (128, false), (5, false)]) {
      final error = FileSystemException('writeFrom failed', 'a.part', OSError('', number));
      expect(isFull(error), full, reason: '$number');
    }
  });
}

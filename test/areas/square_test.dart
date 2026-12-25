import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/areas/saved_area.dart';
import 'package:holdfast/areas/square.dart';
import 'package:holdfast/areas/square_tiles.dart';
import 'package:holdfast/map/map_files.dart';
import 'package:holdfast/map/resilient_tile_provider.dart';
import 'package:holdfast/pois/nearby.dart';
import 'package:latlong2/latlong.dart';

/// Has every tile, and answers with its own name.
class _Named implements TileArchive {
  _Named(this.name, {this.fail = false});
  final String name;
  bool fail;
  @override
  int get minZoom => 0;
  @override
  int get maxZoom => 14;
  @override
  Future<List<int>> tileBytes(int z, int x, int y) async => fail ? throw const FormatException() : name.codeUnits;
}

void main() {
  test('reads the names of squares, and nothing else', () {
    expect(Square.parse('9-454-201'), const Square(9, 454, 201));
    expect(Square.parse('10-908-402')!.id, '10-908-402');
    for (final other in ['toronto', 'overview', '9-512-0', '9-1', '99-1-1', '9-1-1.pmtiles']) {
      expect(Square.parse(other), isNull, reason: other);
    }
  });

  group('squares as one map', () {
    late List<String> opened;
    SquareTileArchive archive({String? overview = 'world', Map<String, String>? maps, _Named Function(String)? open}) {
      opened = [];
      return SquareTileArchive(
        SquareFiles(maps ?? {'9-454-201': 'tokyo', '9-455-201': 'chiba'}, overview: overview),
        open: (file) async {
          opened.add(file);
          return open?.call(file) ?? _Named(file);
        },
      );
    }

    Future<String> read(TileArchive map, int z, int x, int y) async => String.fromCharCodes(await map.tileBytes(z, x, y));

    test('each tile comes from its square, opened once and only when needed', () async {
      final map = archive();
      expect(opened, isEmpty);
      expect(await read(map, 9, 455, 201), 'chiba');
      expect(await read(map, 14, 455 * 32 + 31, 201 * 32), 'chiba');
      expect(opened, ['chiba']);
      expect(await read(map, 12, 454 * 8 + 3, 201 * 8 + 7), 'tokyo');
      expect(opened, ['chiba', 'tokyo']);
    });

    test('from afar it is the world, and between the two any square of it', () async {
      final map = archive();
      expect(await read(map, 3, 0, 0), 'world');
      expect(await read(map, 7, 454 >> 2, 201 >> 2), 'tokyo');
      expect(await read(map, 8, 455 >> 1, 201 >> 1), anyOf('tokyo', 'chiba'));
    });

    test('outside the squares there is nothing', () async {
      expect(archive().tileBytes(9, 456, 201), throwsA(isA<MissingTileException>()));
      expect(archive().tileBytes(7, 10, 10), throwsA(isA<MissingTileException>()));
      expect(archive(overview: null).tileBytes(3, 0, 0), throwsA(isA<MissingTileException>()));
    });

    test('squares of two sizes work side by side', () async {
      final map = archive(maps: {'9-454-201': 'big', '10-910-402': 'small'});
      expect(await read(map, 12, 454 * 8, 201 * 8), 'big');
      expect(await read(map, 12, 910 * 4, 402 * 4), 'small');
    });

    test('a file replaced by an update is opened again', () async {
      var tries = 0;
      final map = archive(open: (file) => _Named(file, fail: tries++ == 0));
      expect(await read(map, 9, 454, 201), 'tokyo');
      expect(opened, ['tokyo', 'tokyo']);
    });

    test('it does not lower how far in the other maps go', () {
      expect(LayeredTileArchive([archive()], openRemote: () async => _Named('')).maxZoom, 14);
      expect(archive().minZoom, 0);
    });
  });

  group('an area', () {
    final tokyo = SavedArea(id: 'area-1', name: 'Tokyo', center: const LatLng(35.68, 139.69), km: 50);
    final taveuni = SavedArea(id: 'area-2', name: 'Taveuni', center: const LatLng(-16.85, 179.97), km: 50);

    test('is its circle, not the box around it', () {
      expect(tokyo.contains(35.68, 140.2), isTrue);
      expect(tokyo.contains(tokyo.north - 0.02, tokyo.east - 0.02), isFalse);
      expect(tokyo.north - tokyo.south, closeTo(0.898, 0.01));
    });

    test('survives being written down', () {
      final again = SavedArea.fromJson(tokyo.copyWith(squares: ['9-454-201'], upTo: () => 7).toJson());
      expect(again.toJson(), tokyo.copyWith(squares: ['9-454-201'], upTo: () => 7).toJson());
    });

    test('works across the date line', () {
      expect(taveuni.west, lessThan(180));
      expect(taveuni.east, greaterThan(180));
      expect(taveuni.contains(-16.85, -179.9), isTrue);
      // In it, seen with either number; and 30 km past its edge.
      expect(metersFrom(taveuni, const LatLng(-16.85, -179.9)), 0);
      expect(metersFrom(taveuni, const LatLng(-16.85, 179.9)), 0);
      expect(metersFrom(taveuni, const LatLng(-16.85, -179.28)), closeTo(30000, 3000));
      for (final p in taveuni.outline) {
        expect(p.longitude, inInclusiveRange(taveuni.west - 0.01, taveuni.east + 0.01));
      }
    });
  });
}

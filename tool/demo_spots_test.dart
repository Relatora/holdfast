// Where the demo hazards land on real maps, for a look by eye:
//   flutter test tool/demo_spots_test.dart
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/demo_hazards.dart';
import 'package:holdfast/map/map_tiles.dart';
import 'package:holdfast/map/resilient_tile_provider.dart';
import 'package:latlong2/latlong.dart';
import 'package:vector_tile/vector_tile.dart';

void main() {
  final planet = Platform.environment['PLANET'];
  const places = {
    'Sarnia': LatLng(42.975, -82.40),
    'Lake Huron': LatLng(43.35, -82.2),
    'Cairo': LatLng(30.04, 31.23),
    'Venice': LatLng(45.437, 12.335),
    'Tokyo': LatLng(35.65, 139.77),
    'Tromso': LatLng(69.65, 18.96),
    'Male': LatLng(4.175, 73.509),
    'Bavaria': LatLng(48.05, 11.2),
    'Sahara': LatLng(23.4, 5.0),
    'Suva': LatLng(-18.14, 178.44),
  };
  test('demo spots', () async {
    HttpOverrides.global = null;
    final archive = await PmTilesTileArchive.open(planet!);
    await Future.wait([
      for (final MapEntry(key: name, value: at) in places.entries)
        () async {
          final clock = Stopwatch()..start();
          final found = await placeDemoHazards(archive, at, random: Random(1));
          stdout.writeln('$name ${clock.elapsedMilliseconds} ms');
          for (final (hazard, p) in found) {
            stdout.writeln('  ${hazard.type.name} ${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}');
          }
        }(),
    ]);
    final kinds = <String, int>{};
    for (final name in ['Venice', 'Tokyo', 'Sarnia']) {
      for (final tile in await tilesAround(archive, [places[name]!], margin: 3000, finest: 13)) {
        for (final layer in VectorTile.fromBytes(bytes: tile.bytes).layers.where((l) => l.name == 'roads')) {
          for (final f in layer.features) {
            final about = f.decodeProperties();
            final key = [
              about['kind']?.stringValue,
              for (final flag in ['is_bridge', 'is_tunnel'])
                if (about[flag] case final v?) '$flag=${v.boolValue ?? v.stringValue ?? v.intValue}',
            ].join(' ');
            kinds[key] = (kinds[key] ?? 0) + 1;
          }
        }
      }
    }
    stdout.writeln(kinds);
  }, timeout: const Timeout(Duration(minutes: 1)));
}

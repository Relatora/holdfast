import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/map/basemap_layer.dart';
import 'package:holdfast/map/drawn_tiles.dart';
import 'package:holdfast/map/map_files.dart';
import 'package:holdfast/map/resilient_tile_provider.dart';
import 'package:holdfast/theme/app_theme_mode.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

/// A map that has every tile, or none, or can't be reached.
class _Map implements TileArchive {
  _Map(this.fails);

  Exception? fails;
  int given = 0;

  @override
  int get minZoom => 0;

  @override
  int get maxZoom => 14;

  @override
  Future<List<int>> tileBytes(int z, int x, int y) async {
    if (fails case final no?) throw no;
    given++;
    return const []; // a tile with nothing on it
  }
}

/// A square that has no map yet must not be drawn as if it were empty, and
/// has to come in once there is one. The map around a saved Tokyo stayed the
/// colour of the sea after the connection was back.
void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('holdfast_tiles_test');
    DrawnTiles.startOver();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => temp.path,
    );
  });

  tearDown(() {
    try {
      temp.deleteSync(recursive: true);
    } on FileSystemException {
      // A tile was still being written.
    }
  });

  Widget app(TileArchive map, {String? remote}) => MaterialApp(
    home: FlutterMap(
      options: const MapOptions(initialCenter: LatLng(35.7, 140.8), initialZoom: 7),
      children: [
        BasemapLayer(
          local: MapFiles.none,
          remote: remote,
          mode: AppThemeMode.dark,
          open: (_, {remote}) async => map,
        ),
      ],
    ),
  );

  /// Lets the layer's own threads and files get on with it.
  Future<void> wait(WidgetTester tester, bool Function() until) async {
    for (var i = 0; i < 60 && !until(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  List<File> pictures() => [
    for (final file in temp.listSync(recursive: true))
      if (file is File && file.path.endsWith('.png')) file,
  ];

  int drawn(WidgetTester tester) => tester.widgetList<RawImage>(find.byType(RawImage)).where((i) => i.image != null).length;

  /// The layer's package tidies its store three seconds in.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 31));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
  }

  testWidgets('no map there: nothing is drawn, and no picture of nothing is kept', (tester) async {
    await tester.pumpWidget(app(_Map(const MissingTileException())));
    await wait(tester, () => pictures().isNotEmpty);
    expect(pictures(), isEmpty);
    expect(drawn(tester), 0);
    await leave(tester);
  });

  testWidgets('tiles of one set of maps are not shown for the next', (tester) async {
    final before = _Map(null), after = _Map(null);
    await tester.pumpWidget(app(before));
    await wait(tester, () => drawn(tester) > 0 && pictures().isNotEmpty);
    expect(before.given, greaterThan(0));

    await tester.pumpWidget(app(after, remote: 'https://example.org/planet.pmtiles'));
    await wait(tester, () => after.given > 0);
    await wait(tester, () => drawn(tester) > 0);
    expect(after.given, greaterThanOrEqualTo(drawn(tester)));
    expect(drawn(tester), greaterThan(0));
    await leave(tester);
  });

  testWidgets('what an earlier run left behind is not shown', (tester) async {
    for (final folder in ['.vector_map', 'holdfast_tiles/0']) {
      File('${temp.path}/$folder/old.png')
        ..createSync(recursive: true)
        ..writeAsStringSync('old');
    }
    final map = _Map(null);
    await tester.pumpWidget(app(map));
    await wait(tester, () => drawn(tester) > 0);
    expect(pictures().where((f) => f.path.endsWith('old.png')), isEmpty);
    await leave(tester);
  });

  testWidgets('tiles that failed for lack of a connection come in when it is back', (tester) async {
    final map = _Map(const UnreachableTileException());
    await tester.pumpWidget(app(map));
    await wait(tester, () => false);
    expect(drawn(tester), 0);

    map.fails = null;
    await tester.pump(BasemapLayer.askAgainEvery);
    await wait(tester, () => drawn(tester) > 0);
    expect(drawn(tester), greaterThan(0));
    await leave(tester);
  });
}

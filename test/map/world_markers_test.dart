import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/map/world_markers.dart';
import 'package:latlong2/latlong.dart';

const _place = LatLng(42, -82);
const _marker = ValueKey('marker');

void main() {
  group('the copies of the world in view', () {
    List<int> copies(double left, double right, {double view = 1900, double world = 1024}) => [
      for (final c in worldCopies(left: left, right: right, view: view, world: world)) c.copy,
    ];

    test('one for each world, and none that is out of sight', () {
      expect(copies(100, 120), [0, 1]);
      expect(copies(1000, 1020), [0], reason: 'the next would be at 2024');
      expect(copies(-30, -10), [1]);
      expect(copies(3000, 3020), [-2], reason: 'the one before would be at 1976');
      expect(copies(100, 120, world: 1e6), [0]);
      expect(copies(5000, 5020, world: 1e6), isEmpty);
    });

    test('a map that does not repeat has one', () {
      expect(copies(100, 120, world: 0), [0]);
      expect(copies(2000, 2020, world: 0), isEmpty);
    });
  });

  group('markers with a key', () {
    late MapController map;

    Future<void> open(WidgetTester tester, {double zoom = 2, Alignment? alignment}) async {
      map = MapController();
      await tester.binding.setSurfaceSize(const Size(1900, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: FlutterMap(
            mapController: map,
            options: MapOptions(initialCenter: const LatLng(20, 0), initialZoom: zoom),
            children: [
              WorldMarkerLayer(
                markers: [
                  Marker(
                    key: const ValueKey('fire'),
                    point: _place,
                    width: 40,
                    height: 40,
                    alignment: alignment,
                    child: const SizedBox(key: _marker),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    /// Where the markers are, and where the place itself is, left to right.
    void expectOnTheirPlace(WidgetTester tester) {
      final at = map.camera.getOffsetFromOrigin(_place);
      final world = map.camera.getWorldWidthAtZoom();
      final shown = [
        for (final e in find.byKey(_marker).evaluate())
          (e.renderObject! as RenderBox).localToGlobal(const Offset(20, 20)),
      ]..sort((a, b) => a.dx.compareTo(b.dx));
      final expected = [
        for (var copy = -4; copy <= 4; copy++)
          if (at.dx + copy * world >= -20 && at.dx + copy * world <= 1920) at.dx + copy * world,
      ];
      expect(shown, hasLength(expected.length));
      for (final (i, one) in shown.indexed) {
        expect(one.dx, closeTo(expected[i], 0.01));
        expect(one.dy, closeTo(at.dy, 0.01));
      }
    }

    // What was reported: fires that stood still while the world moved away
    // under them, on a window wide enough to show it twice.
    testWidgets('stay on their place on every world as the map is dragged', (tester) async {
      await open(tester);
      expectOnTheirPlace(tester);
      expect(find.byKey(_marker).evaluate().length, greaterThan(1));
      for (final by in const [Offset(300, 0), Offset(700, 60), Offset(-900, -40), Offset(-500, 0)]) {
        await tester.dragFrom(const Offset(950, 500), by);
        await tester.pump();
        expectOnTheirPlace(tester);
      }
      // The map glides on after a drag.
      await tester.pumpAndSettle();
      expectOnTheirPlace(tester);
    });

    testWidgets('and as it is zoomed', (tester) async {
      await open(tester);
      for (final zoom in const [2.6, 4.0, 9.0, 3.0, 2.0]) {
        map.move(_place, zoom);
        await tester.pump();
        expectOnTheirPlace(tester);
      }
    });

    testWidgets('stand where the library would put them', (tester) async {
      await open(tester, zoom: 5, alignment: Alignment.topCenter);
      map.move(_place, 5);
      await tester.pump();
      final box = tester.getRect(find.byKey(_marker));
      expect(box.bottomCenter, const Offset(950, 500));
    });
  });

  // The library's layer breaks with keys, and only shows it on a wide window
  // zoomed far out, so nobody would notice when writing one.
  test('no marker with a key is given to the library\'s own layer', () {
    final wrong = [
      for (final file in Directory('lib').listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart'))
          if (RegExp(r'(?<!World)MarkerLayer\(\s*markers: \[(?:(?!MarkerLayer\()[\s\S])*?\bMarker\(\s*key:')
              .hasMatch(file.readAsStringSync()))
            file.path,
    ];
    expect(wrong, isEmpty);
  });
}

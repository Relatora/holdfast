import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/map/basemap_layer.dart';
import 'package:holdfast/map/map_files.dart';
import 'package:holdfast/theme/app_theme_mode.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

/// The layer nudges a new map until its first tile is asked for. The nudge
/// must never undo a move that somebody else made.
void main() {
  testWidgets('a map moved while the layer starts stays where it was put', (tester) async {
    final map = MapController();
    addTearDown(map.dispose);
    const tokyo = LatLng(35.68, 139.69);
    // Moved in the frame the layer comes in, and again at each stage of the
    // nudge after that.
    await tester.pumpWidget(
      MaterialApp(
        home: FlutterMap(
          mapController: map,
          options: const MapOptions(initialCenter: tokyo, initialZoom: 7),
          children: const [
            BasemapLayer(
              local: MapFiles([], squares: SquareFiles({'9-454-201': 'no such file'})),
              mode: AppThemeMode.light,
            ),
          ],
        ),
      ),
    );
    for (final (i, wait) in [0, 1, 0, 300, 0, 300].indexed) {
      final to = LatLng(35 + i * 0.1, 139);
      map.move(to, 9);
      await tester.pump(Duration(milliseconds: wait));
      await tester.pump();
      await tester.pump();
      expect(map.camera.zoom, 9);
      expect(map.camera.center.latitude, closeTo(to.latitude, 0.001));
      expect(map.camera.center.longitude, closeTo(to.longitude, 0.01));
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 31));
  });
}

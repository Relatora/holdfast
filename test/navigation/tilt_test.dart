import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/navigation/tilt.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const phone = Size(390, 844);
  const pivot = Offset(195, 500);
  TiltGeometry at(double tilt, {Size viewport = phone, Offset where = pivot}) =>
      TiltGeometry(viewport: viewport, pivot: where, tilt: tilt);

  test('you stay put at full size, however far the map leans', () {
    for (final tilt in [0.0, 0.4, 1.0]) {
      final g = at(tilt);
      final spot = g.project(g.pivotInBox)!;
      expect(spot.at, pivot);
      expect(spot.scale, 1);
    }
  });

  test('flat, the map is not distorted', () {
    final g = at(0);
    final spot = g.project(g.pivotInBox + const Offset(60, -200))!;
    expect((spot.at - (pivot + const Offset(60, -200))).distance, lessThan(1e-9));
    expect(spot.scale, 1);
  });

  test('tilted, the road ahead is squeezed and narrows; the road behind widens', () {
    final g = at(1);
    final near = g.project(g.pivotInBox + const Offset(100, -200))!;
    final far = g.project(g.pivotInBox + const Offset(100, -900))!;
    expect(near.at.dy, greaterThan(far.at.dy));
    expect(far.at.dx - pivot.dx, lessThan(near.at.dx - pivot.dx));
    expect(far.scale, lessThan(near.scale));
    expect(g.project(g.pivotInBox + const Offset(0, 100))!.scale, greaterThan(1));
  });

  test('the drawn map and the signs over it agree', () {
    // The map goes through the matrix, the signs through project().
    final g = at(1);
    for (final p in const [Offset(0, 0), Offset(130, -420), Offset(-80, 150)]) {
      final inBox = g.pivotInBox + p;
      final drawn = MatrixUtils.transformPoint(g.matrix, inBox);
      final sign = g.project(inBox)!.at;
      expect(drawn.dx, closeTo(sign.dx, 1e-6));
      expect(drawn.dy, closeTo(sign.dy, 1e-6));
    }
  });

  test('the map reaches the edges of the screen, up to the haze', () {
    for (final (viewport, where) in [
      (phone, pivot),
      (const Size(1160, 740), const Offset(580, 480)),
      (const Size(740, 1160), const Offset(370, 700)),
    ]) {
      for (final tilt in [0.0, 0.5, 1.0]) {
        final g = at(tilt, viewport: viewport, where: where);
        final box = Offset.zero & g.boxSize;
        final horizon = (where.dy - g.horizonRise).clamp(0.0, double.infinity);
        final back = Matrix4.inverted(g.matrix);
        for (final corner in [
          Offset(0, horizon + 1),
          Offset(viewport.width, horizon + 1),
          Offset(0, viewport.height),
          Offset(viewport.width, viewport.height),
        ]) {
          // Undo the perspective for a point on the map's plane.
          final onMap = PointerEvent.transformPosition(PointerEvent.removePerspectiveTransform(back), corner);
          expect(
            box.inflate(1).contains(onMap),
            isTrue,
            reason: '$viewport tilt $tilt corner $corner -> $onMap in $box',
          );
        }
      }
    }
  });

  test('nothing is placed behind you or past the haze', () {
    final g = at(1);
    expect(g.project(g.pivotInBox + const Offset(0, 900)), isNull);
    expect(g.project(g.pivotInBox - const Offset(0, 5000)), isNull);
  });

  testWidgets('of many signs down the road all are there that can be seen, the nearest in front', (tester) async {
    const you = LatLng(45, -75);
    Future<List<int>> shown(double zoom, double tilt, List<double> kilometres) async {
      final g = at(tilt);
      final camera = MapCamera(
        crs: const Epsg3857(),
        center: you,
        zoom: zoom,
        rotation: 0,
        nonRotatedSize: g.boxSize,
      );
      // You stand on the pivot, which is not the middle of the map.
      final behind = camera.screenOffsetToLatLng(g.pivotInBox);
      final moved = MapCamera(
        crs: const Epsg3857(),
        center: LatLng(you.latitude * 2 - behind.latitude, you.longitude),
        zoom: zoom,
        rotation: 0,
        nonRotatedSize: g.boxSize,
      );
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox.fromSize(
              size: phone,
              child: StandingSigns(
                camera: moved,
                geometry: g,
                signs: [
                  for (final (i, km) in kilometres.indexed)
                    StandingSign(
                      at: LatLng(you.latitude + km / 111.2, you.longitude),
                      size: const Size(36, 60),
                      yields: true,
                      child: SizedBox.expand(key: ValueKey(i)),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      return [
        for (final box in tester.widgetList<SizedBox>(find.byType(SizedBox)))
          if (box.key case ValueKey<int>(:final value)) value,
      ];
    }

    // Looking at five kilometres of road: the last ones too, drawn from far to near.
    expect(await shown(13, 0, [0.5, 1.8, 3.2, 4.6]), [3, 2, 1, 0]);
    // Two on one spot are one, and it is the nearer.
    expect(await shown(13, 0, [0.5, 0.55, 3.2]), [2, 0]);
    // Close by, the far ones are out of sight.
    expect(await shown(17, 0, [0.1, 3.2]), [0]);
    expect(await shown(14, 1, [0.2, 2.4]), [1, 0]);
  });

  testWidgets('a tap on the tilted map lands on what is drawn there', (tester) async {
    tester.view.physicalSize = phone;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final g = at(1);
    Offset? hit;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: TiltedMap(
          geometry: g,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => hit = d.localPosition,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    final target = g.pivotInBox + const Offset(90, -300);
    await tester.tapAt(g.project(target)!.at);
    expect((hit! - target).distance, lessThan(0.5));
  });
}

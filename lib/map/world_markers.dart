import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';

/// How far to move something along the map, in pixels, to have it on every
/// copy of the world that can be seen.
///
/// Zoomed out on a wide window, the same world shows two or three times side
/// by side. [left] and [right] are the edges of the thing in its own world,
/// measured from the left edge of the view, [view] is how wide that is and
/// [world] how wide one world is. A map that doesn't repeat has a [world] of 0.
Iterable<({int copy, double shift})> worldCopies({
  required double left,
  required double right,
  required double view,
  required double world,
}) sync* {
  if (world <= 0) {
    if (right >= 0 && left <= view) yield (copy: 0, shift: 0);
    return;
  }
  for (var copy = (-right / world).ceil(); left + copy * world <= view; copy++) {
    yield (copy: copy, shift: copy * world);
  }
}

/// A [MarkerLayer] for markers that have a key.
///
/// The library's own layer gives a marker's key to each copy of it when the
/// world shows more than once. Flutter then has several children under one
/// key, loses track of one, and leaves it standing on the screen while the
/// map moves away under it. Here every copy has a key of its own, so a marker
/// still keeps its state (and doesn't play its entrance again) as others come
/// and go.
class WorldMarkerLayer extends StatefulWidget {
  const WorldMarkerLayer({super.key, required this.markers});

  final List<Marker> markers;

  @override
  State<WorldMarkerLayer> createState() => _WorldMarkerLayerState();
}

class _WorldMarkerLayerState extends State<WorldMarkerLayer> {
  /// Where each marker is before zoom comes into it. Only this part is
  /// expensive, and it stays the same while the map is dragged.
  List<Offset>? _projected;
  Crs? _crs;

  @override
  void didUpdateWidget(WorldMarkerLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _projected = null;
  }

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final crs = camera.crs;
    if (_crs != crs) _projected = null;
    _crs = crs;
    final projected = _projected ??= [for (final m in widget.markers) crs.projection.project(m.point)];
    final scale = crs.scale(camera.zoom);
    final world = camera.getWorldWidthAtZoom();
    // The view grows when the map is turned, so measure from its bounds.
    final view = camera.pixelBounds;
    final fromOrigin = view.topLeft - camera.pixelOrigin;

    return MobileLayerTransformer(
      child: Stack(
        children: [
          for (final (i, marker) in widget.markers.indexed)
            ...() sync* {
              final (x, y) = crs.transform(projected[i].dx, projected[i].dy, scale);
              final alignment = marker.alignment ?? Alignment.center;
              // An alignment of topCenter puts the whole marker above its point.
              final left = x - view.left - marker.width * (1 - alignment.x) / 2;
              final top = y - view.top - marker.height * (1 - alignment.y) / 2;
              if (top > view.height || top + marker.height < 0) return;
              for (final (:copy, :shift) in worldCopies(
                left: left,
                right: left + marker.width,
                view: view.width,
                world: world,
              )) {
                yield Positioned(
                  key: marker.key == null ? null : ValueKey((marker.key, copy)),
                  left: left + shift + fromOrigin.dx,
                  top: top + fromOrigin.dy,
                  width: marker.width,
                  height: marker.height,
                  child: marker.child,
                );
              }
            }(),
        ],
      ),
    );
  }
}

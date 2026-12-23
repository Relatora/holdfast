import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/map/basemap_layer.dart';

/// A picture that is only equal to itself, like the tile package's.
class _TilePicture extends ImageProvider<_TilePicture> {
  _TilePicture(this.image);

  final ui.Image image;

  @override
  Future<_TilePicture> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_TilePicture key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(SynchronousFuture(ImageInfo(image: image)));
}

void main() {
  final cache = TestWidgetsFlutterBinding.ensureInitialized().imageCache;

  /// Shows a picture, takes it off the screen, and tells whether it was freed.
  Future<bool> freedAfterShowing(WidgetTester tester) async {
    final image = (await tester.runAsync(() => createTestImage(width: 16, height: 16, cache: false)))!;
    // A second handle: the first is gone for good once it is disposed.
    final watched = image.clone();
    final stream = _TilePicture(image).resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener((shown, _) => shown.dispose());
    stream.addListener(listener);
    expect(watched.debugGetOpenHandleStackTraces(), hasLength(greaterThan(1)), reason: 'it is on the screen');
    stream.removeListener(listener);
    // Flutter lets go of pictures after the next frame.
    tester.binding.scheduleFrame();
    await tester.pump();
    final freed = watched.debugGetOpenHandleStackTraces()!.length == 1;
    watched.dispose();
    return freed;
  }

  testWidgets('a tile that left the map does not stay in memory', (tester) async {
    addTearDown(() => cache.maximumSizeBytes = 100 << 20);
    freeTilesOffTheMap();
    expect(await freedAfterShowing(tester), isTrue);
    expect(cache.currentSizeBytes, 0);
  });

  testWidgets('without that, it does', (tester) async {
    addTearDown(cache.clear);
    expect(await freedAfterShowing(tester), isFalse);
  });
}

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _wanted = bool.fromEnvironment('PHOTOS');

/// Saves what is on the screen as build/photo-[name].png, to be looked at by a
/// person. Only when asked to: `flutter test --dart-define=PHOTOS=true ...`.
Future<void> photo(WidgetTester tester, String name) async {
  if (!_wanted) return;
  final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
  await tester.runAsync(() async {
    final image = await layer.toImage(Offset.zero & tester.view.physicalSize);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('build/photo-$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// The app's own letters and signs: those of the tests are boxes, twice as wide.
Future<void> ownLetters(WidgetTester tester) => tester.runAsync(() async {
  final flutter = Platform.environment['FLUTTER_ROOT'];
  for (final (family, path) in [
    ('Barlow', 'assets/fonts/Barlow-Medium.ttf'),
    ('Barlow Condensed', 'assets/fonts/BarlowCondensed-Bold.ttf'),
    ('MaterialIcons', '$flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'),
  ]) {
    final file = File(path);
    if (!file.existsSync()) continue;
    await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())))).load();
  }
});

/// Draws the command centre, to look at.
///
///     flutter test tool/render_centre_test.dart --dart-define=WORLD=world.json
///
/// Writes build/centre-*.png: each look, a small window, the patrol, the
/// search and the map behind it. WORLD is a saved answer of /v1/world.
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

import '../test/centre/centre_harness.dart';

const _world = String.fromEnvironment('WORLD');

void main() {
  Future<void> shoot(WidgetTester tester, String name) async {
    final layer = tester.binding.rootElement!.renderObject!.debugLayer! as OffsetLayer;
    await tester.runAsync(() async {
      final image = await layer.toImage(Offset.zero & tester.view.physicalSize);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('build/centre-$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  void draw(String name, Size size, ThemeData Function() theme, {Future<void> Function(WidgetTester)? then}) =>
      testWidgets(name, (tester) async {
        debugDisableShadows = false;
        await showCentre(
          tester,
          size: size,
          theme: theme(),
          world: _world.isEmpty ? null : File(_world).readAsStringSync(),
        );
        // The outline is read from a file.
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
        await settle(tester, 30);
        await then?.call(tester);
        await shoot(tester, name);
        await putAway(tester);
        debugDisableShadows = true;
      });

  draw('dusk', const Size(1920, 1080), AppTheme.dark, then: (tester) async {
    await tester.tap(find.text('Take me there'));
    await settle(tester, 40);
  });
  draw('day', const Size(1440, 900), AppTheme.light);
  draw('night', const Size(1440, 900), AppTheme.nightVision);
  draw('small', const Size(1100, 640), AppTheme.dark);
  draw('patrol', const Size(1440, 900), AppTheme.dark, then: (tester) async {
    await tester.tap(find.text('Patrol'));
    await settle(tester, 40);
  });
  draw('search', const Size(1440, 900), AppTheme.dark, then: (tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await settle(tester);
    await tester.enterText(find.byType(TextField).last, 'earth');
    await settle(tester);
  });
  // Needs a WORLD with an outage in it.
  if (_world.isNotEmpty && File(_world).readAsStringSync().contains('"outage", ')) {
    for (final (name, theme) in [('outage', AppTheme.dark), ('outage-day', AppTheme.light), ('outage-night', AppTheme.nightVision)]) {
      draw(name, const Size(1440, 900), theme, then: (tester) async {
        await tester.scrollUntilVisible(find.text('Internet outage in Syria').first, 200, scrollable: find.byType(Scrollable).last);
        await tester.tap(find.text('Internet outage in Syria').first, warnIfMissed: false);
        await settle(tester, 40);
      });
    }
  }
  draw('map', const Size(1440, 900), AppTheme.dark, then: (tester) async {
    await tester.tap(find.text('My area'));
    await settle(tester);
  });
}

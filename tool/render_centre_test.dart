/// Draws the command centre, to look at.
///
///     flutter test tool/render_centre_test.dart --dart-define=WORLD=world.json --dart-define=ICE=ice.png
///
/// Writes build/centre-*.png: each look, a small window, the patrol, the
/// search, the poles, a phone and the map behind it. WORLD is a saved answer
/// of /v1/world, ICE the file of its layer of sea ice.
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/world_event.dart';
import 'package:holdfast/centre/world_model.dart';
import 'package:holdfast/centre/world_view.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../test/centre/centre_harness.dart';

const _world = String.fromEnvironment('WORLD'), _ice = String.fromEnvironment('ICE');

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

  void draw(
    String name,
    Size size,
    ThemeData Function() theme, {
    Future<void> Function(WidgetTester)? then,
    bool phone = false,
    double letters = 1,
  }) =>
      testWidgets(name, (tester) async {
        debugDisableShadows = false;
        await showCentre(
          tester,
          size: size,
          theme: theme(),
          home: phone,
          platform: phone ? TargetPlatform.android : TargetPlatform.windows,
          textScale: letters,
          layer: _ice.isEmpty ? null : File(_ice).readAsBytesSync(),
          world: _world.isEmpty ? null : File(_world).readAsStringSync(),
        );
        if (phone) await tester.tap(find.byTooltip('The world'));
        await settle(tester, 4);
        // The outline is read from a file, and the ice is a picture.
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
  // The poles need the ICE, and a WORLD with icebergs.
  if (_ice.isNotEmpty) {
    Future<void> berg(WidgetTester tester) async {
      final events = tester.element(find.byType(WorldView)).read<WorldModel>().events;
      tester.state<WorldViewState>(find.byType(WorldView)).choose(events.firstWhere((e) => e.kind == WorldKind.iceberg));
      await settle(tester, 40);
    }

    draw('poles', const Size(1280, 760), AppTheme.dark, then: (tester) async {
      await berg(tester);
      await tester.tap(find.text('Layers'));
      await settle(tester);
    });
    for (final (name, size, theme, letters) in [
      ('dusk', const Size(400, 860), AppTheme.dark, 1.0),
      ('small', const Size(360, 640), AppTheme.light, 1.3),
      ('night', const Size(400, 860), AppTheme.nightVision, 1.0),
    ]) {
      draw('poles-phone-$name', size, theme, phone: true, letters: letters, then: berg);
    }
    draw('poles-phone-layers', const Size(360, 640), AppTheme.dark, phone: true, letters: 1.3, then: (tester) async {
      await tester.ensureVisible(find.byTooltip('What the globe shows'));
      await settle(tester, 4);
      await tester.tap(find.byTooltip('What the globe shows'));
      await settle(tester);
    });
  }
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

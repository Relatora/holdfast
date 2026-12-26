/// Draws the kinds of world events as small white pictures for the Android
/// home screen widget, which can't use the app's icon font, and the places of
/// Nearest help on the discs they have on the map.
///
///     flutter test tool/render_widget_icons_test.dart
///
/// Writes android/app/src/main/res/drawable-nodpi/world_*.png and near_*.png. Run it again
/// when a kind is added or gets another icon (lib/centre/world_event.dart).
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/centre/world_event.dart';
import 'package:holdfast/links/world_widget.dart' show helpKinds;
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('widget icons', (tester) async {
    await tester.runAsync(() async {
      final font = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await font.load();
      for (final kind in WorldKind.values) {
        // Reports by people never go on a home screen.
        if (kind == WorldKind.people) continue;
        final recorder = ui.PictureRecorder();
        TextPainter(
            text: TextSpan(
              text: String.fromCharCode(kind.icon.codePoint),
              style: const TextStyle(fontFamily: 'MaterialIcons', fontSize: 72, height: 1, color: Color(0xFFFFFFFF)),
            ),
            textDirection: TextDirection.ltr,
          )
          ..layout()
          ..paint(Canvas(recorder), Offset.zero);
        final image = await recorder.endRecording().toImage(72, 72);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('android/app/src/main/res/drawable-nodpi/world_${kind.name}.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      }
      for (final kind in helpKinds) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        const middle = Offset(64, 64);
        canvas
          ..drawCircle(middle, 63, Paint()..color = Colors.white)
          ..drawCircle(middle, 57, Paint()..color = kind.color);
        final icon = TextPainter(
          text: TextSpan(
            text: String.fromCharCode(kind.icon.codePoint),
            style: const TextStyle(fontFamily: 'MaterialIcons', fontSize: 72, height: 1, color: Color(0xFFFFFFFF)),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        icon.paint(canvas, middle - icon.size.center(Offset.zero));
        final image = await recorder.endRecording().toImage(128, 128);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('android/app/src/main/res/drawable-nodpi/near_${kind.id}.png').writeAsBytesSync(png!.buffer.asUint8List());
      }
    });
  });
}

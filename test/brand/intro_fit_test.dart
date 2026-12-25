/// On its own, as it needs the app's real letters: those that tests stand in
/// are twice as wide.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/brand/intro_overlay.dart';
import 'package:material_ui/material_ui.dart';

import '../photo.dart';

void main() {
  for (final (name, size, letters) in const [
    ('a small phone with large letters', Size(360, 640), 1.3),
    ('a phone on its side', Size(860, 400), 1.0),
    ('a phone on its side with large letters', Size(860, 400), 1.3),
  ]) {
    testWidgets('all of the words are in sight on $name', (tester) async {
      await ownLetters(tester);
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = letters;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'Barlow'),
          builder: (context, child) =>
              IntroOverlay(enabled: true, animate: false, offerTour: true, onDontShowAgain: (_) {}, child: child!),
          home: const Scaffold(),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(find.text(IntroText.report)).bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(CheckboxListTile)).top),
        reason: 'that people can report is not below the edge',
      );
    });
  }
}

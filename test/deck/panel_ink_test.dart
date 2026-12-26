import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/deck/answer_deck.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/theme/holdfast_colors.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Text on a panel has the ink that goes with the panel's colour. That is
/// dark on a light field, also while the rest of the app is dark.
void main() {
  for (final (name, theme) in [
    ('light', AppTheme.light()),
    ('dark', AppTheme.dark()),
    ('night vision', AppTheme.nightVision()),
  ]) {
    testWidgets('plain text can be read on every panel, $name', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = await AppSettings.load();
      for (final state in OutlookState.values) {
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: settings,
            child: MaterialApp(
              theme: theme,
              home: Align(
                alignment: Alignment.bottomCenter,
                child: AnswerDeck(state: state, children: const [Text('Nothing here')]),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final text = find.text('Nothing here');
        final colors = HoldfastColors.of(tester.element(text));
        final ink = tester.renderObject<RenderParagraph>(text).text.style!.color!;
        expect(ink, colors.onField, reason: state.name);
        // Night vision is dim on purpose.
        if (name == 'night vision') continue;
        double light(Color c) => c.computeLuminance() + 0.05;
        final (a, b) = (light(ink), light(colors.field(state)));
        expect(a > b ? a / b : b / a, greaterThan(4.5), reason: '${state.name}: too little contrast');
      }
    });
  }
}

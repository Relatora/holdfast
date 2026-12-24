import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/coach/coach_target.dart';
import 'package:holdfast/borders/border_note.dart';
import 'package:holdfast/deck/answer_deck.dart';
import 'package:holdfast/outlook/outlook.dart';
import 'package:holdfast/settings/app_settings.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late AppSettings settings;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await AppSettings.load();
  });

  Future<bool?> show(
    WidgetTester tester, {
    required bool asking,
    bool crossing = false,
    String? what,
    int across = 1,
    required String press,
  }) async {
    bool? chose;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: settings,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: AnswerDeck(
              state: OutlookState.soon,
              children: [
                BorderNote(across: across, crossing: crossing, asking: asking, what: what, onChoose: (v) => chose = v),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text(press));
    return chose;
  }

  testWidgets('asks until it is settled, naming what is over there', (tester) async {
    expect(await show(tester, asking: true, what: 'drinking water', press: 'I can cross'), isTrue);
    expect(find.text('The nearest drinking water is across the border. Can you cross?'), findsOneWidget);
    expect(await show(tester, asking: true, across: 3, press: 'Stay on this side'), isFalse);
    expect(find.textContaining('3 closer places are'), findsOneWidget);
  });

  testWidgets('a drill can point at the way across, whichever way it is offered', (tester) async {
    await show(tester, asking: true, press: 'I can cross');
    expect(findCoachSpot('border.cross')?.rect, tester.getRect(find.widgetWithText(DeckButton, 'I can cross')));
    await show(tester, asking: false, press: 'Show');
    expect(findCoachSpot('border.cross'), isNotNull);
    await show(tester, asking: false, crossing: true, press: 'This side only');
    expect(findCoachSpot('border.cross'), isNull);
  });

  testWidgets('either answer can be turned round from the card', (tester) async {
    expect(await show(tester, asking: false, press: 'Show'), isTrue);
    expect(await show(tester, asking: false, crossing: true, press: 'This side only'), isFalse);
  });
}

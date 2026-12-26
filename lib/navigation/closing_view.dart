import 'package:flutter/widgets.dart';

import '../deck/answer_deck.dart';
import '../outlook/outlook.dart' show OutlookState;
import '../outlook/outlook_text.dart' show Statement;
import 'closing.dart';
import 'drive_view.dart' show formatClock;

/// What the panel says while it asks whether to go to a closed place.
Statement closingStatement(BuildContext context, ClosingQuestion question) => Statement(
  question.closed.title,
  question.closed.detail(now: DateTime.now(), clock: (t) => formatClock(context, t)),
  OutlookState.soon,
);

/// The answers. The one that fills up is given by itself.
class ClosingAnswers extends StatelessWidget {
  const ClosingAnswers({super.key, required this.watch, required this.question});
  final ClosingWatch watch;
  final ClosingQuestion question;

  @override
  Widget build(BuildContext context) => DeckActions([
    DeckButton(
      label: question.underWay ? 'End trip' : 'Cancel',
      tooltip: question.underWay ? 'End the trip' : 'Don\'t set off',
      onPressed: watch.decline,
    ),
    DeckButton(
      key: ValueKey(question),
      label: 'Continue',
      tooltip: 'Go there all the same',
      main: true,
      countdown: (total: ClosingQuestion.thinkingTime, left: question.left),
      onPressed: watch.accept,
    ),
  ]);
}

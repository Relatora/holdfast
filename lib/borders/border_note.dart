import 'package:material_ui/material_ui.dart';

import '../deck/answer_deck.dart';
import '../coach/coach_target.dart';
import '../theme/holdfast_colors.dart';

/// What to do about borders, kept in Settings. Every card that a border
/// matters to can go against it, for that once.
enum BorderChoice {
  ask('Ask me', 'Shows this side, and asks when something closer is across.'),
  stay('Stay on this side', 'Leaves out what is across the border, and keeps routes on this side.'),
  cross('Cross when it is closer', 'Treats both sides alike.');

  const BorderChoice(this.label, this.description);
  final String label, description;

  static BorderChoice parse(String? name) => values.asNameMap()[name] ?? ask;
}

/// The line on a card about places across a border: a question while nobody
/// has answered it, and after that what was done about it, with the way to
/// have it otherwise.
class BorderNote extends StatelessWidget {
  const BorderNote({
    super.key,
    required this.across,
    required this.crossing,
    required this.asking,
    required this.onChoose,
    this.route = false,
    this.what,
  });

  /// The one kind of place it is about, as in "drinking water".
  final String? what;

  /// It is about where a route goes, not a list.
  final bool route;

  /// How many places it is about.
  final int across;

  /// Both sides are shown.
  final bool crossing;

  /// Not settled yet, here or in Settings.
  final bool asking;
  final ValueChanged<bool> onChoose;

  @override
  Widget build(BuildContext context) {
    final one = across == 1;
    if (!asking) {
      final note = DeckNote(
        icon: Icons.flag_rounded,
        text: crossing && route
            ? 'This is across the border'
            : crossing
            ? '${one ? 'One of these is' : '$across of these are'} across the border'
            : what != null
            ? 'The nearest $what, across the border, is left out'
            : '${one ? 'A closer place' : '$across closer places'} across the border left out',
        action: crossing ? 'This side only' : 'Show',
        onAction: () => onChoose(!crossing),
      );
      return crossing ? note : CoachTarget('border.cross', child: note);
    }
    final on = HoldfastColors.of(context).onField;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.flag_rounded, size: 20, color: on),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${route
                      ? 'Another place, closer in a straight line, is'
                      : what != null
                      ? 'The nearest $what is'
                      : one
                      ? 'A closer place is'
                      : '$across closer places are'} across the border. Can you cross?',
                  style: TextStyle(color: on, fontSize: 16, fontWeight: FontWeight.w600, height: 1.25),
                ),
              ),
            ],
          ),
          DeckActions([
            DeckButton(label: 'Stay on this side', onPressed: () => onChoose(false)),
            DeckButton(label: 'I can cross', coach: 'border.cross', onPressed: () => onChoose(true)),
          ]),
        ],
      ),
    );
  }
}

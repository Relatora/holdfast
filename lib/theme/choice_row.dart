import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// One of a few answers, side by side in one control.
///
/// A [SegmentedButton] gives every answer the same width and breaks a word in
/// two when that is not enough. This one never does: where the longest word
/// doesn't fit it leaves the icons out, and where that isn't enough either
/// the answers become chips, which wrap. The letters stay the size that was
/// asked for.
class ChoiceRow<T> extends StatelessWidget {
  const ChoiceRow({super.key, required this.options, required this.selected, required this.onSelected, this.style});

  /// The answers in order, each with its words and maybe an icon.
  final Map<T, (String, IconData?)> options;
  final T selected;
  final ValueChanged<T> onSelected;

  /// Of the control, not of the chips.
  final ButtonStyle? style;

  /// What an answer takes besides its words: the padding, and with an icon
  /// that and the gap after it. A little more than Material's own.
  static const _plain = 32.0, _withIcon = 58.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final each = box.maxWidth / options.length, word = _longestWord(context);
      if (word + _plain > each) {
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final MapEntry(key: value, value: (label, _)) in options.entries)
              ChoiceChip(label: Text(label), selected: value == selected, onSelected: (_) => onSelected(value)),
          ],
        );
      }
      final icons = word + _withIcon <= each;
      return SegmentedButton<T>(
        // The filled answer says which it is. A tick would take the room of
        // the words.
        showSelectedIcon: false,
        style: style,
        segments: [
          for (final MapEntry(key: value, value: (label, icon)) in options.entries)
            ButtonSegment(value: value, label: Text(label), icon: icon == null || !icons ? null : Icon(icon)),
        ],
        selected: {selected},
        onSelectionChanged: (s) => onSelected(s.first),
      );
    },
  );

  double _longestWord(BuildContext context) {
    final style = Theme.of(context).textTheme.labelLarge, scaler = MediaQuery.textScalerOf(context);
    var longest = 0.0;
    for (final (label, _) in options.values) {
      for (final word in label.split(' ')) {
        final painter = TextPainter(
          text: TextSpan(text: word, style: style),
          textDirection: Directionality.of(context),
          textScaler: scaler,
        )..layout();
        longest = math.max(longest, painter.width);
        painter.dispose();
      }
    }
    return longest;
  }
}

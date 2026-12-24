import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../navigation/drive_view.dart' show formatClock;
import '../outlook/outlook.dart';
import '../outlook/sun.dart';
import 'time_dial.dart';

/// The dial over the next six hours at a place: its rim shows when a hazard
/// arrives there, and its sun sets when the sun does.
class OutlookDial extends StatelessWidget {
  const OutlookDial({
    super.key,
    required this.outlook,
    required this.place,
    required this.value,
    required this.onChanged,
    required this.field,
    this.segments,
    this.label = 'Time to look at',
    this.startLabel,
  });

  final Outlook outlook;
  final LatLng place;
  final double value;
  final ValueChanged<double>? onChanged;
  final Color field;

  /// Overrides the rim, for a panel whose colour turns on something else.
  final List<DialSegment>? segments;

  /// For screen readers.
  final String label;

  /// What the dial starts at, when that isn't now.
  final String? startLabel;

  static final List<(double, String)> hours = [
    (0, 'Now'),
    (dialTurn(const Duration(minutes: 15)), '15 min'),
    (dialTurn(const Duration(hours: 1)), '1 h'),
    (dialTurn(const Duration(hours: 3)), '3 h'),
    (1, '6 h'),
  ];

  /// Amber until the first arrival, red after; clear when nothing comes.
  static List<DialSegment> rimOf(Outlook outlook) {
    final arrives = outlook.first?.arrives;
    if (arrives == null) {
      if (outlook.uncertain != null) return const [DialSegment(0, 1, DialTone.soon)];
      // An earthquake or a pulse is worth a warning for so long, and then it
      // isn't.
      final until = outlook.aftermathUntil;
      if (until == null) return const [DialSegment(0, 1, DialTone.clear)];
      final turn = dialTurn(until.difference(outlook.now));
      return [DialSegment(turn, 1, DialTone.clear), DialSegment(0, turn, DialTone.soon)];
    }
    final turn = arrives.isAfter(outlook.now) ? dialTurn(arrives.difference(outlook.now)) : 0.0;
    // The later stretch first: the earlier one's round end lies on top.
    return [DialSegment(turn, 1, DialTone.now), DialSegment(0, turn, DialTone.soon)];
  }

  @override
  Widget build(BuildContext context) => TimeDial(
    value: value,
    onChanged: onChanged,
    segments: segments ?? rimOf(outlook),
    ticks: startLabel == null ? hours : [(0, startLabel!), ...hours.skip(1)],
    field: field,
    knob: isDark(place, outlook.now.add(dialTime(value))) ? DialKnob.moon : DialKnob.sun,
    label: label,
    valueText: (v) => v < 0.02 ? startLabel ?? 'Now' : formatClock(context, outlook.now.add(dialTime(v))),
  );
}

/// What comes after the blast on "Would you survive?": where the wind takes
/// the fallout, and when it reaches you.
///
/// The cloud is the very one the map draws for a reported detonation
/// (hazards/effects/spread.dart), so practice and the real thing agree. The
/// detonation it is worked out from is only ever in memory: nothing here is
/// a report, and nothing is saved.
library;

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../deck/answer_deck.dart';
import '../hazards/effects/spread.dart';
import '../hazards/hazard.dart';
import '../hazards/hazard_details.dart';
import '../hazards/wind_service.dart';
import '../outlook/outlook.dart';
import '../outlook/outlook_text.dart';
import '../placement/place_deck.dart';

/// When the bomb goes off, as far as the cloud is concerned. Any moment
/// will do: only the time since counts.
final falloutStart = DateTime.utc(2000);

/// How far ahead the cloud is known.
final falloutHours = plumeHours.last.toDouble();

/// The wind when nobody knows the real one: a light one from the west, where
/// it comes from most often in the latitudes most people live in.
const madeUpWind = Wind(fromDegrees: 270, speedKmh: 15);

/// Where the wind on the page is from.
enum WindFrom { forecast, set, madeUp }

/// [bomb] going off at [at] in [wind], for the plume to be worked out from.
Hazard falloutOf(NuclearDetails bomb, LatLng at, Wind wind) => Hazard(
  id: 'what-if',
  type: HazardType.nuclearDetonation,
  severity: HazardSeverity.extreme,
  latitude: at.latitude,
  longitude: at.longitude,
  reportedBy: '',
  reportedAt: falloutStart,
  details: {'nuclear': bomb.toJson(), 'wind': wind.toJson()},
);

/// [hours] as people say it: "50 min", "2 h 05 min".
String hoursInWords(double hours) => formatAhead(Duration(minutes: (hours * 60).round()));

/// The panel's headline: whether the fallout gets to you, [reaches] hours
/// after the blast.
String falloutHeadline(double? reaches) => switch (reaches) {
  null => 'This cloud misses you',
  // The drawing is no finer than this, and neither is what is known.
  < 1 / 6 => 'Fallout reaches you within minutes',
  final hours => 'Fallout reaches you after ${hoursInWords(hours)}',
};

String falloutAdvice(double? reaches) => reaches == null
    ? 'That doesn’t make it safe. The wind turns, and higher up it blows another way, so get inside all the same.'
    : 'Be inside before it comes: a basement, or the middle of a large building. Stay there for the first 24 hours, '
          'unless you are in danger there or officials say it is safe to leave.';

/// The panel while the fallout is played: red once the cloud is over you at
/// the hour that is shown, and amber otherwise. Never the green of "all
/// clear", also when the cloud misses you: one steady wind is too little to
/// promise anybody that.
class FalloutDeck extends StatelessWidget {
  const FalloutDeck({
    super.key,
    required this.time,
    required this.asking,
    required this.reaches,
    required this.wind,
    required this.from,
    required this.onBack,
    required this.onPlay,
    required this.onHours,
    this.onUseWind,
  });

  /// The share of [falloutHours] that is shown, 0 to 1.
  final AnimationController time;

  /// The wind is being asked for: there is nothing to say yet.
  final bool asking;

  /// Hours after the blast that it reaches you; null for not at all.
  final double? reaches;
  final Wind wind;
  final WindFrom from;
  final VoidCallback onBack;

  /// Plays it, or stops it. Null where nothing may move by itself.
  final VoidCallback? onPlay;
  final ValueChanged<double> onHours;

  /// Asks for the real wind; null when that can't be done, or is.
  final VoidCallback? onUseWind;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: time,
    builder: (context, _) {
      final hours = time.value * falloutHours, reaches = this.reaches;
      final over = !asking && reaches != null && hours >= reaches;
      return AnswerDeck(
        state: over ? OutlookState.now : OutlookState.soon,
        share: 0.56,
        folds: true,
        // Not among the lines, which scroll out of sight.
        footer: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 8),
            const Text('An estimate, for practice.', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            DeckActions([DeckButton(label: 'Back to the blast', icon: Icons.arrow_back_rounded, onPressed: onBack)]),
          ],
        ),
        children: [
          DeckSentence(asking ? 'Asking for the wind…' : falloutHeadline(reaches), small: true),
          const SizedBox(height: 4),
          // Under the panel, where its colours are known.
          Builder(
            builder: (context) => Theme(
              data: deckFormTheme(context),
              child: Builder(builder: (context) => _clock(context, hours, over: over)),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            asking ? 'The wind decides where the fallout goes.' : falloutAdvice(reaches),
            style: const TextStyle(fontSize: 17, height: 1.35),
          ),
          const SizedBox(height: 10),
          if (!asking) ..._windLines(),
        ],
      );
    },
  );

  Widget _clock(BuildContext context, double hours, {required bool over}) {
    final said = hours == 0 ? 'the blast' : '${hoursInWords(hours)} after';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (onPlay case final play?)
              IconButton.filled(
                tooltip: time.isAnimating ? 'Stop' : 'Play',
                onPressed: asking ? null : play,
                icon: Icon(
                  time.isAnimating
                      ? Icons.pause_rounded
                      : time.value == 1
                      ? Icons.replay_rounded
                      : Icons.play_arrow_rounded,
                ),
              ),
            Expanded(
              child: Slider(
                value: time.value,
                // Every five minutes, for the arrow keys and a screen reader.
                divisions: (falloutHours * 12).round(),
                semanticFormatterCallback: (v) => hoursInWords(v * falloutHours),
                onChanged: asking ? null : (v) => onHours(v * falloutHours),
              ),
            ),
          ],
        ),
        Text(
          over ? 'Shown: $said. It is coming down on you.' : 'Shown: $said',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }

  List<Widget> _windLines() => [
    Text(
      '${switch (from) {
        WindFrom.forecast => 'The wind there now',
        WindFrom.set => 'The wind you set',
        WindFrom.madeUp => 'A made-up wind',
      }}: ${wind.summary}. Turn the ring on the map to try another.',
      style: const TextStyle(fontSize: 16, height: 1.3),
    ),
    if (onUseWind case final use?)
      Builder(
        builder: (context) => Theme(
          data: deckFormTheme(context),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: use,
              icon: const Icon(Icons.air_rounded),
              label: const Text('Use the wind there now'),
            ),
          ),
        ),
      ),
    const SizedBox(height: 8),
    Text(
      'It takes one steady wind near the ground. Real fallout falls from high up, where the wind is stronger and can '
      'blow another way. It weakens fast: after 7 hours about a tenth is left of what there was after '
      'one (Glasstone & Dolan, 1977). What to do is from ready.gov.'
      '${from == WindFrom.forecast ? ' ${WindService.attribution}.' : ''}',
      style: const TextStyle(fontSize: 13.5, height: 1.3),
    ),
  ];
}

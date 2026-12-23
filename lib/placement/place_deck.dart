import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../deck/answer_deck.dart';
import '../deck/outlook_dial.dart';
import '../deck/time_dial.dart';
import '../hazards/hazard.dart';
import '../hazards/report_draft.dart';
import '../hazards/report_form.dart';
import '../map/hazard_marker.dart';
import '../navigation/drive_view.dart' show formatClock;
import '../outlook/outlook.dart';
import '../pois/poi.dart';
import '../theme/holdfast_colors.dart';
import 'place_answer.dart';
import 'place_flow.dart';

/// Where you are in placing an incident.
enum PlaceStep {
  /// Moving the map under the pin and turning the wind.
  pin,

  /// Filling in the rest of the report, with the pin still in view.
  details,

  /// Done: it's on the map.
  reported,
}

/// The panel while an incident is placed. It says who the cloud reaches as
/// you move the pin, turn the wind and drag the dial, and holds the rest of
/// the report one tap away.
class PlaceDeck extends StatefulWidget {
  const PlaceDeck({
    super.key,
    required this.draft,
    required this.step,
    required this.now,
    required this.dial,
    required this.onDial,
    required this.places,
    required this.onStep,
    required this.onReport,
    required this.onAnother,
    required this.onDone,
    required this.onCancel,
    required this.onAddReading,
    this.me,
    this.fetchingWind = false,
    this.practice = false,
  });

  final ReportDraft draft;
  final PlaceStep step;
  final DateTime now;
  final double dial;
  final ValueChanged<double> onDial;
  final List<Poi> places;

  /// Where you are, when the device knows.
  final LatLng? me;

  final ValueChanged<PlaceStep> onStep;
  final VoidCallback onReport, onAnother, onDone, onAddReading;

  /// Puts the pin away with nothing reported.
  final VoidCallback onCancel;
  final bool fetchingWind;

  /// In a drill: the report goes nowhere.
  final bool practice;

  @override
  State<PlaceDeck> createState() => _PlaceDeckState();
}

class _PlaceDeckState extends State<PlaceDeck> {
  /// The kinds are folded away once one is chosen, to leave the map room.
  bool _choosing = false;

  ReportDraft get draft => widget.draft;

  void _choose(HazardType type) {
    setState(() => _choosing = false);
    // Out at sea, where the pin is wanted, is where it starts.
    if (type == HazardType.tsunami) draft.tsunamiOrigin = true;
    draft.chooseType(type);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: draft,
    builder: (context, _) => switch (widget.step) {
      PlaceStep.pin => _pin(context),
      PlaceStep.details => _details(context),
      PlaceStep.reported => _reported(),
    },
  );

  /// First in the row on every step, so it is always in the same place.
  DeckButton get _cancel => DeckButton(label: 'Cancel', onPressed: widget.onCancel);

  DeckButton get _report => DeckButton(
    label: 'Report it here',
    main: true,
    onPressed: draft.ready && !draft.sending ? widget.onReport : null,
  );

  Widget _kinds(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 4.0;
      final width = (box.maxWidth - gap * 4) / 5;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final choice in incidentChoices)
            Tooltip(
              message: choice.hint,
              child: DeckChoice(
                icon: choice.type.icon,
                label: choice.short,
                width: width,
                selected: draft.type == choice.type,
                onTap: () => _choose(choice.type),
              ),
            ),
          Tooltip(
            message: 'Every kind of hazard',
            child: DeckChoice(
              icon: Icons.more_horiz_rounded,
              label: 'Other',
              width: width,
              selected: draft.type != null && incidentChoices.every((c) => c.type != draft.type),
              onTap: () => widget.onStep(PlaceStep.details),
            ),
          ),
        ],
      );
    },
  );

  Widget _pin(BuildContext context) {
    // A planned release starts then, and the dial counts from there.
    final planned = draft.type?.spreadsWithWind == true ? draft.startsAt : null;
    final start = planned != null && planned.isAfter(widget.now) ? planned : widget.now;
    final hazard = draft.preview(start);
    if (hazard == null) {
      return AnswerDeck(
        state: OutlookState.soon,
        footer: DeckActions([_cancel]),
        children: [
          const DeckSentence(
            'What happened here?',
            detail: 'Move the map to put the pin on it, then pick what it is.',
            small: true,
          ),
          const SizedBox(height: 12),
          _kinds(context),
        ],
      );
    }

    final at = start.add(dialTime(widget.dial));
    final me = widget.me;
    final says = describePlacing(
      hazard,
      at: at,
      start: start,
      places: widget.places,
      me: me,
      clock: (t) => formatClock(context, t),
    );
    // What the rim warns of is it reaching you.
    final outlook = outlookFor(me ?? draft.at, [hazard], now: start);
    return AnswerDeck(
      state: says.state,
      dial: (field) => OutlookDial(
        outlook: outlook,
        place: draft.at,
        value: widget.dial,
        onChanged: widget.onDial,
        field: field,
        startLabel: start == widget.now ? null : formatClock(context, start),
        segments: me == null ? const [DialSegment(0, 1, DialTone.soon)] : null,
      ),
      footer: DeckActions([
        _cancel,
        DeckButton(label: 'Details', onPressed: () => widget.onStep(PlaceStep.details)),
        _report,
      ]),
      children: [
        if (_choosing)
          Padding(padding: const EdgeInsets.only(bottom: 10), child: _kinds(context))
        else
          DeckNote(
            icon: hazard.type.icon,
            text: hazard.type.label,
            action: 'Change',
            onAction: () => setState(() => _choosing = true),
          ),
        DeckSentence(
          says.headline,
          detail: widget.fetchingWind && !draft.withWind ? 'Getting the wind at the pin…' : says.detail,
          small: true,
        ),
      ],
    );
  }

  /// The whole report form, on the panel. The kind can be changed here too:
  /// the list on the panel holds only the incidents people place most.
  Widget _details(BuildContext context) {
    final listed = incidentChoices.any((c) => c.type == draft.type);
    return AnswerDeck(
      state: OutlookState.soon,
      share: 0.6,
      footer: DeckActions([
        _cancel,
        DeckButton(label: 'Back', onPressed: () => widget.onStep(PlaceStep.pin)),
        _report,
      ]),
      children: [
        DeckSentence(
          draft.type == null ? 'What is it?' : 'About the ${draft.type!.label.toLowerCase()}',
          detail:
              'At ${draft.at.latitude.toStringAsFixed(5)}, ${draft.at.longitude.toStringAsFixed(5)}. '
              'Fill in what you know; the rest can stay as it is.',
          small: true,
        ),
        const SizedBox(height: 14),
        Builder(
          builder: (context) => Theme(
            data: deckFormTheme(context),
            child: ReportForm(draft: draft, chooseType: !listed, onAddReading: widget.onAddReading),
          ),
        ),
      ],
    );
  }

  Widget _reported() => AnswerDeck(
    state: OutlookState.clear,
    footer: DeckActions([
      DeckButton(label: 'Place another', icon: Icons.add_location_alt_rounded, onPressed: widget.onAnother),
      DeckButton(label: 'Done', main: true, onPressed: widget.onDone),
    ]),
    children: [
      DeckSentence(
        widget.practice ? 'Practice report added' : 'Reported',
        detail: widget.practice
            ? 'It stays in this training run.'
            : 'On your map now, with an hourglass until people nearby confirm it. Shared when there is a connection.',
      ),
    ],
  );
}

/// The app's form controls in the panel's two colours: ink for lines and
/// what is chosen, the field itself behind them.
ThemeData deckFormTheme(BuildContext context) {
  final base = Theme.of(context);
  final ink = HoldfastColors.of(context).onField;
  final scope = DeckScope.of(context);
  final field = scope.field;
  final tint = Color.alphaBlend(ink.withValues(alpha: 0.14), field);
  final line = ink.withValues(alpha: 0.5);
  final scheme = base.colorScheme.copyWith(
    primary: ink,
    onPrimary: scope.onAction,
    primaryContainer: tint,
    onPrimaryContainer: ink,
    secondary: ink,
    onSecondary: scope.onAction,
    secondaryContainer: ink,
    onSecondaryContainer: scope.onAction,
    surface: field,
    onSurface: ink,
    onSurfaceVariant: ink,
    surfaceContainerLowest: field,
    surfaceContainerLow: tint,
    surfaceContainer: tint,
    surfaceContainerHigh: tint,
    surfaceContainerHighest: tint,
    outline: line,
    outlineVariant: line,
    // Red on amber can't be read; the words under the field say it.
    error: ink,
    onError: scope.onAction,
  );
  WidgetStateProperty<Color> chosen(Color on, Color off) =>
      WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? on : off);
  return base.copyWith(
    colorScheme: scheme,
    textTheme: base.textTheme.apply(bodyColor: ink, displayColor: ink),
    iconTheme: IconThemeData(color: ink),
    dividerTheme: DividerThemeData(color: ink.withValues(alpha: 0.22), thickness: 2),
    chipTheme: ChipThemeData(
      // Opaque: a chip draws its own fill, and a clear one comes out black.
      color: chosen(ink, field),
      checkmarkColor: scope.onAction,
      side: BorderSide(color: line, width: 1.5),
      labelStyle: (base.textTheme.labelLarge ?? const TextStyle()).copyWith(
        color: WidgetStateColor.resolveWith((s) => s.contains(WidgetState.selected) ? scope.onAction : ink),
        fontWeight: FontWeight.w600,
      ),
      iconTheme: IconThemeData(color: ink),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: chosen(ink, Colors.transparent),
        foregroundColor: chosen(scope.onAction, ink),
        iconColor: chosen(scope.onAction, ink),
        side: WidgetStatePropertyAll(BorderSide(color: line, width: 1.5)),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: chosen(scope.onAction, ink),
      trackColor: chosen(ink, Colors.transparent),
      trackOutlineColor: WidgetStatePropertyAll(line),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: ink,
      inactiveTrackColor: ink.withValues(alpha: 0.25),
      thumbColor: ink,
      valueIndicatorColor: ink,
      valueIndicatorTextStyle: base.textTheme.labelLarge?.copyWith(color: scope.onAction),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: ink)),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        side: BorderSide(color: line, width: 1.5),
      ),
    ),
    listTileTheme: ListTileThemeData(textColor: ink, iconColor: ink),
    cardTheme: CardThemeData(color: Colors.transparent, elevation: 0),
    inputDecorationTheme: InputDecorationTheme(
      labelStyle: TextStyle(color: ink),
      helperStyle: TextStyle(color: ink),
      counterStyle: TextStyle(color: ink),
      errorStyle: TextStyle(color: ink, fontWeight: FontWeight.w700),
      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: line, width: 1.5)),
      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: ink, width: 2.5)),
    ),
    textSelectionTheme: TextSelectionThemeData(cursorColor: ink, selectionHandleColor: ink),
  );
}

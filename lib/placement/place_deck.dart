import 'dart:math' as math;

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../deck/answer_deck.dart';
import '../coach/coach_target.dart';
import '../deck/outlook_dial.dart';
import '../deck/time_dial.dart';
import '../hazards/hazard.dart';
import '../hazards/hazard_details.dart';
import '../hazards/report_draft.dart';
import '../hazards/report_form.dart';
import '../map/hazard_marker.dart';
import '../map/scenes/hazard_scene.dart';
import '../navigation/drive_view.dart' show formatClock;
import '../navigation/road_sign_view.dart';
import '../outlook/outlook.dart';
import '../pois/poi.dart';
import '../routing/road_signs.dart';
import '../theme/holdfast_colors.dart';
import '../theme/motion.dart';
import '../signs/added_sign.dart';
import '../theme/night_filter.dart';
import 'place_answer.dart';
import 'place_flow.dart';
import 'report_start.dart';

/// Where you are in a report.
enum PlaceStep {
  /// Saying what it is, on tiles.
  kind,

  /// Everything is known: it goes when the ring has run out.
  sending,

  /// Moving the map under the pin and turning the wind.
  pin,

  /// Filling in the rest of the report, with the pin still in view.
  details,

  /// Done: it's on the map.
  reported,
}

/// The panel while something is reported. It asks what it is, and when it
/// knows where, that is all it asks. With the pin out it says who the cloud
/// reaches as you move it, turn the wind and drag the dial, and holds the
/// rest of the report one tap away.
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
    this.spot = ReportSpot.pin,
    this.accuracy,
    this.quick = false,
    this.onTakeBack,
    this.fetchingWind = false,
    this.practice = false,
    this.driving = false,
    this.order = const [],
    this.waits = false,
    this.reportedBefore = 0,
    this.onArrange,
    this.onSign,
  });

  final ReportDraft draft;
  final PlaceStep step;
  final DateTime now;
  final double dial;
  final ValueChanged<double> onDial;
  final List<Poi> places;

  /// Where you are, when the device knows.
  final LatLng? me;

  /// What the report is about, and how far off that may be.
  final ReportSpot spot;
  final double? accuracy;

  /// The spot is known, so picking what it is sends it.
  final bool quick;

  /// Takes back what was just reported, while it can be.
  final VoidCallback? onTakeBack;

  final ValueChanged<PlaceStep> onStep;
  final VoidCallback onReport, onAnother, onDone, onAddReading;

  /// Puts the pin away with nothing reported.
  final VoidCallback onCancel;
  final bool fetchingWind;

  /// In a drill: the report goes nowhere.
  final bool practice;

  /// Asked on the way somewhere by car or bike: first what drivers run into.
  final bool driving;

  /// There is no connection: what was reported is still only here.
  final bool waits;

  /// How many people reported the same before you.
  final int reportedBefore;

  /// The person's own order of the kinds, by name; empty for the usual one.
  final List<String> order;

  /// Opens the screen to change it. Null where this is no time for that.
  final VoidCallback? onArrange;

  /// Adds a traffic light or a stop sign that the map lacks, at the junction
  /// just passed. Null when not on the road.
  final ValueChanged<RoadSign>? onSign;

  @override
  State<PlaceDeck> createState() => _PlaceDeckState();
}

class _PlaceDeckState extends State<PlaceDeck> {
  List<List<ReportKind>> get _pages => reportPages(driving: widget.driving, order: widget.order);

  /// Which of the [_pages] of tiles is showing: at first the one with what
  /// was picked before.
  late int _page = math.max(0, _pages.indexWhere((page) => page.any((k) => k.type == draft.type)));

  ReportDraft get draft => widget.draft;

  void _choose(HazardType type) {
    // Out at sea, where the pin is wanted, is where it starts.
    if (type == HazardType.tsunami) draft.tsunamiOrigin = true;
    draft.chooseType(type);
    widget.onStep(switch (type) {
      // Nobody can act on "other" without a word about what.
      HazardType.other => PlaceStep.details,
      _ when widget.quick && !needsPin(type) => PlaceStep.sending,
      _ => PlaceStep.pin,
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: draft,
    builder: (context, _) => switch (widget.step) {
      PlaceStep.kind => _kind(context),
      PlaceStep.sending when draft.type != null => _sending(context),
      PlaceStep.sending || PlaceStep.pin when draft.type == null => _kind(context),
      PlaceStep.sending || PlaceStep.pin => _pin(context),
      PlaceStep.details => _details(context),
      PlaceStep.reported => _reported(),
    },
  );

  /// First in the row on every step, so it is always in the same place.
  DeckButton get _cancel => DeckButton(label: 'Cancel', coach: 'place.cancel', onPressed: widget.onCancel);

  DeckButton get _report => DeckButton(
    label: 'Report it here',
    coach: 'place.report',
    main: true,
    onPressed: draft.ready && !draft.sending ? widget.onReport : null,
  );

  Widget _kind(BuildContext context) {
    final theme = Theme.of(context);
    // The first tap says where it will go, before the second sends it.
    final where = switch (widget.spot) {
      ReportSpot.you => 'It goes on the map where you are$_giveOrTake.',
      ReportSpot.road => 'It goes on the map where you pressed Report.',
      ReportSpot.pressed => 'It goes on the map at the spot you pressed.',
      ReportSpot.pin => 'Move the map to put the pin on it, then pick what it is.',
      ReportSpot.preview => 'It goes where the arrow is. This is a preview: you aren\'t there.',
    };
    final deck = AnswerDeck(
      state: OutlookState.soon,
      // Room for all twelve of the others at once, on most phones.
      share: 0.8,
      footer: DeckActions([
        _cancel,
        if (_page > 0) DeckButton(label: 'Back', onPressed: () => setState(() => _page--)),
        if (widget.onArrange case final arrange?)
          DeckButton(
            label: 'Arrange',
            onPressed: () {
              // What is moved to the front is looked for there.
              setState(() => _page = 0);
              arrange();
            },
          ),
      ]),
      children: [
        DeckSentence('What do you see?', detail: where, small: true),
        const SizedBox(height: 12),
        _Tiles(
          kinds: _pages[_page],
          chosen: draft.type,
          onTap: _choose,
          // From the road, what is one tap further is of another order.
          more: widget.driving && _page == 0 && widget.order.isEmpty ? 'Disaster' : 'More',
          onMore: _page == _pages.length - 1 ? null : () => setState(() => _page++),
          onSign: _page == 0 ? widget.onSign : null,
        ),
      ],
    );
    return Theme(
      data: theme.copyWith(
        extensions: [...theme.extensions.values.where((e) => e is! HoldfastColors), HoldfastColors.of(context).forPictures],
      ),
      child: deck,
    );
  }

  /// Worth saying when it could be the next street.
  String get _giveOrTake => switch (widget.accuracy) {
    final a? when a > 30 => ', give or take ${formatDistance(a)}',
    _ => '',
  };

  /// Two taps in, with nothing left to ask. A few seconds to say no, or to
  /// put it right, and it goes.
  Widget _sending(BuildContext context) {
    final type = draft.type!;
    // Someone who is being read the screen can't race a clock.
    final waits = MediaQuery.accessibleNavigationOf(context);
    final where = switch (widget.spot) {
      ReportSpot.road => 'where you pressed Report',
      ReportSpot.pressed => 'at the spot you pressed',
      _ => 'where you are$_giveOrTake',
    };
    return AnswerDeck(
      state: OutlookState.soon,
      footer: DeckActions([
        _cancel,
        DeckButton(label: 'Adjust', onPressed: () => widget.onStep(PlaceStep.pin)),
        DeckButton(label: 'Report now', coach: 'place.now', main: true, onPressed: draft.sending ? null : widget.onReport),
      ]),
      children: [
        Row(
          children: [
            SendingRing(type: type, onDone: waits ? null : widget.onReport),
            const SizedBox(width: 16),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: DeckSentence(
                  type.label,
                  detail:
                      '${waits ? 'Press Report now to report it $where.' : 'Reporting it $where.'}'
                      '${widget.fetchingWind && !draft.withWind ? ' Getting the wind…' : ''}',
                  small: true,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _pin(BuildContext context) {
    // A planned release starts then, and the dial counts from there.
    final planned = draft.type?.spreadsWithWind == true ? draft.startsAt : null;
    final start = planned != null && planned.isAfter(widget.now) ? planned : widget.now;
    final hazard = draft.preview(start)!;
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
        DeckButton(
          // What people look for there.
          label: hazard.type == HazardType.nuclearDetonation ? 'Bomb' : 'Details',
          coach: 'place.details',
          onPressed: () => widget.onStep(PlaceStep.details),
        ),
        _report,
      ]),
      children: [
        DeckNote(
          icon: hazard.type.icon,
          text: switch (hazard.nuclear) {
            final bomb? => '${hazard.type.label}, ${bomb.yieldLabel}',
            null => hazard.type.label,
          },
          action: 'Change',
          onAction: () => widget.onStep(PlaceStep.kind),
        ),
        DeckSentence(
          says.headline,
          detail: widget.fetchingWind && !draft.withWind ? 'Getting the wind at the pin…' : says.detail,
          small: true,
        ),
      ],
    );
  }

  /// The whole report form, on the panel.
  Widget _details(BuildContext context) {
    return AnswerDeck(
      state: OutlookState.soon,
      share: 0.6,
      footer: DeckActions([_cancel, DeckButton(label: 'Back', onPressed: () => widget.onStep(PlaceStep.pin)), _report]),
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
            child: ReportForm(draft: draft, chooseType: draft.type == null, onAddReading: widget.onAddReading),
          ),
        ),
      ],
    );
  }

  Widget _reported() => AnswerDeck(
    state: OutlookState.clear,
    footer: DeckActions([
      if (widget.onTakeBack case final takeBack?)
        DeckButton(label: 'Take it back', onPressed: takeBack)
      else
        DeckButton(label: 'Report another', icon: Icons.add_location_alt_rounded, onPressed: widget.onAnother),
      DeckButton(label: 'Done', main: true, onPressed: widget.onDone),
    ]),
    children: [
      DeckSentence(
        widget.practice ? 'Practice report added' : '${draft.type?.label ?? 'It'} reported',
        detail: widget.practice
            ? 'It stays in this training run.'
            : '${switch (widget.reportedBefore) {
                    0 => 'On your map now, with an hourglass until people nearby confirm it. ',
                    1 => 'Someone else reported it too, so yours counts as confirming it. ',
                    final n => '$n other people reported it too, so yours counts as confirming it. ',
                  }}'
                  '${widget.waits ? 'There is no connection: it waits here, and goes out by itself.' : 'Shared when there is a connection.'}',
      ),
    ],
  );
}

/// The kinds as large tiles, three across: to be hit with a glove on, or in
/// a glance from the road.
class _Tiles extends StatelessWidget {
  const _Tiles({required this.kinds, required this.chosen, required this.onTap, required this.more, this.onMore, this.onSign});

  /// For the two signs after everything else, where the others stay in place.
  final ValueChanged<RoadSign>? onSign;

  final List<ReportKind> kinds;
  final HazardType? chosen;
  final ValueChanged<HazardType> onTap;

  /// The last tile, for what isn't here, and its name.
  final VoidCallback? onMore;
  final String more;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 8.0;
      final width = ((box.maxWidth - gap * 2) / 3).floorToDouble();
      // All as tall as the picture and two lines of words, however large.
      final line = _Tile.words(context).scale(_Tile.size) * _Tile.leading;
      final height = math.max(86.0, 36 + 4 + 12 + 2 * line.ceilToDouble());
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final kind in kinds)
            SizedBox(
              width: width,
              height: height,
              child: Tooltip(
                message: kind.hint,
                child: CoachTarget(
                  'tile.${kind.type.name}',
                  child: _Tile(
                    picture: HazardScene(kind.type, size: 36, night: isNightVision(context)),
                    label: kind.short,
                    selected: kind.type == chosen,
                    onTap: () => onTap(kind.type),
                  ),
                ),
              ),
            ),
          if (onMore case final onMore?)
            SizedBox(
              width: width,
              height: height,
              child: Tooltip(
                message: 'Every other kind of hazard',
                child: CoachTarget(
                  'tile.more',
                  child: _Tile(
                    icon: more == 'More' ? Icons.more_horiz_rounded : Icons.warning_amber_rounded,
                    label: more,
                    selected: false,
                    onTap: onMore,
                  ),
                ),
              ),
            ),
          if (onSign case final onSign?)
            for (final sign in AddedSign.kinds)
              SizedBox(
                width: width,
                height: height,
                child: Tooltip(
                  message: '${sign.label} missing on the map, at the junction you just passed',
                  child: _Tile(
                    picture: SizedBox.square(
                      dimension: 36,
                      child: ExcludeSemantics(child: FittedBox(child: RoadSignMarker(sign))),
                    ),
                    label: sign.label,
                    selected: false,
                    onTap: () => onSign(sign),
                  ),
                ),
              ),
        ],
      );
    },
  );
}

class _Tile extends StatelessWidget {
  const _Tile({this.picture, this.icon, required this.label, required this.selected, required this.onTap});

  /// What it shows: its own picture, or an [icon] in the tile's colour.
  final Widget? picture;
  final IconData? icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  static const size = 16.0, leading = 1.1;

  /// How large its words get, at most: the tiles stay three to a row.
  static TextScaler words(BuildContext context) => MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);

  @override
  Widget build(BuildContext context) {
    final on = HoldfastColors.of(context).onField;
    final ink = selected ? DeckScope.of(context).onAction : on;
    final name = Text(
      label,
      textAlign: TextAlign.center,
      maxLines: 2,
      textScaler: words(context),
      style: TextStyle(color: ink, fontSize: size, height: leading, fontWeight: FontWeight.w600),
    );
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? on : on.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                picture ?? Icon(icon, size: 30, color: ink),
                const SizedBox(height: 4),
                Flexible(
                  // One word can't wrap, so it shrinks to fit instead.
                  child: label.contains(' ') ? name : FittedBox(fit: BoxFit.scaleDown, child: name),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The hazard in a ring that runs out. When it has, [onDone]; without one
/// the ring stays full and waits.
class SendingRing extends StatefulWidget {
  const SendingRing({super.key, required this.type, required this.onDone});

  /// Long enough to read one line and reach for Cancel.
  static const time = Duration(seconds: 5);

  final HazardType type;
  final VoidCallback? onDone;

  @override
  State<SendingRing> createState() => _SendingRingState();
}

class _SendingRingState extends State<SendingRing> with SingleTickerProviderStateMixin {
  // A clock, not decoration: reduced motion must not make it run faster.
  late final _left = AnimationController(
    vsync: this,
    duration: SendingRing.time,
    animationBehavior: AnimationBehavior.preserve,
  );

  @override
  void initState() {
    super.initState();
    _left.addStatusListener((status) {
      if (status.isCompleted) widget.onDone?.call();
    });
    if (widget.onDone != null) _left.forward();
  }

  @override
  void dispose() {
    _left.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ink = HoldfastColors.of(context).onField;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: 72,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: AnimatedBuilder(
                animation: _left,
                builder: (context, _) => CircularProgressIndicator(
                  value: 1 - _left.value,
                  strokeWidth: 6,
                  strokeAlign: CircularProgressIndicator.strokeAlignInside,
                  strokeCap: StrokeCap.round,
                  color: ink,
                  backgroundColor: ink.withValues(alpha: 0.2),
                ),
              ),
            ),
            HazardScene(widget.type, size: 50, moving: Motion.enabled(context), night: isNightVision(context)),
          ],
        ),
      ),
    );
  }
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

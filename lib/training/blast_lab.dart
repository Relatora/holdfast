import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../deck/answer_deck.dart';
import '../deck/deck_fold.dart';
import '../placement/place_deck.dart';
import '../hazards/effects/nuclear_effects.dart';
import '../hazards/effects/spread.dart';
import '../hazards/effects/spread_view.dart';
import '../hazards/effects/survival_odds.dart';
import '../hazards/hazard_details.dart';
import '../hazards/wind_service.dart';
import '../location/locator.dart';
import '../map/basemap_layer.dart';
import '../map/map_files.dart';
import '../net/network_gate.dart';
import '../outlook/outlook.dart';
import '../outlook/outlook_text.dart';
import '../placement/wind_ring.dart';
import '../platform/feel.dart';
import '../platform/pointer.dart';
import '../regions/region_store.dart';
import '../settings/app_settings.dart';
import '../theme/app_theme.dart';
import '../theme/choice_row.dart';
import '../theme/switch_theme.dart';
import '../theme/holdfast_colors.dart';
import '../theme/motion.dart';
import '../theme/night_filter.dart';
import '../pois/poi.dart';
import 'blast_layer.dart';
import 'fallout.dart';

/// Opens the page over everything, so leaving it is back to where you were.
void openBlastLab(BuildContext context, {LatLng? blast, NuclearDetails? bomb}) {
  Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute(
      builder: (_) => BlastLab(blast: blast, bomb: bomb),
    ),
  );
}

/// What a bomb of any size would do to you, from anywhere on the map.
///
/// Only a calculator: nothing on it is a report, and nothing is saved. For
/// the fallout it asks for the wind where the bomb is, if it may.
class BlastLab extends StatefulWidget {
  const BlastLab({super.key, this.blast, this.bomb, this.windAt});

  /// Where it starts out; a few kilometres from you when not given.
  final LatLng? blast;
  final NuclearDetails? bomb;

  /// Looks up the wind somewhere; null for the app's own way.
  final Future<Wind?> Function(LatLng at)? windAt;

  @override
  State<BlastLab> createState() => _BlastLabState();
}

class _BlastLabState extends State<BlastLab> with TickerProviderStateMixin {
  final _map = MapController();
  late NuclearDetails _bomb =
      widget.bomb ?? NuclearDetails(yieldKt: NuclearPreset.hiroshima.yieldKt, preset: NuclearPreset.hiroshima);
  late LatLng _you, _blast;

  /// What a tap on the map moves.
  bool _movesYou = false;
  MapFiles _maps = MapFiles.none;

  /// Both of you are on the map, and the bomb may go off.
  bool _ready = false;
  final _busy = ValueNotifier(false);

  /// The blast is playing out: the rings and the distances are not all
  /// there yet.
  final _working = ValueNotifier(false);
  late final _flight = AnimationController(vsync: this, duration: const Duration(milliseconds: 600));
  VoidCallback? _flying;

  /// The fallout is being played, instead of the odds.
  bool _falling = false;

  /// The bomb as it was before it was put on the ground for that.
  NuclearDetails? _inTheAir;

  /// How far into it, as a share of [falloutHours]: two seconds an hour.
  late final _time = AnimationController(
    vsync: this,
    duration: Duration(seconds: (falloutHours * 2).round()),
  )..addStatusListener((_) => setState(() {}));
  Wind _wind = madeUpWind;
  WindFrom _windFrom = WindFrom.madeUp;

  /// Where a wind that was looked up blows.
  LatLng? _windAt;

  /// The wind is being asked for, and which time that is: an answer to an
  /// earlier question is about another place.
  final _asking = ValueNotifier(false);
  int _asked = 0;

  /// The card folding into its button, and how tall it is when open.
  final _fold = FoldProgress();
  final _deckHeight = ValueNotifier<double>(0);
  bool _wasFolded = false;

  /// The map still shows what [_frame] made it show: nobody has moved it.
  bool _framed = false;

  /// The slider's ends: 10 tons to 100 megatons, by powers of ten.
  static const _least = -2.0, _most = 5.0;

  @override
  void initState() {
    super.initState();
    final regions = context.read<RegionStore>();
    final region = regions.activeRegion;
    final fix = context.read<DeviceLocator?>()?.last?.at;
    final blast = widget.blast;
    _you = fix != null && (blast != null || (region?.contains(fix.latitude, fix.longitude) ?? true))
        ? fix
        : region?.center ?? blast ?? const LatLng(45.42, -75.69);
    // A detonation in another city, or right on the guess: put you near it.
    if (blast != null) {
      final meters = const Distance()(blast, _you);
      if (meters > 60000 || (fix == null && meters < 300)) _you = const Distance().offset(blast, 3000, 135);
    }
    _blast = blast ?? const Distance().offset(_you, 3000, 315);
    _loadMaps(regions);
    _fold.addListener(_onFold);
  }

  /// The map has more room, or less: both of you go to the middle of it. Not
  /// once you have moved the map yourself.
  void _onFold() {
    if (_fold.folded == _wasFolded) return;
    setState(() => _wasFolded = _fold.folded);
    if (_ready && _framed) _frame();
  }

  Future<void> _loadMaps(RegionStore regions) async {
    final maps = await regions.mapFiles();
    if (mounted) setState(() => _maps = maps);
  }

  @override
  void dispose() {
    _flight.dispose();
    _busy.dispose();
    _working.dispose();
    _asking.dispose();
    _time.dispose();
    _fold.dispose();
    _deckHeight.dispose();
    _map.dispose();
    super.dispose();
  }

  double get _meters => const Distance()(_blast, _you);

  void _pick(NuclearDetails bomb, {bool frame = true}) {
    setState(() => _bomb = bomb);
    if (frame) _frame();
  }

  // ---- The fallout --------------------------------------------------------------

  /// A wind that was looked up this near is the wind here: the forecast is
  /// no finer.
  static const _windHolds = 11000.0;

  bool get _mayAsk => context.read<AppSettings>().fetchWind && (context.read<NetworkGate?>()?.online ?? true);

  bool get _windIsHere =>
      _windFrom == WindFrom.forecast && _windAt != null && const Distance()(_windAt!, _blast) < _windHolds;

  /// Only a bomb on the ground throws up fallout that comes down nearby.
  void _openFallout() {
    setState(() {
      _falling = true;
      if (_bomb.burst != BurstType.surface) {
        _inTheAir = _bomb;
        _bomb = NuclearDetails(yieldKt: _bomb.yieldKt, preset: _bomb.preset, burst: BurstType.surface);
      }
    });
    _fallAgain();
  }

  void _closeFallout() {
    _asked++;
    _asking.value = false;
    _time.stop();
    setState(() {
      _falling = false;
      _bomb = _inTheAir ?? _bomb;
      _inTheAir = null;
    });
    _afterLayout(_frame);
  }

  /// From the blast on, in the wind that is set, or else in the one that
  /// blows there. [ask] gives up the one that is set.
  Future<void> _fallAgain({bool ask = false}) async {
    final asked = ++_asked;
    _time
      ..stop()
      ..value = 0;
    if ((ask || _windFrom != WindFrom.set) && !_windIsHere) {
      Wind? found;
      final at = _blast;
      if (_mayAsk) {
        setState(() => _asking.value = true);
        found = await (widget.windAt ?? (at) => windFor(context.read<NetworkGate?>(), at, null))(at);
        if (!mounted || asked != _asked) return;
      }
      setState(() {
        _asking.value = false;
        if (found == null && _windFrom == WindFrom.set) return; // Better the one you set than none.
        _wind = found ?? madeUpWind;
        _windFrom = found == null ? WindFrom.madeUp : WindFrom.forecast;
        _windAt = found == null ? null : at;
      });
    } else {
      _asking.value = false;
    }
    _afterLayout(() {
      if (!_falling || asked != _asked) return;
      _frame();
      _play();
    });
  }

  /// Once the panel has its new height.
  void _afterLayout(VoidCallback then) => WidgetsBinding.instance
    ..addPostFrameCallback((_) {
      if (mounted) then();
    })
    ..scheduleFrame();

  /// All of it at once where nothing may move by itself.
  void _play() {
    if (Motion.enabledNow(context)) {
      _time.forward(from: _time.value == 1 ? 0 : null);
    } else {
      _time.value = 1;
    }
  }

  void _turnWind(double from, double kmh) => setState(() {
    _wind = Wind(fromDegrees: from, speedKmh: kmh);
    _windFrom = WindFrom.set;
  });

  /// Both of you and all of the cloud, or the ring where homes come down.
  LatLngBounds get _view {
    if (_falling) {
      final cloud = plumeAfter(falloutOf(_bomb, _blast, _wind), falloutHours);
      return LatLngBounds.fromPoints([_you, _blast, ...?cloud?.outline]);
    }
    final rings = nuclearEffects(_bomb);
    final reach = rings.firstWhere((r) => r.kind == RingKind.moderateBlast).radiusMeters * 1.25;
    const distance = Distance();
    return LatLngBounds.fromPoints([
      _you,
      for (final bearing in const [0.0, 90.0, 180.0, 270.0]) distance.offset(_blast, math.max(reach, 400), bearing),
    ]);
  }

  /// What the bar at the top takes.
  static const _bar = 76.0;

  /// The part of a map of this size with neither the bar nor the card on it.
  /// A folded card is only a button in the corner.
  Rect _roomOn(Size map, {required bool folded}) {
    final wide = isWideLayout(context);
    final left = wide && !folded ? deckWideWidth + 32 : 0.0;
    final card = folded ? 0.0 : (wide ? 0.0 : _deckHeight.value);
    // A very low window is all card. There it is as if the card weren't
    // there: pulling it down shows the map.
    final bottom = map.height - card - _bar < 60 ? map.height : map.height - card;
    return Rect.fromLTRB(math.min(left, map.width - 100), math.min(_bar, map.height / 2), map.width, bottom);
  }

  /// The same whether the card is open or not, or the cloud would jump.
  double _markerOn(Size map) => BlastLayer.markerHeight(_roomOn(map, folded: false).bottom);

  /// The wind's ring around the bomb, no larger than there is room for.
  RingScale _ringOn(Size map) {
    final room = _roomOn(map, folded: _fold.folded);
    return RingScale.within(math.min(room.width, room.height) * 0.26);
  }

  /// With room for the cloud on the bomb.
  CameraFit get _fit {
    final map = _map.camera.nonRotatedSize, room = _roomOn(map, folded: _fold.folded);
    if (_falling) {
      // The bomb is at the upwind end, with the ring around it: that end
      // needs the room for its handle.
      final ring = _ringOn(map), toward = _wind.towardDegrees * math.pi / 180;
      double pad(double upwind, double most) => math.min(24 + ring.outer * math.max(0, upwind), most * 0.4);
      final right = math.sin(toward), down = -math.cos(toward);
      return CameraFit.bounds(
        bounds: _view,
        padding: EdgeInsets.fromLTRB(
          room.left + pad(right, room.width),
          room.top + pad(down, room.height),
          pad(-right, room.width),
          map.height - room.bottom + pad(-down, room.height),
        ),
        maxZoom: 13,
      );
    }
    final top = math.min(room.bottom * 0.64, room.top + 8 + _markerOn(map) * 0.8);
    return CameraFit.bounds(
      bounds: _view,
      padding: EdgeInsets.fromLTRB(
        room.left + 30,
        top,
        // Folded, a phone has the two round buttons in the lower right.
        _fold.folded && !isWideLayout(context) ? foldedRight + foldedSize + 30 : 30,
        map.height - room.bottom + 24,
      ),
      maxZoom: 15,
    );
  }

  /// Once the map and the card have both been laid out.
  void _start() {
    if (!mounted) return;
    if (_deckHeight.value == 0) {
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => _start())
        ..scheduleFrame();
      return;
    }
    _frame(fly: false);
    setState(() => _ready = true);
  }

  void _frame({bool fly = true}) {
    _framed = true;
    final to = _fit.fit(_map.camera);
    if (_flying case final old?) _flight.removeListener(old);
    if (!fly || !Motion.enabledNow(context)) {
      _map.move(to.center, to.zoom);
      return;
    }
    final from = _map.camera;
    void step() {
      final t = Curves.easeInOutCubic.transform(_flight.value);
      _map.move(
        LatLng(
          from.center.latitude + (to.center.latitude - from.center.latitude) * t,
          from.center.longitude + (to.center.longitude - from.center.longitude) * t,
        ),
        from.zoom + (to.zoom - from.zoom) * t,
      );
    }

    _flying = step;
    _flight
      ..addListener(step)
      ..forward(from: 0);
  }

  void _move(LatLng to) {
    Feel.tick();
    setState(() => _movesYou ? _you = to : _blast = to);
    if (_falling && !_movesYou) _fallAgain();
  }

  @override
  Widget build(BuildContext context) {
    final wide = isWideLayout(context);
    final map = _mapView(context);
    final deck = _falling ? _falloutDeck(context) : _deck(context);
    // Back from the fallout is to the blast, not off the page.
    return PopScope(
      canPop: !_falling,
      onPopInvokedWithResult: (left, _) {
        if (!left) _closeFallout();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Would you survive?')),
        body: LayoutBuilder(
          builder: (context, box) => Stack(
            children: [
              Positioned.fill(child: map),
              Positioned(
                left: 0,
                right: wide ? null : 0,
                bottom: 0,
                child: HeightReporter(
                  height: _deckHeight,
                  child: Padding(
                    padding: wide
                        ? EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.paddingOf(context).bottom)
                        : EdgeInsets.zero,
                    child: ConstrainedBox(
                      // On a phone on its side too, some map shows above it.
                      constraints: BoxConstraints(
                        maxWidth: wide ? deckWideWidth : double.infinity,
                        maxHeight: math.max(120, box.maxHeight - (wide ? 40 : 24)),
                      ),
                      // It only works something out: folded, it stays folded
                      // wherever the bomb goes, and its colour tells.
                      child: DeckFold(progress: _fold, icon: Icons.monitor_heart_rounded, stays: true, child: deck),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _falloutDeck(BuildContext context) {
    final mayAsk = context.watch<AppSettings>().fetchWind && (context.watch<NetworkGate?>()?.online ?? true);
    return FalloutDeck(
      key: const ValueKey('fallout'),
      time: _time,
      asking: _asking.value,
      reaches: plumeReachesAfter(falloutOf(_bomb, _blast, _wind), _you),
      wind: _wind,
      from: _windFrom,
      onBack: _closeFallout,
      onPlay: Motion.enabled(context) ? () => _time.isAnimating ? _time.stop() : _play() : null,
      onHours: (hours) => _time.value = hours / falloutHours,
      onUseWind: mayAsk && !_windIsHere ? () => _fallAgain(ask: true) : null,
    );
  }

  /// The cloud at the hour that is shown, with dotted edges where it is
  /// going, each with how long after the blast that is.
  Widget _cloud(BuildContext context) {
    final fallout = falloutOf(_bomb, _blast, _wind), map = HoldfastColors.of(context).map;
    return NightFilter(
      on: isNightVision(context),
      child: AnimatedBuilder(
        animation: _time,
        builder: (context, _) => Stack(
          children: spreadLayers(
            [fallout],
            map: map,
            now: falloutStart,
            ahead: Duration(seconds: (_time.value * falloutHours * 3600).round()),
            clock: (t) => formatAhead(t.difference(falloutStart)),
            // The first quarter of an hour is under the bomb and you.
            edges: [for (final h in plumeHours) Duration(hours: h)],
          ),
        ),
      ),
    );
  }

  /// Turned by hand, it stays with the bomb while the map moves.
  Widget _ring(HoldfastColors colors) => StreamBuilder(
    stream: _map.mapEventStream,
    builder: (context, _) {
      final scale = _ringOn(_map.camera.nonRotatedSize), box = WindRing.boxFor(scale);
      final at = _map.camera.latLngToScreenOffset(_blast);
      return Stack(
        children: [
          Positioned(
            left: at.dx - box / 2,
            top: at.dy - box / 2,
            child: WindRing(
              wind: _wind,
              scale: scale,
              onTurn: _turnWind,
              ink: colors.map.ink,
              onInk: colors.map.halo,
              halo: colors.map.halo,
            ),
          ),
        ],
      );
    },
  );

  Widget _mapView(BuildContext context) {
    final colors = HoldfastColors.of(context);
    final settings = context.watch<AppSettings>();
    final regions = context.watch<RegionStore>();
    final online = context.watch<NetworkGate?>()?.online ?? true;
    final planet = online && settings.streamWorld ? regions.streamUrl : null;
    final mode = resolveThemeMode(settings.themeMode, MediaQuery.platformBrightnessOf(context));
    return Stack(
      children: [
        FlutterMap(
          mapController: _map,
          options: MapOptions(
            // Fitted once the map knows its size; until then, the right place.
            initialCenter: _you,
            initialZoom: 11,
            onMapReady: () => WidgetsBinding.instance.addPostFrameCallback((_) => _start()),
            onPositionChanged: (_, byHand) {
              if (byHand) _framed = false;
            },
            minZoom: 2,
            maxZoom: BasemapLayer.maxMapZoom,
            backgroundColor: colors.map.land,
            interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
            onTap: (_, at) => _move(at),
          ),
          children: [
            if (!_maps.isEmpty || planet != null) BasemapLayer(local: _maps, remote: planet, mode: mode),
            if (_falling && !_asking.value) _cloud(context),
            LayoutBuilder(
              builder: (context, box) => BlastLayer(
                at: _blast,
                bomb: _bomb,
                ready: _ready,
                moves: Motion.enabled(context),
                busy: _busy,
                working: _working,
                room: _roomOn(box.biggest, folded: _wasFolded),
                marker: _markerOn(box.biggest),
                child: PolylineLayer(
                  polylines: [
                    Polyline(
                      points: [_blast, _you],
                      color: colors.map.ink,
                      strokeWidth: 3,
                      pattern: const StrokePattern.dotted(spacingFactor: 2.4),
                    ),
                  ],
                ),
              ),
            ),
            MarkerLayer(
              markers: [
                // The cloud is drawn; this is what a screen reader finds.
                Marker(
                  point: _blast,
                  width: 48,
                  height: 72,
                  alignment: Alignment.topCenter,
                  child: Semantics(label: 'The bomb', child: const SizedBox.expand()),
                ),
                _pin(_you, Icons.person_rounded, 'You', colors),
              ],
            ),
          ],
        ),
        if (_falling && _ready && !_asking.value) Positioned.fill(child: _ring(colors)),
        Positioned(
          top: 12,
          left: isWideLayout(context) ? deckWideWidth + 44 : 12,
          right: 12,
          child: Column(
            children: [
              _moveBar(context, colors),
              const SizedBox(height: 8),
              // Only while it works: a turning wheel that nobody sees would
              // still have the screen drawn again and again.
              ListenableBuilder(
                listenable: Listenable.merge([_working, _asking]),
                builder: (context, _) => _working.value || _asking.value
                    ? IgnorePointer(child: _Simulating(colors: colors))
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
        // Rides on top of the card, down to its button and up again.
        ValueListenableBuilder(
          valueListenable: _deckHeight,
          builder: (context, tall, child) {
            final wide = isWideLayout(context), safe = MediaQuery.paddingOf(context).bottom;
            final folded = safe + 16 + foldedSize;
            return Positioned(
              right: 16,
              bottom: wide ? safe + 16 : tall + 12,
              child: FoldRide(progress: _fold, drop: wide ? 0 : math.max(0, tall - folded), child: child!),
            );
          },
          child: FloatingActionButton.small(
            heroTag: null,
            tooltip: 'Show both on the map',
            backgroundColor: colors.chrome,
            foregroundColor: colors.onChrome,
            onPressed: _frame,
            child: const Icon(Icons.fit_screen_rounded),
          ),
        ),
      ],
    );
  }

  /// Whether a tap on the map moves the bomb or you. Out of the way while
  /// the first cloud climbs, and back when it has.
  Widget _moveBar(BuildContext context, HoldfastColors colors) => ValueListenableBuilder(
    valueListenable: _busy,
    builder: (context, busy, child) => IgnorePointer(
      ignoring: busy,
      child: AnimatedOpacity(opacity: busy ? 0 : 1, duration: const Duration(milliseconds: 250), child: child),
    ),
    child: Center(
      child: Material(
        color: colors.chrome,
        elevation: 3,
        borderRadius: BorderRadius.circular(26),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            children: [
              Text(isDesktop ? 'Click to move' : 'Tap to move', style: TextStyle(color: colors.onChrome)),
              ChoiceRow(
                style: SegmentedButton.styleFrom(
                  foregroundColor: colors.onChrome,
                  selectedForegroundColor: colors.chrome,
                  selectedBackgroundColor: colors.onChrome,
                  side: BorderSide(color: colors.onChrome.withValues(alpha: 0.5)),
                ),
                options: const {false: ('the bomb', null), true: ('you', null)},
                selected: _movesYou,
                onSelected: (you) => setState(() => _movesYou = you),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Marker _pin(LatLng at, IconData icon, String label, HoldfastColors colors) => Marker(
    point: at,
    width: 44,
    height: 44,
    child: Semantics(
      label: label,
      child: Container(
        decoration: BoxDecoration(
          color: colors.chrome,
          shape: BoxShape.circle,
          border: Border.all(color: colors.onChrome, width: 3),
          boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 6)],
        ),
        child: Icon(icon, color: colors.onChrome, size: 24),
      ),
    ),
  );

  Widget _deck(BuildContext context) {
    final meters = _meters;
    final odds = {for (final s in Shelter.values) s: survivalOdds(_bomb, meters, s)};
    final best = odds[Shelter.basement]!;
    return AnswerDeck(
      state: best < 0.3
          ? OutlookState.now
          : odds[Shelter.outside]! < 0.95
          ? OutlookState.soon
          : OutlookState.clear,
      share: 0.6,
      folds: true,
      children: [
        DeckSentence('You are ${formatDistance(meters)} from it', detail: _whatHappens(meters), small: true),
        const SizedBox(height: 12),
        for (final s in Shelter.values) _OddsRow(shelter: s, odds: odds[s]!),
        const SizedBox(height: 14),
        ..._afterwards(),
        const SizedBox(height: 14),
        // Under the panel, where its colours are known.
        Builder(
          builder: (context) => Theme(
            data: deckFormTheme(context),
            child: Builder(builder: _controls),
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'A rough estimate of who lives through the blast, the heat and the first radiation. The odds leave out fires '
          'and the fallout that comes later. From Glasstone & Dolan (1977) and the US OTA (1979).',
          style: TextStyle(fontSize: 13.5, height: 1.3),
        ),
      ],
    );
  }

  /// The way to the fallout. From the air there is hardly any near by.
  List<Widget> _afterwards() {
    final ground = _bomb.burst == BurstType.surface;
    return [
      if (!ground) ...[
        const Text(
          'In the air the fireball doesn’t touch the ground, so little fallout comes down near by. On the ground it is '
          'another story.',
          style: TextStyle(fontSize: 16, height: 1.3),
        ),
        const SizedBox(height: 8),
      ],
      DeckButton(
        label: ground ? 'Play the fallout' : 'Play the fallout from the ground',
        icon: Icons.air_rounded,
        onPressed: _openFallout,
      ),
    ];
  }

  String _whatHappens(double meters) {
    final rings = nuclearEffects(_bomb).where((r) => r.kind.damagesBuildings && meters <= r.radiusMeters);
    // Past the last ring, when the blast gets there no longer matters.
    if (rings.isEmpty) return 'Little or no damage here.';
    final here = rings.first.buildingEffect;
    if (rings.first.kind == RingKind.fireball) return here;
    final seconds = blastArrives(meters).inSeconds;
    final wait = seconds < 1
        ? 'The blast comes with the flash.'
        : seconds < 60
        ? 'The blast comes about $seconds s after the flash, so get down and cover your head.'
        : 'What is left of the blast comes about ${(seconds / 60).round()} min after the flash.';
    final fallout = _bomb.burst == BurstType.surface
        ? ' Then get deep inside a building: downwind, fallout can arrive in 10 to 30 min.'
        : '';
    return '$here $wait$fallout';
  }

  Widget _controls(BuildContext context) {
    final theme = Theme.of(context);
    final log = math.log(_bomb.yieldKt) / math.ln10;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('The bomb: ${_bomb.yieldLabel} of TNT', style: theme.textTheme.titleMedium),
        Slider(
          value: log.clamp(_least, _most),
          min: _least,
          max: _most,
          label: _bomb.yieldLabel,
          semanticFormatterCallback: (_) => _bomb.yieldLabel,
          onChanged: (v) =>
              _pick(NuclearDetails(yieldKt: _round(math.pow(10, v).toDouble()), burst: _bomb.burst), frame: false),
          onChangeEnd: (_) => _frame(),
        ),
        // Wraps: a mouse can't drag a row sideways.
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final preset in NuclearPreset.values)
              ChoiceChip(
                label: Text('${preset.label}, ${NuclearDetails(yieldKt: preset.yieldKt).yieldLabel}'),
                selected: _bomb.preset == preset,
                onSelected: (_) => _pick(NuclearDetails(yieldKt: preset.yieldKt, preset: preset, burst: _bomb.burst)),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final burst in BurstType.values)
              ChoiceChip(
                label: Text(burst == BurstType.air ? 'In the air: wider blast' : 'On the ground: more fallout'),
                selected: _bomb.burst == burst,
                onSelected: (_) => _pick(NuclearDetails(yieldKt: _bomb.yieldKt, preset: _bomb.preset, burst: burst)),
              ),
          ],
        ),
      ],
    );
  }

  /// Two figures: a slider can't mean more.
  static double _round(double kt) {
    final step = math.pow(10, (math.log(kt) / math.ln10).floor() - 1);
    return (kt / step).round() * step.toDouble();
  }
}

/// Says that the blast is being worked out, where a tap on the map would
/// otherwise look as if nothing had happened. A screen reader hears it as
/// soon as it appears.
class _Simulating extends StatelessWidget {
  const _Simulating({required this.colors});

  final HoldfastColors colors;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Material(
      color: colors.chrome,
      elevation: 3,
      borderRadius: BorderRadius.circular(26),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2.2, color: colors.onChrome)),
            const SizedBox(width: 11),
            Text('Simulating\u2026', style: TextStyle(color: colors.onChrome)),
          ],
        ),
      ),
    ),
  );
}

/// One place to be, and how many of a hundred people there live.
class _OddsRow extends StatelessWidget {
  const _OddsRow({required this.shelter, required this.odds});
  final Shelter shelter;
  final double odds;

  @override
  Widget build(BuildContext context) {
    final on = HoldfastColors.of(context).onField;
    return Semantics(
      label: '${shelter.label}: ${oddsLabel(odds)} live',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // On one line where both fit, on two in large text.
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 10,
              children: [
                Text(shelter.label, style: TextStyle(color: on, fontSize: 16)),
                Text(
                  odds * 100 > 97 ? 'Nearly all live' : '${oddsLabel(odds)} live',
                  style: TextStyle(
                    color: on,
                    fontFamily: AppTheme.displayFamily,
                    fontSize: 21,
                    height: 1.1,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: odds),
                duration: Motion.enabled(context) ? const Duration(milliseconds: 450) : Duration.zero,
                curve: Curves.easeOutCubic,
                builder: (context, value, _) => LinearProgressIndicator(
                  value: value,
                  minHeight: 8,
                  color: on,
                  backgroundColor: on.withValues(alpha: 0.22),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

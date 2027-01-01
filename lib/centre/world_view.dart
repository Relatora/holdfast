/// The world: the globe, with the panels around it and the week under it, or
/// laid out for a phone (pocket_world.dart).
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../brand/intro_overlay.dart';
import '../settings/app_settings.dart';
import '../theme/motion.dart';
import 'centre_look.dart';
import 'centre_panels.dart';
import 'globe/globe.dart';
import 'globe/globe_controller.dart';
import 'globe/globe_look.dart';
import 'globe/globe_painter.dart';
import 'home_link.dart';
import 'pocket_world.dart';
import 'sea_currents.dart';
import 'week_line.dart';
import 'world_event.dart';
import 'world_layer.dart';
import 'world_model.dart';

/// What can be switched off on the globe.
const _layers = {
  'night': 'Day and night',
  'borders': 'Borders',
  'names': 'Names',
  'minor': 'Smaller earthquakes',
  'ice': 'Sea ice',
  'currents': 'Ocean currents',
};

/// On a phone: the way back to the map, and on which side it has its tools.
typedef PocketWay = ({VoidCallback onBack, bool toolsLeft});

class WorldView extends StatefulWidget {
  const WorldView({
    super.key,
    required this.globe,
    required this.link,
    required this.keys,
    required this.onAct,
    required this.onMap,
    this.pocket,
  });

  final GlobeController globe;
  final HomeLink link;

  /// Has the keyboard while the globe is in front.
  final FocusNode keys;
  final ValueChanged<HomeAction> onAct;

  /// Shows a place on the map, this close.
  final void Function(LatLng at, double zoom) onMap;

  /// Null in the command centre.
  final PocketWay? pocket;

  @override
  State<WorldView> createState() => WorldViewState();
}

class WorldViewState extends State<WorldView> with SingleTickerProviderStateMixin {
  late final Ticker _play = createTicker(_onPlay);
  Duration _played = Duration.zero;

  /// When the lists last followed.
  Duration _listed = Duration.zero;

  Timer? _patrol;
  List<WorldEvent> _stops = const [];
  int _stop = 0;

  /// Which of the events the panel speaks of.
  int _lead = 0;

  /// On a phone: the past week is shown in place of the kinds.
  bool _week = false;
  final _menu = MenuController();

  /// Closes the menu over it, if one is open.
  bool closeMenu() {
    if (!_menu.isOpen) return false;
    _menu.close();
    return true;
  }

  /// It has turned to where things are going on.
  bool _turned = false;

  WorldModel get _model => context.read<WorldModel>();
  bool get patrolling => _patrol != null;
  bool get playing => _play.isActive;

  /// How long the whole week takes, and each stop of the patrol.
  static const _replay = Duration(seconds: 14), _stay = Duration(seconds: 7);

  @override
  void dispose() {
    _patrol?.cancel();
    _play.dispose();
    super.dispose();
  }

  // ---- The sea -----------------------------------------------------------------

  /// Asks how the sea flows at [at], where that is shown.
  void _askSea(LatLng at, {required bool isLand}) {
    final isShown = _model.feed.currents != null && _model.showsCurrents;
    _model.spot = isLand || patrolling || !isShown ? null : at;
  }

  /// What to say of the place in the sea that was asked about.
  ({String title, String detail})? _sea(WorldModel model) {
    final at = model.spot, currents = model.feed.currents, layer = model.feed.layer(WorldLayer.seaCurrents);
    if (at == null || currents == null || layer == null || !model.showsCurrents) return null;
    return seaStatement(currents, layer.day, at.longitude, at.latitude);
  }

  /// Whether to ask now if the currents should stay: not in the middle of
  /// something else.
  bool get _asksAboutCurrents =>
      _model.asksAboutCurrents && _model.chosen == null && _model.spot == null && !patrolling && !playing && !_week;

  void _keepCurrents(bool on) => context.read<AppSettings>().oceanCurrents = on;

  // ---- Going places ------------------------------------------------------------

  static double _closeness(WorldEvent event) => switch (event.kind) {
    WorldKind.drought || WorldKind.outage || WorldKind.weather => 1.5,
    // The whole ring.
    WorldKind.solar => 1.1,
    // Out at sea, so that some coast is in sight.
    WorldKind.storm || WorldKind.tsunami || WorldKind.iceberg => 1.7,
    WorldKind.people => 3.4,
    _ => 2.3,
  };

  /// Chooses [event] and flies to it.
  void choose(WorldEvent event) {
    if (!_model.watches(event.kind)) _model.watch(event.kind, true);
    _model.chosen = event;
    widget.globe.flyTo(event.lon, event.lat, zoom: event.isPlace ? math.max(widget.globe.zoom.clamp(1, 4), _closeness(event)) : _closeness(event));
  }

  void _open(WorldEvent event) => widget.onMap(LatLng(event.lat, event.lon), switch (event.hazard) {
    // Its street.
    != null when event.kind == WorldKind.people => 14,
    != null => 10,
    _ => 7,
  });

  void wholeWorld() {
    _model.chosen = null;
    widget.globe.flyTo(widget.globe.lon, 15, zoom: 1);
  }

  void unroll() => setState(() => widget.globe.isFlat = !widget.globe.isFlat);

  /// Out of the innermost thing.
  void stepBack() {
    if (patrolling) return endPatrol();
    if (playing) return playPause();
    if (_model.chosen != null || _model.spot != null) return _model.chosen = null;
    if (!_model.isLive) return _model.at = null;
    wholeWorld();
  }

  // ---- The week ----------------------------------------------------------------

  void playPause() {
    setState(() {
      if (playing) return _pause();
      endPatrol();
      if (_model.isLive) _model.at = _model.from;
      _played = _listed = Duration.zero;
      unawaited(_play.start());
    });
  }

  void _onPlay(Duration elapsed) {
    final model = _model, span = model.now.difference(model.from);
    final to = model.time.add(span * ((elapsed - _played).inMicroseconds / _replay.inMicroseconds));
    _played = elapsed;
    // The sun goes round in every picture. The lists would only flicker, and
    // putting them together that often is too much for a slow computer.
    if (elapsed - _listed < const Duration(milliseconds: 250) && to.isBefore(model.now)) return model.glide(to);
    _listed = elapsed;
    model.at = to;
    if (model.isLive) setState(_play.stop);
  }

  void _pause() {
    _play.stop();
    _model.at = _model.time;
  }

  void _stopPlaying() {
    if (playing) setState(_pause);
  }

  // ---- Patrol ------------------------------------------------------------------

  void patrol() {
    _stopPlaying();
    _model.at = null;
    // Two of a kind at most: a tour of the world, not of one bad week for
    // earthquakes.
    final seen = <WorldKind, int>{};
    _stops = _model.events
        .where((e) => !e.isMinor && e.kind != WorldKind.people && (seen[e.kind] = (seen[e.kind] ?? 0) + 1) <= 2)
        .take(10)
        .toList();
    if (_stops.isEmpty) return;
    _stop = -1;
    _nextStop();
  }

  void _nextStop() {
    _patrol?.cancel();
    setState(() {
      _stop = (_stop + 1) % _stops.length;
      final event = _stops[_stop];
      _model.chosen = event;
      widget.globe.flyTo(event.lon, event.lat, zoom: _closeness(event) + 0.3);
      _patrol = Timer(_stay, _nextStop);
    });
  }

  void endPatrol() {
    if (!patrolling) return;
    setState(() {
      _patrol?.cancel();
      _patrol = null;
    });
    wholeWorld();
  }

  // ---- On a phone ----------------------------------------------------------------

  void _next(List<WorldEvent> strong) {
    if (patrolling) return _nextStop();
    setState(() => _lead++);
    choose(strong[_lead % strong.length]);
  }

  void _toggleTour() {
    if (patrolling) return endPatrol();
    if (_week) _toggleWeek();
    patrol();
  }

  /// The past week, played at once, or back to now.
  void _toggleWeek() {
    endPatrol();
    setState(() => _week = !_week);
    if (_week) {
      if (!playing) playPause();
    } else {
      _stopPlaying();
      _model.at = null;
    }
  }

  /// All about [event], and who says so. Only the latter without one.
  Future<void> _more(WorldEvent? event) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: CentreLook.of(context).slab,
    builder: (sheet) => ChangeNotifierProvider<WorldModel>.value(
      value: _model,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * 0.85),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (event != null)
                DetailPanel(
                  event: event,
                  onClose: () => Navigator.pop(sheet),
                  onMap: () {
                    Navigator.pop(sheet);
                    _open(event);
                  },
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Text(CentrePanel.sources.title, style: condensed(22, CentreLook.of(sheet).ink)),
              ),
              const SourcesPanel(),
              SizedBox(height: 20 + MediaQuery.paddingOf(sheet).bottom),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _pocket(BuildContext context, PocketWay way, List<WorldEvent> strong, WorldEvent? lead) {
    final model = context.watch<WorldModel>(), settings = context.watch<AppSettings>();
    final sea = _sea(model);
    final globe = widget.globe, event = patrolling ? _stops[_stop] : model.chosen ?? lead;
    return Scaffold(
      backgroundColor: GlobeLook.of(context).stage,
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              patrolling || _week || model.chosen != null || model.spot != null ? stepBack() : way.onBack(),
        },
        child: Focus(
          focusNode: widget.keys,
          autofocus: true,
          child: PocketWorld(
            globe: (under) => Globe(
              controller: globe,
              under: under,
              spoken: 'Next tells you of one after another.',
              events: model.events,
              time: model.time,
              gliding: model.gliding,
              layers: GlobeLayers.without(settings.globeOff),
              ice: model.feed.ice,
              currents: model.showsCurrents ? model.feed.currents : null,
              spot: sea == null ? null : model.spot,
              selected: model.chosen?.id,
              onDive: (at) => widget.onMap(at, 6),
              onSelect: (event) => patrolling ? null : model.chosen = event,
              onPlace: _askSea,
            ),
            event: event,
            sea: sea,
            onKeepCurrents: _asksAboutCurrents ? _keepCurrents : null,
            onSeaDone: () => model.chosen = null,
            isChosen: event != null && event == model.chosen,
            isFlat: globe.isFlat,
            touring: patrolling,
            playing: playing,
            week: _week,
            toolsLeft: way.toolsLeft,
            menu: _menu,
            layers: [
              ..._layerButtons(context),
              MenuItemButton(
                onPressed: () => _more(null),
                child: Text('Where this comes from', style: TextStyle(fontSize: 15, color: CentreLook.of(context).ink)),
              ),
            ],
            onBack: way.onBack,
            onGo: () => choose(event!),
            onMap: () => _open(event!),
            onNext: () => _next(strong),
            onMore: () => _more(event),
            onTour: _toggleTour,
            onFlat: unroll,
            onWeek: _toggleWeek,
            onPlay: playPause,
            onTouchWeek: _stopPlaying,
          ),
        ),
      ),
    );
  }

  // ---- Build -------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final model = context.watch<WorldModel>(), settings = context.watch<AppSettings>();
    final look = CentreLook.of(context), globeLook = GlobeLook.of(context), globe = widget.globe;
    final events = model.events, moving = Motion.enabled(context);
    final chosen = model.chosen, tour = patrolling, sea = _sea(model);
    final strong = [for (final e in events) if (!e.isMinor) e];
    _lead = strong.isEmpty ? 0 : _lead % strong.length;
    final lead = strong.elementAtOrNull(_lead);
    // Nobody sees it arrive under the intro.
    final hidden = IntroOverlay.covers(context);
    if (!_turned && lead != null && !hidden) {
      _turned = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !globe.held) globe.flyTo(lead.lon, lead.lat * 0.6, zoom: 1);
      });
    }
    if (widget.pocket case final way?) {
      return TickerMode(enabled: !hidden, child: _pocket(context, way, strong, lead));
    }
    final wide = MediaQuery.sizeOf(context).width > 1360 ? 330.0 : 300.0;
    Widget side(Alignment to, Widget child) => AnimatedContainer(
      duration: moving ? const Duration(milliseconds: 800) : Duration.zero,
      curve: Curves.easeInOutCubicEmphasized,
      width: tour ? 0 : wide,
      child: ClipRect(
        child: OverflowBox(
          alignment: to,
          minWidth: wide,
          maxWidth: wide,
          child: ExcludeFocus(
            excluding: tour,
            child: Material(color: look.slab, child: SizedBox.expand(child: child)),
          ),
        ),
      ),
    );
    Widget enter(Widget child, {double x = 0, double y = 0, required int after}) => !moving
        ? child
        : child.animate().slide(
            begin: Offset(x, y),
            delay: Duration(milliseconds: after),
            duration: 800.ms,
            curve: Curves.easeOutQuart,
          );

    void turn(double x, double y) => globe.nudge(Offset(x, y));
    return TickerMode(
      enabled: !hidden,
      child: Scaffold(
        backgroundColor: globeLook.stage,
        body: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): stepBack,
            const SingleActivator(LogicalKeyboardKey.equal): () => globe.zoomBy(1.4),
            const SingleActivator(LogicalKeyboardKey.equal, shift: true): () => globe.zoomBy(1.4),
            const SingleActivator(LogicalKeyboardKey.numpadAdd): () => globe.zoomBy(1.4),
            const SingleActivator(LogicalKeyboardKey.minus): () => globe.zoomBy(1 / 1.4),
            const SingleActivator(LogicalKeyboardKey.numpadSubtract): () => globe.zoomBy(1 / 1.4),
            const SingleActivator(LogicalKeyboardKey.keyR): () => widget.onAct(HomeAction.report),
            const SingleActivator(LogicalKeyboardKey.keyL): () => widget.onAct(HomeAction.myPlace),
          },
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              enter(
                x: -1,
                after: 200,
                side(
                  Alignment.centerRight,
                  SingleChildScrollView(
                    child: Column(
                      children: [
                        LeadPanel(
                          event: lead,
                          onGo: () => choose(lead!),
                          onNext: () => _next(strong),
                        ),
                        const WatchPanel(),
                        const SizedBox(height: 16),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  children: [
                    Expanded(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            radius: 0.8,
                            center: const Alignment(0, -0.08),
                            colors: [globeLook.stageGlow, globeLook.stage],
                          ),
                        ),
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: CallbackShortcuts(
                                bindings: {
                                  // Only here: elsewhere they move the focus,
                                  // or what is being arranged.
                                  const SingleActivator(LogicalKeyboardKey.arrowLeft): () => turn(70, 0),
                                  const SingleActivator(LogicalKeyboardKey.arrowRight): () => turn(-70, 0),
                                  const SingleActivator(LogicalKeyboardKey.arrowUp): () => turn(0, 60),
                                  const SingleActivator(LogicalKeyboardKey.arrowDown): () => turn(0, -60),
                                  const SingleActivator(LogicalKeyboardKey.space): playPause,
                                },
                                child: Focus(
                                  focusNode: widget.keys,
                                  autofocus: true,
                                  child: Globe(
                                    controller: globe,
                                    events: events,
                                    time: model.time,
                                    gliding: model.gliding,
                                    layers: GlobeLayers.without(settings.globeOff),
                                    ice: model.feed.ice,
                                    currents: model.showsCurrents ? model.feed.currents : null,
                                    spot: sea == null ? null : model.spot,
                                    selected: chosen?.id,
                                    covered: tour ? 0 : 58,
                                    onDive: (at) => widget.onMap(at, 6),
                                    onSelect: (event) {
                                      widget.keys.requestFocus();
                                      if (tour) return;
                                      model.chosen = event;
                                    },
                                    onPlace: _askSea,
                                  ),
                                ),
                              ),
                            ),
                            if (tour)
                              _Caption(event: _stops[_stop], onEnd: endPatrol, onNext: _nextStop)
                            else
                              Positioned(
                                left: 12,
                                right: 12,
                                bottom: 14,
                                child: Column(
                                  spacing: 12,
                                  children: [
                                    if (_asksAboutCurrents) CurrentsCard(onAnswer: _keepCurrents),
                                    _Controls(
                                      isFlat: globe.isFlat,
                                      onFlat: unroll,
                                      onPatrol: patrol,
                                      onZoom: (by) => globe.zoomBy(by),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    enter(
                      y: 1,
                      after: 500,
                      WeekLine(playing: playing, onPlay: playPause, onTouch: _stopPlaying),
                    ),
                  ],
                ),
              ),
              enter(
                x: 1,
                after: 340,
                side(
                  Alignment.centerLeft,
                  SingleChildScrollView(
                    child: Column(
                      children: [
                        if (sea != null)
                          SeaPanel(says: sea, onClose: () => model.chosen = null)
                        else if (chosen != null)
                          DetailPanel(
                            event: chosen,
                            onClose: () => model.chosen = null,
                            onMap: () => _open(chosen),
                          ),
                        ArrangedPanels(link: widget.link, onChoose: choose, onAct: widget.onAct),
                      ],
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
}

List<Widget> _layerButtons(BuildContext context) {
  final settings = context.watch<AppSettings>(), look = CentreLook.of(context), off = settings.globeOff;
  final ice = context.select<WorldModel, WorldLayer?>((m) => m.feed.layer(WorldLayer.seaIce));
  final currents = context.select<WorldModel, WorldLayer?>((m) => m.feed.layer(WorldLayer.seaCurrents));
  final showsCurrents = context.select<WorldModel, bool>((m) => m.showsCurrents);
  return [
    // The sea is as it was on one day, whatever moment is looked at.
    for (final (id, name) in [
      for (final MapEntry(:key, :value) in _layers.entries)
        if (switch (key) {'ice' => ice, 'currents' => currents, _ => null} case final layer?)
          (key, '$value, ${dayAndMonth(layer.day)}')
        else if (key != 'ice' && key != 'currents')
          (key, value),
    ])
      CheckboxMenuButton(
        closeOnActivate: false,
        value: id == 'currents' ? showsCurrents : !off.contains(id),
        onChanged: (on) {
          if (id == 'currents') {
            context.read<WorldModel>().showsCurrents = on!;
          } else {
            settings.globeOff = on! ? ({...off}..remove(id)) : {...off, id};
          }
        },
        child: Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Text.rich(
            TextSpan(
              text: name,
              children: [
                if (id == 'currents')
                  const TextSpan(text: '\nFor now. Settings keeps it.', style: TextStyle(fontSize: 13)),
              ],
            ),
            style: TextStyle(fontSize: 15, color: look.ink),
          ),
        ),
      ),
  ];
}

/// Under the globe: how it is shown.
class _Controls extends StatelessWidget {
  const _Controls({required this.isFlat, required this.onFlat, required this.onPatrol, required this.onZoom});
  final bool isFlat;
  final VoidCallback onFlat, onPatrol;
  final ValueChanged<double> onZoom;

  @override
  Widget build(BuildContext context) {
    final look = CentreLook.of(context);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.center,
      children: [
        CentreButton(
          label: isFlat ? 'Globe' : 'Flat map',
          icon: isFlat ? Icons.public_rounded : Icons.map_outlined,
          fill: look.slab,
          onPressed: onFlat,
        ),
        CentreButton(
          label: 'Patrol',
          icon: Icons.travel_explore_rounded,
          tooltip: 'A tour of the largest events, hands off',
          fill: look.slab,
          onPressed: onPatrol,
        ),
        MenuAnchor(
          alignmentOffset: const Offset(0, 8),
          style: MenuStyle(
            backgroundColor: WidgetStatePropertyAll(look.slab),
            surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
            shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
          ),
          menuChildren: _layerButtons(context),
          builder: (context, menu, _) => CentreButton(
            label: 'Layers',
            icon: Icons.layers_rounded,
            fill: look.slab,
            onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          ),
        ),
        CentreButton(
          label: 'Zoom out',
          icon: Icons.remove_rounded,
          iconOnly: true,
          fill: look.slab,
          onPressed: () => onZoom(1 / 1.5),
        ),
        CentreButton(
          label: 'Zoom in',
          icon: Icons.add_rounded,
          iconOnly: true,
          fill: look.slab,
          onPressed: () => onZoom(1.5),
        ),
      ],
    );
  }
}

/// What the patrol is looking at, to be read from across the room.
class _Caption extends StatelessWidget {
  const _Caption({required this.event, required this.onEnd, required this.onNext});
  final WorldEvent event;
  final VoidCallback onEnd, onNext;

  @override
  Widget build(BuildContext context) {
    final look = GlobeLook.of(context), panel = CentreLook.of(context);
    final now = context.select<WorldModel, DateTime>((m) => m.time);
    final size = (MediaQuery.sizeOf(context).width / 22).clamp(44.0, 72.0);
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(event.title, style: condensed(size, look.ink, height: 0.98)),
        const SizedBox(height: 10),
        Text(
          '${event.detail}. ${event.when(now)}.',
          style: TextStyle(fontSize: 20, height: 1.3, fontWeight: FontWeight.w500, color: look.ink),
        ),
      ],
    );
    return Positioned(
      left: 36,
      bottom: 34,
      width: math.min(600, MediaQuery.sizeOf(context).width * 0.45),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Behind words over a map.
          DecoratedBox(
            decoration: BoxDecoration(
              boxShadow: [BoxShadow(color: look.halo.withValues(alpha: 0.55), blurRadius: 60, spreadRadius: 10)],
            ),
            child: Motion.enabled(context)
                ? words
                      .animate(key: ValueKey(event.id), delay: 700.ms)
                      .fadeIn(duration: 500.ms)
                      .slideY(begin: 0.15, duration: 700.ms, curve: Curves.easeOutCubic)
                : words,
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              CentreButton(label: 'End patrol', main: true, tooltip: 'Esc', onPressed: onEnd),
              const SizedBox(width: 8),
              CentreButton(label: 'Next', fill: panel.slab, onPressed: onNext),
            ],
          ),
        ],
      ),
    );
  }
}

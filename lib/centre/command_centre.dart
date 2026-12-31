/// The app's first screen. On a phone, a tablet and in a small window it is
/// the map ([HomeScreen]), with a button that opens the world in front of it.
/// In a wide desktop window it is the command centre: the whole world in
/// front, and the map one step behind it.
///
/// There is one map screen, whichever of these shows and however the window
/// is resized. A global key keeps it: a half-made report, a route or a trip
/// under way is never lost.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../hazards/hazard_repository.dart';
import '../home/home_screen.dart';
import '../platform/pointer.dart';
import '../settings/app_settings.dart';
import '../theme/app_theme_mode.dart';
import '../theme/motion.dart';
import '../theme/switch_theme.dart';
import 'centre_bar.dart';
import 'globe/globe_controller.dart';
import 'globe/globe_view.dart';
import 'home_link.dart';
import 'palette.dart';
import 'world_event.dart';
import 'world_feed.dart';
import 'world_model.dart';
import 'world_view.dart';

/// The least window the centre fits in.
const _least = Size(1100, 640);

class CommandCentre extends StatefulWidget {
  const CommandCentre({super.key});

  @override
  State<CommandCentre> createState() => _CommandCentreState();
}

class _CommandCentreState extends State<CommandCentre> with TickerProviderStateMixin {
  final _home = GlobalKey(debugLabel: 'the map screen');
  final _view = GlobalKey<WorldViewState>(debugLabel: 'the world');
  late final _link = HomeLink(onComeForward: () => _show(world: false), onWorld: _toWorld, onEvent: _toEvent);
  final _globe = GlobeController(-30, 15);
  final _keys = FocusNode(debugLabel: 'globe');

  /// 1 with the world in front, 0 with the map.
  late final AnimationController _front;

  WorldModel? _model;
  late bool _world;
  bool _wide = false;

  /// The same for a small screen. It always starts on the map: that is what a
  /// phone is taken out for.
  late final AnimationController _pocketFront;
  bool _pocket = false, _toolsLeft = false;

  /// The map screen can't be seen, or is about to go.
  bool get _worldInFront => _wide ? _world : _pocket;

  @override
  void initState() {
    super.initState();
    _world = context.read<AppSettings>().startWithWorld;
    _front = AnimationController(vsync: this, duration: const Duration(milliseconds: 520), value: _world ? 1 : 0)
      ..addStatusListener((status) {
        setState(() {});
        // Out of sight, the map goes back to the person's own area: that is
        // what "Near you" and the next look at it are about.
        if (status.isCompleted) _link.side?.comeHome();
      });
    _pocketFront = AnimationController(vsync: this, duration: const Duration(milliseconds: 620))
      ..addStatusListener((_) => setState(() {}));
  }

  @override
  void dispose() {
    _front.dispose();
    _pocketFront.dispose();
    _model?.feed.watched = false;
    _model?.dispose();
    _link.dispose();
    _globe.dispose();
    _keys.dispose();
    super.dispose();
  }

  WorldModel? _modelOf(BuildContext context) {
    if (_model case final model?) return model;
    final feed = context.read<WorldFeed?>();
    if (feed == null) return null;
    return _model = WorldModel(
      feed: feed,
      reports: context.read<HazardRepository>(),
      settings: context.read<AppSettings>(),
    );
  }

  void _show({required bool world}) {
    if (!mounted || world == _worldInFront) return;
    // On a phone the world is first put together when it is first asked for.
    if (world && _modelOf(context) == null) return;
    setState(() => _wide ? _world = world : _pocket = world);
    if (!world) _view.currentState?.endPatrol();
    // The map behind it reads the same clock, and has nothing to say that it
    // is of last week.
    if (!world && !_wide) _model?.at = null;
    final front = _wide ? _front : _pocketFront;
    if (Motion.enabledNow(context)) {
      // animateTo would count the map as arrived at the globe's end.
      unawaited(
        world ? front.animateTo(1, curve: Curves.easeInOutCubic) : front.animateBack(0, curve: Curves.easeInOutCubic),
      );
    } else {
      front.value = world ? 1 : 0;
    }
    _settle();
  }

  /// Tells the others who is in front, once this frame is built.
  void _settle() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    // The window has grown into the command centre, which has its own.
    if (_wide && _pocket) {
      _pocket = false;
      _pocketFront.value = 0;
    }
    final covered = _worldInFront;
    _model?.feed.watched = covered;
    if (covered == _link.covered) return;
    _link.covered = covered;
    // A page or a sheet over both keeps the keyboard it has.
    if (ModalRoute.isCurrentOf(context) ?? true) covered ? _keys.requestFocus() : _link.side?.takeKeys();
  });

  /// Asks the map screen for something, in front if it happens on the map.
  void _act(HomeAction action) {
    switch (action) {
      case HomeAction.report ||
          HomeAction.nearest ||
          HomeAction.wayOut ||
          HomeAction.directions ||
          HomeAction.layers ||
          HomeAction.myPlace:
        _show(world: false);
      // These open over whatever is in front. One that leads to the map
      // brings it forward itself.
      case HomeAction.hazards ||
          HomeAction.weather ||
          HomeAction.myMaps ||
          HomeAction.maps ||
          HomeAction.training ||
          HomeAction.settings:
        break;
    }
    // After the map has the keyboard: a search it opens takes it from there.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _link.side?.act(action);
    });
  }

  void _toMap(LatLng at, double zoom) {
    // Coming back, the globe is as it was left.
    _globe.held = true;
    _show(world: false);
    _link.side?.flyTo(at, zoom);
  }

  /// How close the globe is when it takes over from the map: about as close
  /// as the map was, with some way left to go in again.
  static const _fromMap = 5.0;

  void _toWorld(LatLng at) {
    if (!_wide || _world) return;
    _globe.show(at, _fromMap);
    _show(world: true);
  }

  /// The globe button of the map: from over the same place, out to where the
  /// whole world is in sight.
  void _openPocket(LatLng at, {required bool toolsLeft}) {
    _toolsLeft = toolsLeft;
    // Back from what it was sent to see, the globe is as it was left.
    if (!_link.away.value) {
      _model?.chosen = null;
      _globe.arrive(at);
    }
    _show(world: true);
  }

  /// To the map just as it was left, wherever it has been sent since.
  void _closePocket() {
    _link.side?.comeHome();
    _show(world: false);
  }

  void _toEvent(WorldEvent event) {
    final model = _model;
    if (model == null) return;
    if (_wide) {
      _toWorld(LatLng(event.lat, event.lon));
    } else {
      _globe.show(LatLng(event.lat, event.lon), _fromMap);
      _show(world: true);
    }
    double far(WorldEvent e) => degreesBetween(e.lon, e.lat, event.lon, event.lat);
    // On the globe, fires that are close together are one.
    final alike = model.events.where((e) => e.kind == event.kind).toList()..sort((a, b) => far(a).compareTo(far(b)));
    model.chosen = model.events.where((e) => e.id == event.id).firstOrNull ?? alike.firstOrNull;
  }

  void _onView(bool world) {
    final onMap = !_world;
    _show(world: world);
    if (world || (_link.side?.comeHome() ?? true) || !onMap) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Finish or cancel what is open here first.'), persist: false));
  }

  void _inWorld(void Function(WorldViewState world) what) {
    _show(world: true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_view.currentState case final world? when mounted) what(world);
    });
  }

  void _find() {
    final model = _model;
    if (model == null) return;
    void look(AppThemeMode mode) =>
        unawaited(switchTheme(context, mode, MediaQuery.sizeOf(context).center(Offset.zero)));
    final onGlobe = _world;
    unawaited(
      showPalette(
        context,
        all: [
          for (final tool in centreTools)
            Finding(icon: tool.icon, title: tool.label, detail: tool.hint, run: () => _act(tool.action)),
          Finding(
            icon: Icons.travel_explore_rounded,
            title: 'Patrol',
            detail: 'A tour of the largest events',
            run: () => _inWorld((w) => w.patrol()),
          ),
          Finding(
            icon: Icons.history_rounded,
            title: 'Replay the week',
            detail: 'What happened where, in fourteen seconds',
            run: () => _inWorld((w) => w.playing ? null : w.playPause()),
          ),
          Finding(
            icon: Icons.public_rounded,
            title: 'Flat map or globe',
            detail: 'Unroll the world, or roll it up',
            run: () => _inWorld((w) => w.unroll()),
          ),
          Finding(
            icon: onGlobe ? Icons.map_rounded : Icons.public_rounded,
            title: onGlobe ? 'My area' : 'The world',
            detail: onGlobe ? 'Your own map' : 'The globe',
            run: () => _onView(!onGlobe),
          ),
          Finding(
            icon: Icons.my_location_rounded,
            title: 'Where I am',
            detail: 'Find me on the map',
            words: 'location position gps',
            run: () => _act(HomeAction.myPlace),
          ),
          Finding(
            icon: Icons.thunderstorm_rounded,
            title: 'Official alerts',
            detail: 'Official warnings for your area',
            run: () => _act(HomeAction.weather),
          ),
          Finding(
            icon: Icons.layers_rounded,
            title: 'What the map shows',
            detail: 'Layers and kinds of places',
            words: 'filter services water health terrain',
            run: () => _act(HomeAction.layers),
          ),
          Finding(
            icon: Icons.folder_special_rounded,
            title: 'My maps',
            detail: 'Switch between the maps on this computer',
            run: () => _act(HomeAction.myMaps),
          ),
          for (final mode in AppThemeMode.values)
            Finding(
              icon: themeIcon(mode),
              title: mode.label,
              detail: mode.description,
              words: 'look theme dark light',
              run: () => look(mode),
            ),
          for (final event in model.events)
            Finding(
              icon: event.kind.icon,
              title: event.title,
              detail: event.detail,
              words: '${event.kind.plural} ${event.name}',
              run: () => _inWorld((w) => w.choose(event)),
            ),
        ],
        elsewhere: (query) => Finding(
          icon: Icons.search_rounded,
          title: 'Find “$query” on the map',
          detail: 'Shops, services and places in your maps',
          run: () {
            _show(world: false);
            WidgetsBinding.instance.addPostFrameCallback((_) => _link.side?.searchFor(query));
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasWorld = context.read<WorldFeed?>() != null;
    return LayoutBuilder(
      builder: (context, room) {
        final fits = isDesktop && room.maxWidth >= _least.width && room.maxHeight >= _least.height;
        final model = fits ? _modelOf(context) : _model;
        _wide = fits && model != null;
        _settle();
        final home = HomeScreen(key: _home, link: _link, onGlobe: hasWorld && !_wide ? _openPocket : null);
        if (!_wide) return _pocketed(home);
        final covered = _front.isCompleted;
        return ChangeNotifierProvider<WorldModel>.value(
          value: model!,
          child: CallbackShortcuts(
            bindings: {const SingleActivator(LogicalKeyboardKey.keyK, control: true): _find},
            child: Material(
              color: Theme.of(context).colorScheme.surface,
              child: Column(
                children: [
                  ValueListenableBuilder(
                    valueListenable: _link.away,
                    builder: (context, away, _) => CentreBar(
                      // Closer than the globe goes is still the world.
                      world: _world || away,
                      onView: _onView,
                      onHome: () => _inWorld((w) => w.wholeWorld()),
                      onAct: _act,
                      onFind: _find,
                    ),
                  ),
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Offstage(
                          offstage: covered,
                          child: TickerMode(
                            enabled: !covered,
                            child: ExcludeFocus(
                              excluding: _world,
                              child: _OwnSize(child: home),
                            ),
                          ),
                        ),
                        if (!_front.isDismissed)
                          IgnorePointer(
                            ignoring: !_world,
                            child: ExcludeFocus(
                              excluding: !_world,
                              child: AnimatedBuilder(
                                animation: _front,
                                // Going to the map is going into the globe.
                                builder: (context, child) => Opacity(
                                  opacity: _front.value,
                                  child: Transform.scale(scale: 1 + 0.35 * (1 - _front.value), child: child),
                                ),
                                child: WorldView(
                                  key: _view,
                                  globe: _globe,
                                  link: _link,
                                  keys: _keys,
                                  onAct: _act,
                                  onMap: _toMap,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// The map screen, and the world in front of it when it is asked for.
  Widget _pocketed(Widget home) {
    final covered = _pocketFront.isCompleted, model = _model;
    final both = Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: covered,
          child: TickerMode(
            enabled: !covered,
            child: ExcludeFocus(
              excluding: _pocket,
              child: IgnorePointer(
                ignoring: _pocket,
                child: _Shrinking(into: _pocketFront, child: home),
              ),
            ),
          ),
        ),
        if (model != null && !_pocketFront.isDismissed)
          PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop || !_pocket || (_view.currentState?.closeMenu() ?? false)) return;
              _closePocket();
            },
            child: IgnorePointer(
              ignoring: !_pocket,
              child: AnimatedBuilder(
                animation: _pocketFront,
                // Going to the map is going into the globe.
                builder: (context, child) => Opacity(
                  opacity: _pocketFront.value,
                  child: Transform.scale(scale: 1 + 0.15 * (1 - _pocketFront.value), child: child),
                ),
                child: WorldView(
                  key: _view,
                  globe: _globe,
                  link: _link,
                  keys: _keys,
                  onAct: _act,
                  onMap: _toMap,
                  pocket: (onBack: _closePocket, toolsLeft: _toolsLeft),
                ),
              ),
            ),
          ),
      ],
    );
    return ChangeNotifierProvider<WorldModel?>.value(value: model, child: both);
  }
}

/// The map drawing together to a disc, on its way to being a globe.
class _Shrinking extends StatelessWidget {
  const _Shrinking({required this.into, required this.child});
  final Animation<double> into;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: into,
    child: RepaintBoundary(child: child),
    builder: (context, child) => LayoutBuilder(
      builder: (context, room) => Transform.scale(
        scale: 1 - 0.5 * into.value,
        child: ClipRRect(
          clipBehavior: into.isDismissed ? Clip.none : Clip.antiAlias,
          borderRadius: BorderRadius.circular(room.maxWidth * into.value),
          child: child,
        ),
      ),
    ),
  );
}

/// Tells what is in it that the screen is as large as it is: the map screen
/// lays itself out by the size of the screen, and here a bar takes some.
class _OwnSize extends StatelessWidget {
  const _OwnSize({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) => MediaQuery(
      data: MediaQuery.of(context).removePadding(removeTop: true).copyWith(size: room.biggest),
      child: ClipRect(child: child),
    ),
  );
}

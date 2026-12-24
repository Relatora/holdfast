/// The app's first screen. On a phone, a tablet and in a small window it is
/// the map ([HomeScreen]). In a wide desktop window it is the command
/// centre: the whole world in front, and the map one step behind it.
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
import 'home_link.dart';
import 'palette.dart';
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

class _CommandCentreState extends State<CommandCentre> with SingleTickerProviderStateMixin {
  final _home = GlobalKey(debugLabel: 'the map screen');
  final _view = GlobalKey<WorldViewState>(debugLabel: 'the world');
  late final _link = HomeLink(onComeForward: () => _show(world: false));
  final _globe = GlobeController(-30, 15);
  final _keys = FocusNode(debugLabel: 'globe');

  /// 1 with the world in front, 0 with the map.
  late final AnimationController _front;

  WorldModel? _model;
  late bool _world;
  bool _wide = false;

  @override
  void initState() {
    super.initState();
    _world = context.read<AppSettings>().startWithWorld;
    _front = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
      value: _world ? 1 : 0,
    )..addStatusListener((_) => setState(() {}));
  }

  @override
  void dispose() {
    _front.dispose();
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
    if (!mounted || !_wide || world == _world) return;
    setState(() => _world = world);
    if (!world) _view.currentState?.endPatrol();
    if (Motion.enabledNow(context)) {
      // animateTo would count the map as arrived at the globe's end.
      unawaited(
        world
            ? _front.animateTo(1, curve: Curves.easeInOutCubic)
            : _front.animateBack(0, curve: Curves.easeInOutCubic),
      );
    } else {
      _front.value = world ? 1 : 0;
    }
    _settle();
  }

  /// Tells the others who is in front, once this frame is built.
  void _settle() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    final covered = _wide && _world;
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
    _show(world: false);
    _link.side?.flyTo(at, zoom);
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
            run: () => _show(world: !onGlobe),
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
            title: 'Weather alerts',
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
    final home = HomeScreen(key: _home, link: _link);
    return LayoutBuilder(
      builder: (context, room) {
        final fits = isDesktop && room.maxWidth >= _least.width && room.maxHeight >= _least.height;
        final model = fits ? _modelOf(context) : _model;
        _wide = fits && model != null;
        _settle();
        if (!_wide) return home;
        final covered = _front.isCompleted;
        return ChangeNotifierProvider<WorldModel>.value(
          value: model!,
          child: CallbackShortcuts(
            bindings: {const SingleActivator(LogicalKeyboardKey.keyK, control: true): _find},
            child: Material(
              color: Theme.of(context).colorScheme.surface,
              child: Column(
                children: [
                  CentreBar(
                    world: _world,
                    onView: (world) => _show(world: world),
                    onHome: () => _inWorld((w) => w.wholeWorld()),
                    onAct: _act,
                    onFind: _find,
                  ),
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Offstage(
                          offstage: covered,
                          child: TickerMode(
                            enabled: !covered,
                            child: ExcludeFocus(excluding: _world, child: _OwnSize(child: home)),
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

/// The world on a phone, and in any window too small for the command centre:
/// the globe with the way back to the map over it, the kinds you watch under
/// it, and one event at a time at the bottom.
///
/// Only how it is laid out. What it does is the same as in the command
/// centre (world_view.dart).
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../home/map_tools.dart' show MapTools, mapToolsTop;
import '../theme/app_theme.dart' show AppTheme;
import '../theme/holdfast_colors.dart';
import '../theme/motion.dart';
import 'centre_look.dart';
import 'centre_panels.dart';
import 'globe/globe_look.dart';
import 'globe/globe_marks.dart';
import 'week_line.dart';
import 'world_event.dart';
import 'world_model.dart';

class PocketWorld extends StatelessWidget {
  const PocketWorld({
    super.key,
    required this.globe,
    required this.event,
    required this.isChosen,
    required this.isFlat,
    required this.touring,
    required this.playing,
    required this.week,
    required this.toolsLeft,
    required this.layers,
    required this.menu,
    this.sea,
    this.onKeepCurrents,
    required this.onSeaDone,
    required this.onBack,
    required this.onGo,
    required this.onMap,
    required this.onNext,
    required this.onMore,
    required this.onTour,
    required this.onFlat,
    required this.onWeek,
    required this.onPlay,
    required this.onTouchWeek,
  });

  /// The globe, told where buttons lie over it.
  final Widget Function(List<Rect> under) globe;

  /// The one spoken of: what was chosen, or else what matters most.
  final WorldEvent? event;
  final bool isChosen, isFlat, touring, playing;

  /// The past week is there in place of the kinds.
  final bool week;

  /// The map had its tools on the left.
  final bool toolsLeft;

  /// The menu of what the globe shows, and its entries.
  final MenuController menu;
  final List<Widget> layers;

  /// What to say of the place in the sea that was asked about, before anything
  /// else.
  final ({String title, String detail})? sea;
  final VoidCallback onSeaDone;

  /// Takes the answer to [currentsQuestion], while that is asked in place of
  /// an event.
  final ValueChanged<bool>? onKeepCurrents;

  final VoidCallback onBack, onGo, onMap, onNext, onMore, onTour, onFlat, onWeek, onPlay, onTouchWeek;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context), safe = MediaQuery.paddingOf(context);
    // A phone on its side, and a low window.
    final sideways = size.width > size.height && size.height < 620;
    final panel = _Panel(
      event: sea == null && onKeepCurrents == null ? event : null,
      sea: sea ?? (onKeepCurrents == null ? null : (title: currentsQuestion.title, detail: currentsQuestion.detail)),
      onKeepCurrents: sea == null ? onKeepCurrents : null,
      hasNext: event != null,
      onSeaDone: onSeaDone,
      isChosen: isChosen,
      touring: touring,
      onGo: onGo,
      onMap: onMap,
      onNext: onNext,
      onMore: onMore,
      onTour: onTour,
      bottom: safe.bottom,
      right: sideways ? safe.right : 0,
    );
    final under = week
        ? WeekLine(playing: playing, onPlay: onPlay, onTouch: onTouchWeek)
        : const _Kinds();
    final sky = _Sky(
      globe: globe,
      top: safe.top,
      toolsTop: sideways ? safe.top + 64 : safe.top + mapToolsTop,
      left: sideways ? safe.left : 0,
      toolsLeft: toolsLeft,
      isFlat: isFlat,
      touring: touring,
      week: week,
      layers: layers,
      menu: menu,
      onBack: onBack,
      onTour: onTour,
      onFlat: onFlat,
      onWeek: onWeek,
    );
    if (sideways) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: Column(children: [Expanded(child: sky), under])),
          SizedBox(width: math.min(320, size.width * 0.42) + safe.right, child: panel),
        ],
      );
    }
    return Column(
      children: [
        Expanded(child: sky),
        under,
        // The globe always keeps more than half of the screen.
        ConstrainedBox(constraints: BoxConstraints(maxHeight: size.height * 0.4), child: panel),
      ],
    );
  }
}

/// The globe, and what floats over it.
class _Sky extends StatelessWidget {
  const _Sky({
    required this.globe,
    required this.top,
    required this.toolsTop,
    required this.left,
    required this.toolsLeft,
    required this.isFlat,
    required this.touring,
    required this.week,
    required this.layers,
    required this.menu,
    required this.onBack,
    required this.onTour,
    required this.onFlat,
    required this.onWeek,
  });

  final Widget Function(List<Rect> under) globe;
  final double top, toolsTop, left;
  final bool toolsLeft, isFlat, touring, week;
  final MenuController menu;
  final List<Widget> layers;
  final VoidCallback onBack, onTour, onFlat, onWeek;

  @override
  Widget build(BuildContext context) {
    final look = GlobeLook.of(context), panel = CentreLook.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(radius: 0.8, colors: [look.stageGlow, look.stage]),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, room) => globe([
                Rect.fromLTWH(0, 0, room.maxWidth, top + 62),
                Rect.fromLTWH(toolsLeft ? left + 12 : room.maxWidth - 12 - 52, toolsTop, 52, MapTools.heightOf(5)),
              ]),
            ),
          ),
          // Marks pass under the title.
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: top + 84,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [look.stage, look.stage.withValues(alpha: 0.85), look.stage.withValues(alpha: 0)],
                    stops: const [0, 0.6, 1],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: left + 12,
            right: 12,
            top: top + 10,
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.4,
              child: Row(
                children: [
                  CentreButton(
                    label: 'My map',
                    icon: Icons.arrow_back_rounded,
                    fill: panel.slab,
                    onPressed: onBack,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        'The world',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: condensed(26, look.ink),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            top: toolsTop,
            left: toolsLeft ? left + 12 : null,
            right: toolsLeft ? null : 12,
            bottom: 8,
            // A low window scrolls to the last of them.
            child: Align(
              alignment: Alignment.topCenter,
              child: Material(
                color: panel.slab,
                elevation: 2,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _Tool(icon: Icons.map_rounded, name: 'Back to my map', onPressed: onBack),
                      SizedBox(width: 24, child: Divider(height: 1, color: panel.ink.withValues(alpha: 0.25))),
                      _Tool(
                        icon: touring ? Icons.stop_rounded : Icons.play_arrow_rounded,
                        name: touring ? 'End the tour' : 'A tour of the largest events',
                        isOn: touring,
                        onPressed: onTour,
                      ),
                      _Tool(
                        icon: Icons.history_rounded,
                        name: week ? 'Back to now' : 'The past week',
                        isOn: week,
                        onPressed: onWeek,
                      ),
                      _Tool(
                        icon: isFlat ? Icons.public_rounded : Icons.zoom_out_map_rounded,
                        name: isFlat ? 'Roll it up into a globe' : 'Unroll it into a flat map',
                        onPressed: onFlat,
                      ),
                      MenuAnchor(
                        controller: menu,
                        style: MenuStyle(
                          backgroundColor: WidgetStatePropertyAll(panel.slab),
                          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
                          shape: WidgetStatePropertyAll(
                            RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                        ),
                        menuChildren: layers,
                        builder: (context, menu, _) => _Tool(
                          icon: Icons.layers_rounded,
                          name: 'What the globe shows',
                          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Tool extends StatelessWidget {
  const _Tool({required this.icon, required this.name, required this.onPressed, this.isOn = false});
  final IconData icon;
  final String name;
  final VoidCallback onPressed;
  final bool isOn;

  @override
  Widget build(BuildContext context) {
    final look = CentreLook.of(context);
    return ColoredBox(
      color: isOn ? look.ink : Colors.transparent,
      child: IconButton(
        tooltip: name,
        constraints: const BoxConstraints.tightFor(width: 52, height: MapTools.tall),
        onPressed: onPressed,
        color: isOn ? look.slab : look.ink,
        icon: Icon(icon),
      ),
    );
  }
}

/// The kinds in a row, one tap each to see them or not.
class _Kinds extends StatelessWidget {
  const _Kinds();

  @override
  Widget build(BuildContext context) {
    final model = context.watch<WorldModel>(), look = CentreLook.of(context), globe = GlobeLook.of(context);
    Widget chip({required String label, required String says, required bool on, required VoidCallback onTap, Widget? icon}) =>
        Semantics(
          button: true,
          toggled: icon == null ? null : on,
          label: says,
          onTap: onTap,
          excludeSemantics: true,
          child: Padding(
            // The finger gets more than the eye sees.
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Material(
              color: on ? look.raise : Colors.transparent,
              shape: StadiumBorder(side: BorderSide(color: on ? look.raise : look.line)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: on ? 1 : 0.6,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 38),
                    padding: EdgeInsets.fromLTRB(icon == null ? 14 : 10, 0, 14, 0),
                    child: Row(
                      children: [
                        if (icon != null) ...[icon, const SizedBox(width: 6)],
                        Text(
                          label,
                          style: TextStyle(
                            fontFamily: AppTheme.bodyFamily,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: look.ink,
                            decoration: on ? null : TextDecoration.lineThrough,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
    return Material(
      color: look.slab,
      child: SizedBox(
        width: double.infinity,
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.4,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
            child: Row(
              spacing: 8,
              children: [
                chip(
                  label: model.watchesNone ? 'Show all' : 'Hide all',
                  says: model.watchesNone ? 'Watch every kind' : 'Watch none',
                  on: true,
                  onTap: () => model.watchEvery(model.watchesNone),
                ),
                for (final kind in model.kinds)
                  chip(
                    label: '${kind.plural} ${withCommas(model.count(kind))}',
                    says: '${kind.plural}, ${model.count(kind)}',
                    icon: Icon(kind.icon, size: 20, color: globe.colorOf(kind)),
                    on: model.watches(kind),
                    onTap: () => model.watch(kind, !model.watches(kind)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The one event, on a field in the colour of how serious it is.
class _Panel extends StatelessWidget {
  const _Panel({
    required this.event,
    required this.sea,
    required this.onKeepCurrents,
    required this.hasNext,
    required this.onSeaDone,
    required this.isChosen,
    required this.touring,
    required this.onGo,
    required this.onMap,
    required this.onNext,
    required this.onMore,
    required this.onTour,
    required this.bottom,
    required this.right,
  });

  final WorldEvent? event;
  final ({String title, String detail})? sea;
  final VoidCallback onSeaDone;
  final ValueChanged<bool>? onKeepCurrents;

  /// Whether anything is going on that could be next.
  final bool hasNext;
  final bool isChosen, touring;
  final VoidCallback onGo, onMap, onNext, onMore, onTour;

  /// What the phone's own edge takes.
  final double bottom, right;

  @override
  Widget build(BuildContext context) {
    final model = context.watch<WorldModel>(), colors = HoldfastColors.of(context), event = this.event, sea = this.sea;
    final says = worldStatement(model, event, pocket: true), look = CentreLook.of(context);
    // The sea is neither well nor in danger.
    final plain = sea != null || says.isBlank;
    final field = plain ? look.raise : colors.field(says.state), ink = plain ? look.ink : colors.onField;
    final scene = event == null ? null : MarkScene.of(event);
    CentreButton button(String label, VoidCallback onPressed, {bool main = false}) => CentreButton(
      label: label,
      onPressed: onPressed,
      fill: main ? ink : ink.withValues(alpha: 0.14),
      ink: !main ? ink : plain ? look.raise : colors.onAction(says.state),
    );
    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      color: field,
      width: double.infinity,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(18, 14, 14 + right, 14 + bottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // An old picture is still worth something, as long as it says so.
            if (model.oldness case final old?)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  'No connection. This is the world as it was ${old.toLowerCase()}.',
                  style: TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w600, color: ink),
                ),
              ),
            Semantics(
              liveRegion: true,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (sea != null) ...[
                    ExcludeSemantics(child: Icon(Icons.waves_rounded, size: 34, color: GlobeLook.of(context).current)),
                    const SizedBox(width: 12),
                  ],
                  if (scene != null) ...[
                    ExcludeSemantics(child: MovingMark(scene: scene, size: 62)),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(sea?.title ?? says.title, style: condensed(27, ink, height: 1.02)),
                        const SizedBox(height: 4),
                        ConstrainedBox(
                          // The buttons stay where they are from one to the
                          // next.
                          constraints: const BoxConstraints(minHeight: 42),
                          child: Text(sea?.detail ?? says.detail, style: TextStyle(fontSize: 15, height: 1.35, color: ink)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (sea != null) ...[
              const SizedBox(height: 10),
              if (onKeepCurrents case final answer?)
                AfterAMoment(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      button(currentsQuestion.yes, () => answer(true), main: true),
                      button(currentsQuestion.no, () => answer(false)),
                    ],
                  ),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    button('Done', onSeaDone, main: true),
                    if (hasNext) button('Next', onNext),
                  ],
                ),
            ],
            if (event != null) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (touring)
                    button('End the tour', onTour, main: true)
                  else if (!isChosen)
                    button('Take me there', onGo, main: true)
                  else if (event.isPlace)
                    button('Open on the map', onMap, main: true),
                  button('Next', onNext),
                  button('More', onMore),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One scene by itself, moving.
class MovingMark extends StatefulWidget {
  const MovingMark({super.key, required this.scene, required this.size});
  final MarkScene scene;

  /// Of the square it stands in.
  final double size;

  @override
  State<MovingMark> createState() => _MovingMarkState();
}

class _MovingMarkState extends State<MovingMark> {
  /// As often as the ones on the globe, and not with every frame.
  static const _steps = 40;
  final _loop = ValueNotifier(stillMark);
  bool _moving = false;
  Timer? _nap;
  int? _frame;

  void _move(bool moving) {
    if (moving == _moving) return;
    _moving = moving;
    if (moving) return _wait();
    _rest();
    _loop.value = stillMark;
  }

  /// Asks for a frame only when the next moment is due. With the app in the
  /// background none comes, and so nothing goes on.
  void _wait() => _nap = Timer(Duration(milliseconds: (markLoop * 1000 / _steps).round() - 8), () {
    _frame = SchedulerBinding.instance.scheduleFrameCallback((_) {
      _frame = null;
      _loop.value = (_loop.value + 1 / _steps) % 1;
      _wait();
    });
  });

  void _rest() {
    _nap?.cancel();
    if (_frame case final frame?) SchedulerBinding.instance.cancelFrameCallbackWithId(frame);
    _frame = null;
  }

  @override
  void dispose() {
    _rest();
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _move(Motion.enabled(context) && TickerMode.valuesOf(context).enabled);
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.square(widget.size),
        painter: _MarkPainter(_loop, widget.scene, GlobeLook.of(context)),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.loop, this.scene, this.look) : super(repaint: loop);
  final ValueNotifier<double> loop;
  final MarkScene scene;
  final GlobeLook look;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.width / markHigh;
    paintMark(canvas, scene, Offset(size.width / 2, unit * markUp), unit, loop.value, look);
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.scene != scene || old.look != look;
}

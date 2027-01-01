/// The animated intro shown over the app as it starts.
///
/// What Holdfast is for, in six seconds ([IntroScenePainter]): the lights of
/// the internet go out over the Earth, people report what they see, and it all
/// comes together in the mark, which lands in a burst of light. Then the name,
/// and the same in words.
///
/// The system's static splash (flutter_native_splash) shows the same slate
/// background before Flutter starts, so the hand-over is seamless.
///
/// It stays until the person moves on: Continue, a tap anywhere, or any
/// ordinary key, even before the story has finished. A box on it (or the
/// space bar) stops it showing on the next start, and a Settings switch
/// brings it back. Until the tour has been seen it offers that too, so there
/// is one screen to get past on the way in, never two. With reduced motion (or battery saver) the finished
/// frame shows at once. Night vision turns it red, like the rest of the app.
///
/// Behind it, until they have been agreed to, are the terms of use
/// ([TermsPage]), with the intro or without it: nobody gets to the map past them.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../centre/globe/world_outline.dart';
import '../hazards/hazard.dart';
import '../legal/terms_page.dart';
import '../map/scenes/hazard_scene.dart';
import '../platform/feel.dart';
import 'holdfast_mark.dart';
import 'intro_scene.dart';

/// The intro's words. Kept here, plain, so they read the same in the
/// widget and its tests.
abstract final class IntroText {
  static const message = kIsWeb
      ? 'In a browser, Holdfast needs the internet. The app you install keeps working when it goes down.'
      : 'When the internet goes down, Holdfast keeps working with the maps you saved.';
  static const report =
      'See a fire, a flood or a blocked road? Report it to warn people nearby. '
      'With no signal, it goes out later by itself.';
  static const dontShow = "Don't show this again";
  static const continueLabel = 'Continue';
  static const tour = 'Take the tour';
}

class IntroOverlay extends StatefulWidget {
  const IntroOverlay({
    super.key,
    required this.child,
    required this.enabled,
    required this.animate,
    this.nightVision = false,
    this.onDontShowAgain,
    this.offerTour = false,
    this.askTerms = false,
    this.termsAgain = false,
    this.onAgreed,
  });

  /// The app, which builds and loads underneath while the intro plays.
  final Widget child;

  /// Off in Settings: the app shows straight away.
  final bool enabled;

  /// False under reduced motion or battery saver: the finished frame only.
  final bool animate;
  final bool nightVision;

  /// The box was ticked (true) or cleared again (false). It takes effect
  /// on the next start: this time, the intro stays until it is dismissed.
  final ValueChanged<bool>? onDontShowAgain;

  /// Whether there is a tour to offer: until it has been seen.
  final bool offerTour;

  /// Whether the terms of use have yet to be agreed to, read once like
  /// [enabled], and whether earlier ones were.
  final bool askTerms, termsAgain;
  final VoidCallback? onAgreed;

  /// Whether the tour was asked for as the intro closed. Who asks is rebuilt
  /// when it is.
  static bool wantsTour(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_IntroScope>()?.tour ?? false;

  /// Whether the intro, or the terms behind it, is over the app at the moment.
  /// Who asks is rebuilt when it leaves.
  static bool covers(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_IntroScope>()?.showing ?? false;

  @override
  State<IntroOverlay> createState() => _IntroOverlayState();
}

class _IntroScope extends InheritedWidget {
  const _IntroScope({required this.showing, required this.tour, required super.child});
  final bool showing, tour;

  @override
  bool updateShouldNotify(_IntroScope old) => old.showing != showing || old.tour != tour;
}

class _IntroOverlayState extends State<IntroOverlay> with TickerProviderStateMixin {
  static const _seconds = IntroTimes.end;

  final _scroll = ScrollController();
  final _stage = GlobalKey(), _mark = GlobalKey();
  WorldOutline? _world;
  bool _landed = false;

  /// About where the person is: the sun is highest around noon by their clock.
  final _home = DateTime.now().timeZoneOffset.inMinutes / 4;

  late final AnimationController _play = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: (_seconds * 1000).round()),
  );
  late final AnimationController _exit = AnimationController(vsync: this, duration: const Duration(milliseconds: 380));
  bool _dontShowAgain = false;
  bool _tour = false;
  late bool _intro = widget.enabled, _terms = widget.askTerms;

  /// As it was at the start: agreeing changes it, while the page still fades.
  late final _again = widget.termsAgain;
  bool get _showing => _intro || _terms;

  @override
  void initState() {
    super.initState();
    if (!_intro) return;
    HardwareKeyboard.instance.addHandler(_onKey);
    if (!widget.animate) {
      _play.value = 1;
      return;
    }
    WorldOutline.load().then((world) {
      if (mounted) setState(() => _world = world);
    }, onError: (_) {}); // The story works without the land.
    _play.addListener(() {
      if (_landed || _play.value * _seconds < IntroTimes.landing) return;
      _landed = true;
      if (_intro && !_exit.isAnimating) Feel.firm();
    });
    // Start once the first frame is on screen: the app is busy building
    // the map underneath until then, and the opening of the story would
    // be lost to that first, slow frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _intro) _play.forward();
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _play.dispose();
    _exit.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Keys that adjust the device rather than answer the intro.
  static final _volume = {
    LogicalKeyboardKey.audioVolumeUp,
    LogicalKeyboardKey.audioVolumeDown,
    LogicalKeyboardKey.audioVolumeMute,
  };

  /// Space ticks the box; Enter, Escape or any letter continues. Everything
  /// else (Shift, Alt on the way to Alt+Tab) leaves the intro up. No key
  /// gets past it to the map underneath.
  bool _onKey(KeyEvent event) {
    if (!_intro || _volume.contains(event.logicalKey)) return false;
    if (event is! KeyDownEvent) return true;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space) {
      _setDontShowAgain(!_dontShowAgain);
    } else if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.escape ||
        (event.character?.trim().isNotEmpty ?? false)) {
      _dismiss();
    }
    return true;
  }

  void _setDontShowAgain(bool value) {
    setState(() => _dontShowAgain = value);
    widget.onDontShowAgain?.call(value);
  }

  Future<void> _dismiss({bool tour = false}) async {
    if (!_intro || _exit.isAnimating) return;
    HardwareKeyboard.instance.removeHandler(_onKey);
    if (widget.animate) await _exit.forward();
    if (!mounted) return;
    _play.stop();
    _exit.value = 0;
    setState(() {
      _intro = false;
      _tour = tour;
    });
  }

  Future<void> _agree() async {
    if (_exit.isAnimating) return;
    widget.onAgreed?.call();
    if (widget.animate) await _exit.forward();
    if (mounted) setState(() => _terms = false);
  }

  @override
  Widget build(BuildContext context) {
    // The tour is of the map: it waits for the terms.
    final app = _IntroScope(
      showing: _showing,
      tour: _tour && !_showing,
      // No key reaches the map until it can be seen. It then has the keyboard,
      // without a click on it first.
      child: ExcludeFocus(excluding: _showing, child: widget.child),
    );
    if (!_showing) return app;
    return Stack(
      textDirection: TextDirection.ltr,
      children: [
        app,
        // What is underneath is out of reach until this is gone, for a
        // screen reader too. The terms are there from the start, so that the
        // intro leaves onto them and not onto the map.
        if (_terms) _over(_fading(!_intro, TermsPage(onAgree: _agree, again: _again))),
        if (_intro) _over(_story()),
      ],
    );
  }

  Widget _fading(bool leaves, Widget page) =>
      AnimatedBuilder(animation: _exit, builder: (_, child) => Opacity(opacity: leaves ? 1 - _exit.value : 1, child: child), child: page);

  Widget _over(Widget page) => Positioned.fill(
    child: BlockSemantics(
      child: widget.nightVision
          ? ColorFiltered(
              // Red only: keep everything's brightness, drop green and blue.
              colorFilter: const ColorFilter.matrix([
                0.5, 0.4, 0.1, 0, 0, //
                0, 0, 0, 0, 0,
                0, 0, 0, 0, 0,
                0, 0, 0, 1, 0,
              ]),
              child: page,
            )
          : page,
    ),
  );

  Widget _story() => AnimatedBuilder(
      animation: Listenable.merge([_play, _exit]),
      builder: (context, _) => Opacity(
        opacity: 1 - _exit.value,
        child: _IntroFrame(
          t: _play.value * _seconds,
          world: _world,
          home: _home,
          moving: widget.animate,
          dim: widget.nightVision,
          stage: _stage,
          mark: _mark,
          scroll: _scroll,
          onContinue: _dismiss,
          onTour: widget.offerTour ? () => _dismiss(tour: true) : null,
          dontShowAgain: _dontShowAgain,
          onDontShowAgain: _setDontShowAgain,
        ),
      ),
    );
}

/// One frame of the intro at [t] seconds.
class _IntroFrame extends StatelessWidget {
  const _IntroFrame({
    required this.t,
    required this.world,
    required this.home,
    required this.moving,
    required this.dim,
    required this.stage,
    required this.mark,
    required this.scroll,
    required this.onContinue,
    required this.onTour,
    required this.dontShowAgain,
    required this.onDontShowAgain,
  });

  final double t;
  final WorldOutline? world;
  final double home;
  final bool moving;

  /// For eyes that are used to the dark: it lands without the bright flash.
  final bool dim;

  /// The whole intro, and the mark in it.
  final GlobalKey stage, mark;
  final ScrollController scroll;
  final VoidCallback onContinue;
  final VoidCallback? onTour;
  final bool dontShowAgain;
  final ValueChanged<bool> onDontShowAgain;

  Rect? _whereTheMarkIs() {
    final box = mark.currentContext?.findRenderObject(), around = stage.currentContext?.findRenderObject();
    if (box is! RenderBox || around is! RenderBox || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero, ancestor: around) & box.size;
  }

  static const _kinds = [
    HazardType.fire,
    HazardType.flood,
    HazardType.roadBlocked,
    HazardType.powerLines,
    HazardType.crash,
  ];

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    // A small screen or large letters: less picture, so that the words fit.
    final tight = size.height / MediaQuery.textScalerOf(context).scale(1) < 620;
    final markSize = math.min(260.0, math.min(size.width * 0.55, size.height * (tight ? 0.17 : 0.3)));
    const landing = IntroTimes.landing;
    final since = t - landing, landed = since >= 0;
    final progress = MarkProgress(
      contours: beat(t, landing, landing + 1, Curves.easeOut),
      cage: landed ? 1 : 0,
      beacon: landed ? 1 : 0,
      signal: beat(t, landing + 0.2, landing + 0.75),
    );
    // It comes down hard: the mark springs, and the screen shakes a little.
    final spring = landed ? 1 + 0.13 * math.exp(-6 * since) * math.cos(21 * since) : 1.0;
    final shake = landed && since < 0.7 ? 7 * math.exp(-8 * since) * math.sin(40 * since) : 0.0;
    final word = beat(t, landing + 0.1, landing + 0.65);
    final shine = beat(t, landing + 0.6, landing + 1.5, Curves.easeInOut);
    final message = beat(t, landing + 0.6, landing + 1.15);
    final report = beat(t, landing + 0.95, landing + 1.5);
    final controls = beat(t, landing + 1.1, landing + 1.65);

    final bodyStyle = TextStyle(
      fontFamily: 'Barlow',
      fontSize: 16,
      fontWeight: FontWeight.w400,
      height: 1.45,
      color: MarkColors.cage.withValues(alpha: 0.92),
      decoration: TextDecoration.none,
    );

    final story = Semantics(
      label: 'Holdfast. ${IntroText.message} ${IntroText.report}',
      excludeSemantics: true,
      child: Center(
        child: SingleChildScrollView(
          controller: scroll,
          padding: EdgeInsets.symmetric(horizontal: 28, vertical: tight ? 8 : 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: _IntroControls.sideBySide(context) ? 700 : 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  key: mark,
                  dimension: markSize,
                  child: Transform.scale(
                    scale: spring,
                    child: HoldfastMark(size: markSize, progress: progress, layers: MarkLayers.splash),
                  ),
                ),
                SizedBox(height: tight ? 6 : 14),
                // The name comes down from in front of the screen, and a light
                // runs over it.
                Opacity(
                  opacity: word,
                  child: Transform.scale(
                    scale: 1 + 0.7 * (1 - word),
                    child: ShaderMask(
                      blendMode: BlendMode.srcIn,
                      shaderCallback: (bounds) => LinearGradient(
                        begin: Alignment(-3.4 + 4.8 * shine, -0.4),
                        end: Alignment(-1.4 + 4.8 * shine, 0.4),
                        colors: const [
                          MarkColors.cage,
                          MarkColors.beacon,
                          Colors.white,
                          MarkColors.beacon,
                          MarkColors.cage,
                        ],
                        stops: const [0, 0.3, 0.5, 0.7, 1],
                      ).createShader(bounds),
                      child: Text(
                        'HOLDFAST',
                        style: TextStyle(
                          fontFamily: 'Barlow Condensed',
                          fontWeight: FontWeight.w700,
                          fontSize: tight ? 34 : 44,
                          letterSpacing: 4,
                          color: MarkColors.cage,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(height: tight ? 6 : 14),
                _Reveal(
                  value: message,
                  child: Text(IntroText.message, textAlign: TextAlign.center, style: bodyStyle),
                ),
                SizedBox(height: tight ? 6 : 14),
                RepaintBoundary(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (i, kind) in _kinds.indexed)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          child: Transform.scale(
                            scale: beat(t, landing + 0.8 + 0.09 * i, landing + 1.2 + 0.09 * i, Curves.easeOutBack),
                            child: HazardScene(kind, size: tight ? 28 : 36, moving: moving, phase: i * 0.19),
                          ),
                        ),
                    ],
                  ),
                ),
                SizedBox(height: tight ? 6 : 10),
                _Reveal(
                  value: report,
                  child: Text(
                    IntroText.report,
                    textAlign: TextAlign.center,
                    style: bodyStyle.copyWith(color: MarkColors.beacon),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    // Material: the box and the button draw their ink on it.
    return Material(
      color: MarkColors.slate,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true, // Continue says the same, by name
        onTap: onContinue,
        child: Stack(
          key: stage,
          children: [
            Positioned.fill(
              // Apart from the little hazards, that keep moving when all
              // of this is at rest.
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: IntroScenePainter(
                    t: t,
                    world: world,
                    mark: _whereTheMarkIs,
                    home: home,
                    dim: dim,
                    repaint: scroll,
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Transform.translate(
                offset: Offset(0, shake),
                child: Column(
                  children: [
                    Expanded(child: story),
                    // Outside the scrolling story, so they are on screen
                    // however small the screen or large the text.
                    _Reveal(
                      value: controls,
                      // Until they can be seen, a tap there continues like
                      // a tap anywhere else.
                      child: IgnorePointer(
                        ignoring: controls < 0.5,
                        child: _IntroControls(
                          dontShowAgain: dontShowAgain,
                          onDontShowAgain: onDontShowAgain,
                          onContinue: onContinue,
                          onTour: onTour,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The box that stops the intro showing again, and the way on.
class _IntroControls extends StatelessWidget {
  const _IntroControls({
    required this.dontShowAgain,
    required this.onDontShowAgain,
    required this.onContinue,
    this.onTour,
  });

  final bool dontShowAgain;
  final ValueChanged<bool> onDontShowAgain;
  final VoidCallback onContinue;
  final VoidCallback? onTour;

  static const _buttonText = TextStyle(fontFamily: 'Barlow', fontSize: 17, fontWeight: FontWeight.w600);

  /// A phone on its side has more room next to each other than above, unless
  /// the letters are so large that everything would wrap.
  static bool sideBySide(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.height < 480 && size.width / MediaQuery.textScalerOf(context).scale(1) >= 560;
  }

  @override
  Widget build(BuildContext context) {
    // The whole row ticks the box, so a near miss doesn't land on the screen
    // behind it and close the intro.
    final box = CheckboxListTile(
      value: dontShowAgain,
      onChanged: (value) => onDontShowAgain(value ?? false),
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: EdgeInsets.zero,
      activeColor: MarkColors.beacon,
      checkColor: MarkColors.slate,
      side: BorderSide(color: MarkColors.cage.withValues(alpha: 0.8), width: 2),
      title: const Text(IntroText.dontShow, style: TextStyle(fontSize: 16, color: MarkColors.cage)),
      subtitle: Text(
        'You can turn it back on in Settings.',
        style: TextStyle(fontSize: 14, color: MarkColors.cage.withValues(alpha: 0.8)),
      ),
    );
    final buttons = Row(
      children: [
        if (onTour != null) ...[
          Expanded(
            child: OutlinedButton(
              onPressed: onTour,
              style: OutlinedButton.styleFrom(
                foregroundColor: MarkColors.cage,
                side: BorderSide(color: MarkColors.cage.withValues(alpha: 0.6), width: 2),
                minimumSize: const Size.fromHeight(52),
                textStyle: _buttonText,
              ),
              child: const Text(IntroText.tour, textAlign: TextAlign.center),
            ),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: FilledButton(
            onPressed: onContinue,
            style: FilledButton.styleFrom(
              backgroundColor: MarkColors.beacon,
              foregroundColor: MarkColors.slate,
              minimumSize: const Size.fromHeight(52),
              textStyle: _buttonText,
            ),
            child: const Text(IntroText.continueLabel),
          ),
        ),
      ],
    );
    final beside = sideBySide(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(28, 4, 28, beside ? 8 : 20),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: beside ? 760 : 440),
        child: beside
            ? Row(
                children: [
                  Expanded(child: box),
                  const SizedBox(width: 16),
                  Expanded(child: buttons),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [box, const SizedBox(height: 8), buttons],
              ),
      ),
    );
  }
}

/// Fades a paragraph in while it rises a few pixels.
class _Reveal extends StatelessWidget {
  const _Reveal({required this.value, required this.child});
  final double value;
  final Widget child;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: value,
    child: Transform.translate(offset: Offset(0, 10 * (1 - value)), child: child),
  );
}

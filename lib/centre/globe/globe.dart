/// The globe as a widget: draws itself, turns under the pointer, and says
/// what was pointed at and clicked.
library;

import 'dart:async';
import 'dart:ui' as ui show Image;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:material_ui/material_ui.dart';

import '../../theme/motion.dart';
import '../sea_currents.dart';
import '../world_event.dart';
import 'globe_controller.dart';
import 'globe_look.dart';
import 'globe_painter.dart';
import 'world_outline.dart';

class Globe extends StatefulWidget {
  const Globe({
    super.key,
    required this.controller,
    required this.events,
    required this.time,
    this.gliding,
    this.layers = const GlobeLayers(),
    this.ice,
    this.currents,
    this.spot,
    this.selected,
    this.covered = 0,
    this.under = const [],
    this.spoken = 'They are in the lists beside it too.',
    this.onSelect,
    this.onPlace,
    this.onDive,
    this.outline,
  });

  final GlobeController controller;

  /// What is on it, the most important first.
  final List<WorldEvent> events;

  /// The moment it shows.
  final DateTime time;

  /// One it has moved on to since, if not null.
  final ValueListenable<DateTime?>? gliding;
  final GlobeLayers layers;

  /// The ice on the sea, if it is known: the whole world, Greenwich in the
  /// middle, white for ice.
  final ui.Image? ice;

  /// How the sea flows, if it is known, and where in it somebody asked.
  final SeaCurrents? currents;
  final LatLng? spot;
  final String? selected;

  /// How much of the bottom is under something else.
  final double covered;

  /// Where buttons lie over it.
  final List<Rect> under;

  /// Where else the events are, for who can't see it.
  final String spoken;

  /// An event was clicked, or the world beside them (null).
  final ValueChanged<WorldEvent?>? onSelect;

  /// Where that was, when it was the world beside them.
  final void Function(LatLng at, {required bool isLand})? onPlace;

  /// Closer than the globe goes was asked for: this is where the map takes
  /// over.
  final ValueChanged<LatLng>? onDive;

  /// For tests; the bundled one otherwise.
  final WorldOutline? outline;

  @override
  State<Globe> createState() => _GlobeState();
}

class _GlobeState extends State<Globe> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);

  /// Paints again without building again.
  final _frame = _Beat();
  GlobeArtist? _artist;
  Duration _last = Duration.zero;

  /// Runs while nothing but the pictures moves, in place of the ticker: that
  /// asks for every frame of the screen, and so for twice the battery.
  Timer? _nap;
  double _seconds = 0, _owed = 0, _selectedAt = -10;
  String? _hovered;
  double _pinch = 1;

  /// How much further two fingers have gone than the globe comes closer.
  double _beyond = 1;

  /// How far past the closest the wheel has gone.
  int _past = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_wake);
    widget.gliding?.addListener(_glide);
    final outline = widget.outline;
    if (outline != null) {
      _artist = GlobeArtist(outline);
    } else {
      unawaited(
        WorldOutline.load().then((world) {
          if (mounted) setState(() => _artist = GlobeArtist(world));
        }),
      );
    }
  }

  /// Starts or stops all movement, as the settings have it.
  void _move(bool moving) {
    final controller = widget.controller, was = controller.moving;
    controller.moving = moving;
    if (moving) {
      if (_nap == null) _run();
    } else {
      _nap?.cancel();
      _nap = null;
      _ticker.stop();
      // Not while building: whoever listens would build again.
      if (was) SchedulerBinding.instance.addPostFrameCallback((_) => mounted ? controller.settle() : null);
    }
  }

  @override
  void didUpdateWidget(Globe old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_wake);
      widget.controller.addListener(_wake);
    }
    if (old.gliding != widget.gliding) {
      old.gliding?.removeListener(_glide);
      widget.gliding?.addListener(_glide);
    }
    if (old.selected != widget.selected) _selectedAt = _seconds;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_wake);
    widget.gliding?.removeListener(_glide);
    _nap?.cancel();
    _ticker.dispose();
    _artist?.dispose();
    _frame.dispose();
    super.dispose();
  }

  /// Somebody took hold of it, or it was sent somewhere.
  void _wake() {
    if (_nap != null) _run();
    _frame.beat();
  }

  void _glide() => _frame.beat();

  void _run() {
    _nap?.cancel();
    _nap = null;
    if (!_ticker.isActive) unawaited(_ticker.start());
  }

  void _tick(Duration _) {
    final now = SchedulerBinding.instance.currentFrameTimeStamp;
    // Back from being out of sight for a while is not a jump in time.
    final step = ((now - _last).inMicroseconds / 1e6).clamp(0.0, 0.1);
    _last = now;
    _seconds += step;
    _owed += step;
    // Turning takes every frame. The pictures alone do with thirty a second.
    final turning = widget.controller.advance(step);
    if (turning || _owed > 1 / 32) {
      _owed = 0;
      _frame.beat();
    }
    if (turning) return;
    _ticker.stop();
    _nap = Timer(const Duration(milliseconds: 25), _run);
  }

  void _point(Offset? at) {
    final id = at == null ? null : _artist?.eventAt(at)?.event.id;
    if (id != _hovered) setState(() => _hovered = id);
  }

  /// On to the map, at what is under [at].
  void _dive(Offset at) {
    final place = widget.controller.view(context.size!, covered: widget.covered).placeAt(at);
    if (place != null) widget.onDive?.call(place);
  }

  void _wheel(PointerSignalEvent signal) {
    if (signal is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(signal, (event) {
      final by = (event as PointerScrollEvent).scrollDelta.dy, controller = widget.controller;
      if (by < 0 && controller.zoom > GlobeController.maxZoom * 0.99) {
        // Not by the last notch of a long turn of the wheel: three more.
        if (++_past < 3) return;
        _past = 0;
        return _dive(event.localPosition);
      }
      _past = 0;
      controller.zoomBy(by < 0 ? 1.18 : 1 / 1.18, at: event.localPosition);
    });
  }

  @override
  Widget build(BuildContext context) {
    final artist = _artist, controller = widget.controller, moving = Motion.enabled(context);
    _move(moving);
    return Semantics(
      label: 'Globe with ${widget.events.length} events. ${widget.spoken}',
      child: Listener(
        onPointerSignal: _wheel,
        onPointerDown: (_) => controller.hold(),
        child: MouseRegion(
          cursor: _hovered == null ? SystemMouseCursors.grab : SystemMouseCursors.click,
          onHover: (e) => _point(e.localPosition),
          onExit: (_) => _point(null),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onScaleStart: (_) => _pinch = _beyond = 1,
            onScaleUpdate: (d) {
              controller.drag(d.focalPointDelta);
              if (d.pointerCount > 1) {
                final by = d.scale / _pinch;
                _pinch = d.scale;
                if (controller.zoom < GlobeController.maxZoom * 0.99 || by < 1) {
                  controller.zoomBy(by, at: d.localFocalPoint);
                } else if (_beyond < 1.5 && (_beyond *= by) >= 1.5) {
                  _dive(d.localFocalPoint);
                }
              }
            },
            onScaleEnd: (d) => controller.release(d.velocity.pixelsPerSecond),
            onTapUp: (d) {
              final slack = d.kind == PointerDeviceKind.touch ? 14.0 : 6.0;
              final event = artist?.eventAt(d.localPosition, slack: slack)?.event;
              widget.onSelect?.call(event);
              if (event != null) return;
              final place = controller.view(context.size!, covered: widget.covered).placeAt(d.localPosition);
              if (place != null) widget.onPlace?.call(place, isLand: artist?.world.isLand(place.longitude, place.latitude) ?? true);
            },
            child: RepaintBoundary(
              child: CustomPaint(
                size: Size.infinite,
                painter: artist == null
                    ? null
                    : _GlobePainter(
                        _frame,
                        artist,
                        this,
                        GlobeLook.of(context),
                        moving,
                        MediaQuery.devicePixelRatioOf(context),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Beat extends ChangeNotifier {
  void beat() => notifyListeners();
}

class _GlobePainter extends CustomPainter {
  _GlobePainter(Listenable beat, this.artist, this.state, this.look, this.moving, this.pixelRatio)
    : super(repaint: beat);

  final GlobeArtist artist;
  final _GlobeState state;
  final GlobeLook look;
  final bool moving;
  final double pixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    final globe = state.widget;
    artist.paint(
      canvas,
      GlobeFrame(
        view: globe.controller.view(size, covered: globe.covered),
        look: look,
        layers: globe.layers,
        ice: globe.ice,
        currents: globe.currents,
        spot: globe.spot,
        events: globe.events,
        time: globe.gliding?.value ?? globe.time,
        seconds: state._seconds,
        moving: moving,
        pixelRatio: pixelRatio,
        under: globe.under,
        selected: globe.selected,
        selectedFor: state._seconds - state._selectedAt,
        hovered: state._hovered,
      ),
    );
  }

  /// It draws what the widget has now, which is only ever new after a build.
  @override
  bool shouldRepaint(_GlobePainter old) => true;
}

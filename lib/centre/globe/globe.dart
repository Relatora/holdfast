/// The globe as a widget: draws itself, turns under the pointer, and says
/// what was pointed at and clicked.
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:material_ui/material_ui.dart';

import '../../theme/motion.dart';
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
    this.layers = const GlobeLayers(),
    this.selected,
    this.covered = 0,
    this.onSelect,
    this.onDive,
    this.outline,
  });

  final GlobeController controller;

  /// What is on it, the most important first.
  final List<WorldEvent> events;

  /// The moment it shows.
  final DateTime time;
  final GlobeLayers layers;
  final String? selected;

  /// How much of the bottom is under something else.
  final double covered;

  /// An event was clicked, or the world beside them (null).
  final ValueChanged<WorldEvent?>? onSelect;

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
  double _seconds = 0, _owed = 0, _selectedAt = -10;
  String? _hovered;
  double _pinch = 1;

  /// How far past the closest the wheel has gone.
  int _past = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_wake);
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
      if (!_ticker.isActive) {
        _last = Duration.zero;
        unawaited(_ticker.start());
      }
    } else {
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
    if (old.selected != widget.selected) _selectedAt = _seconds;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_wake);
    _ticker.dispose();
    _artist?.dispose();
    _frame.dispose();
    super.dispose();
  }

  void _wake() => _frame.beat();

  void _tick(Duration elapsed) {
    // Back from being out of sight for a while is not a jump in time.
    final step = ((elapsed - _last).inMicroseconds / 1e6).clamp(0.0, 0.1);
    _last = elapsed;
    _seconds += step;
    _owed += step;
    // Turning takes every frame. The pictures alone do with thirty a second.
    if (widget.controller.advance(step) || _owed > 1 / 32) {
      _owed = 0;
      _frame.beat();
    }
  }

  void _point(Offset? at) {
    final id = at == null ? null : _artist?.eventAt(at)?.event.id;
    if (id != _hovered) setState(() => _hovered = id);
  }

  void _wheel(PointerSignalEvent signal) {
    if (signal is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(signal, (event) {
      final by = (event as PointerScrollEvent).scrollDelta.dy, controller = widget.controller;
      if (by < 0 && controller.zoom > GlobeController.maxZoom * 0.99) {
        // Not by the last notch of a long turn of the wheel: three more.
        if (++_past < 3) return;
        _past = 0;
        final place = controller.view(context.size!, covered: widget.covered).placeAt(event.localPosition);
        if (place != null) widget.onDive?.call(place);
        return;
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
      label: 'Globe with ${widget.events.length} events. They are in the lists beside it too.',
      child: Listener(
        onPointerSignal: _wheel,
        onPointerDown: (_) => controller.hold(),
        child: MouseRegion(
          cursor: _hovered == null ? SystemMouseCursors.grab : SystemMouseCursors.click,
          onHover: (e) => _point(e.localPosition),
          onExit: (_) => _point(null),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onScaleStart: (_) => _pinch = 1,
            onScaleUpdate: (d) {
              controller.drag(d.focalPointDelta);
              if (d.pointerCount > 1) {
                controller.zoomBy(d.scale / _pinch, at: d.localFocalPoint);
                _pinch = d.scale;
              }
            },
            onScaleEnd: (d) => controller.release(d.velocity.pixelsPerSecond),
            onTapUp: (d) {
              final slack = d.kind == PointerDeviceKind.touch ? 14.0 : 6.0;
              widget.onSelect?.call(artist?.eventAt(d.localPosition, slack: slack)?.event);
            },
            child: RepaintBoundary(
              child: CustomPaint(
                size: Size.infinite,
                painter: artist == null
                    ? null
                    : _GlobePainter(_frame, artist, this, GlobeLook.of(context), moving),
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
  _GlobePainter(Listenable beat, this.artist, this.state, this.look, this.moving) : super(repaint: beat);

  final GlobeArtist artist;
  final _GlobeState state;
  final GlobeLook look;
  final bool moving;

  @override
  void paint(Canvas canvas, Size size) {
    final globe = state.widget;
    artist.paint(
      canvas,
      GlobeFrame(
        view: globe.controller.view(size, covered: globe.covered),
        look: look,
        layers: globe.layers,
        events: globe.events,
        time: globe.time,
        seconds: state._seconds,
        moving: moving,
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

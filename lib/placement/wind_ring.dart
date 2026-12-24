import 'dart:math' as math;

import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../hazards/hazard_details.dart';
import '../platform/feel.dart';
import '../theme/app_theme.dart';

/// The strongest wind the ring reaches. Anything above can be typed in the
/// details; nobody judges a storm to the kilometre by looking at a tree.
const ringMaxKmh = 50.0;
const _ringMinKmh = 4.0;

/// How wind turns into a place on the ring and back: the direction it comes
/// from is the angle, and further out is stronger. Plain sums, so the drag
/// can be tested without a map.
class RingScale {
  const RingScale({required this.inner, required this.outer});

  /// The most ring that fits in [room] pixels around the pin.
  factory RingScale.within(double room) {
    final outer = room.clamp(70.0, 146.0);
    return RingScale(inner: math.min(88, outer * 0.58), outer: outer);
  }

  final double inner, outer;

  double radiusOf(double kmh) => inner + (kmh.clamp(0, ringMaxKmh) / ringMaxKmh) * (outer - inner);

  Offset handleOf(double from, double kmh) {
    final a = from * math.pi / 180, r = radiusOf(kmh);
    return Offset(math.sin(a) * r, -math.cos(a) * r);
  }

  /// The wind for a finger at [point], measured from the pin.
  ({double from, double kmh}) windAt(Offset point) => (
    from: (math.atan2(point.dx, -point.dy) * 180 / math.pi + 360) % 360,
    kmh: ((point.distance - inner) / (outer - inner) * ringMaxKmh).clamp(_ringMinKmh, ringMaxKmh).toDouble(),
  );
}

/// The wind around the pin: a ring with a handle on the side the wind comes
/// from. Turn it to match a flag, pull it out for a stronger wind.
///
/// Only the handle takes the finger; everywhere else the map still moves.
/// With a keyboard, Left and Right turn it and Up and Down change the
/// strength.
class WindRing extends StatefulWidget {
  const WindRing({
    super.key,
    required this.wind,
    required this.scale,
    required this.onTurn,
    required this.ink,
    required this.onInk,
    required this.halo,
  });

  /// Null while nobody knows the wind: the handle then asks for it.
  final Wind? wind;
  final RingScale scale;
  final void Function(double from, double kmh) onTurn;

  /// The ring and handle, what is written on it, and the edge that keeps it
  /// readable over any map.
  final Color ink, onInk, halo;

  /// The box it needs, with the pin's point in the middle.
  static double boxFor(RingScale scale) => (scale.outer + _handle) * 2;
  static const _handle = 26.0;

  @override
  State<WindRing> createState() => _WindRingState();
}

class _WindRingState extends State<WindRing> {
  final _focus = FocusNode(debugLabel: 'wind ring');
  final _box = GlobalKey();
  bool _focused = false;

  double get _from => widget.wind?.fromDegrees ?? 270;
  double get _kmh => widget.wind?.speedKmh ?? 15;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _drag(Offset global) {
    final box = _box.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final wind = widget.scale.windAt(box.globalToLocal(global) - box.size.center(Offset.zero));
    widget.onTurn(wind.from, wind.kmh);
  }

  void _step({double turn = 0, double stronger = 0}) =>
      widget.onTurn((_from + turn + 360) % 360, (_kmh + stronger).clamp(_ringMinKmh, ringMaxKmh).toDouble());

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
        _step(turn: -5);
      case LogicalKeyboardKey.arrowRight:
        _step(turn: 5);
      case LogicalKeyboardKey.arrowUp:
        _step(stronger: 2);
      case LogicalKeyboardKey.arrowDown:
        _step(stronger: -2);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final size = WindRing.boxFor(widget.scale);
    final wind = widget.wind;
    final handle = widget.scale.handleOf(_from, _kmh);
    return SizedBox.square(
      key: _box,
      dimension: size,
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _RingPainter(handle: handle, known: wind != null, ink: widget.ink, halo: widget.halo),
              ),
            ),
          ),
          Positioned(
            left: size / 2 + handle.dx - 30,
            top: size / 2 + handle.dy - 30,
            width: 60,
            height: 60,
            child: Semantics(
              slider: true,
              label: 'Wind',
              value: wind == null ? 'not set' : 'from ${wind.fromCompass}, ${wind.speedKmh.round()} kilometres an hour',
              increasedValue: '${(_kmh + 2).round()} kilometres an hour',
              decreasedValue: '${(_kmh - 2).round()} kilometres an hour',
              onIncrease: () => _step(stronger: 2),
              onDecrease: () => _step(stronger: -2),
              customSemanticsActions: {
                const CustomSemanticsAction(label: 'Turn clockwise'): () => _step(turn: 45),
                const CustomSemanticsAction(label: 'Turn anticlockwise'): () => _step(turn: -45),
              },
              child: Focus(
                focusNode: _focus,
                onKeyEvent: _onKey,
                onFocusChange: (on) => setState(() => _focused = on),
                child: MouseRegion(
                  cursor: SystemMouseCursors.grab,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _focus.requestFocus,
                    onPanStart: (d) {
                      _focus.requestFocus();
                      Feel.tick();
                    },
                    onPanUpdate: (d) => _drag(d.globalPosition),
                    child: Center(
                      child: ExcludeSemantics(
                        child: Container(
                          width: _focused ? 54 : 48,
                          height: _focused ? 54 : 48,
                          decoration: BoxDecoration(
                            color: widget.ink,
                            shape: BoxShape.circle,
                            border: Border.all(color: widget.halo, width: _focused ? 4 : 2),
                          ),
                          child: Center(
                            child: wind == null
                                ? Icon(Icons.air_rounded, size: 26, color: widget.onInk)
                                : Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '${wind.speedKmh.round()}',
                                        textScaler: TextScaler.noScaling,
                                        style: TextStyle(
                                          fontFamily: AppTheme.displayFamily,
                                          color: widget.onInk,
                                          fontSize: 21,
                                          height: 1,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        'km/h',
                                        textScaler: TextScaler.noScaling,
                                        style: TextStyle(color: widget.onInk, fontSize: 11, height: 1),
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                      ),
                    ),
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

/// The ring itself, with an arrow from the handle towards the pin: the way
/// the wind is going.
class _RingPainter extends CustomPainter {
  const _RingPainter({required this.handle, required this.known, required this.ink, required this.halo});

  final Offset handle;
  final bool known;
  final Color ink, halo;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final radius = handle.distance;
    Paint stroke(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;

    void ring(Paint paint) {
      if (known) {
        canvas.drawCircle(centre, radius, paint);
        return;
      }
      // Dashed until the wind is known.
      const dashes = 40;
      final box = Rect.fromCircle(center: centre, radius: radius);
      for (var i = 0; i < dashes; i++) {
        canvas.drawArc(box, i * 2 * math.pi / dashes, math.pi / dashes, false, paint);
      }
    }

    ring(stroke(halo.withValues(alpha: 0.7), 5));
    ring(stroke(ink, 2.5));
    if (!known) return;

    final inward = -handle / radius;
    final side = Offset(-inward.dy, inward.dx);
    final from = centre + handle + inward * 30;
    final tip = centre + handle + inward * (radius - 34).clamp(36, radius);
    final arrow = Path()
      ..moveTo(from.dx, from.dy)
      ..lineTo(tip.dx, tip.dy)
      ..moveTo((tip - inward * 11 + side * 8).dx, (tip - inward * 11 + side * 8).dy)
      ..lineTo(tip.dx, tip.dy)
      ..lineTo((tip - inward * 11 - side * 8).dx, (tip - inward * 11 - side * 8).dy);
    canvas
      ..drawPath(arrow, stroke(halo.withValues(alpha: 0.7), 6))
      ..drawPath(arrow, stroke(ink, 3));
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.handle != handle || old.known != known || old.ink != ink || old.halo != halo;
}

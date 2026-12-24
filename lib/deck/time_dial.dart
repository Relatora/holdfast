import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../platform/feel.dart';
import '../theme/holdfast_colors.dart';

/// What a stretch of the dial means.
enum DialTone { clear, soon, now }

class DialSegment {
  const DialSegment(this.from, this.to, this.tone);

  /// Both 0 to 1, along the dial.
  final double from, to;
  final DialTone tone;
}

/// What the handle looks like.
enum DialKnob { sun, moon, arrow }

/// The curved horizon on top of the panel, with a sun to drag along it.
///
/// It is a slider bent round the edge of the earth. On the map it runs over
/// the next six hours: pull the sun to an hour and the map, the sentence and
/// the panel's colour all move to it. While driving it is the trip instead.
/// The rim shows ahead of time where the colour changes.
///
/// To a screen reader and a keyboard it is an ordinary slider.
class TimeDial extends StatefulWidget {
  const TimeDial({
    super.key,
    required this.value,
    required this.onChanged,
    required this.segments,
    required this.ticks,
    required this.field,
    required this.label,
    required this.valueText,
    this.knob = DialKnob.sun,
    this.dots = const [],
    this.onChangeStart,
    this.onChangeEnd,
  });

  /// 0 at the left end, 1 at the right.
  final double value;

  /// Null for a dial that only shows.
  final ValueChanged<double>? onChanged;
  final VoidCallback? onChangeStart, onChangeEnd;

  final List<DialSegment> segments;
  final List<(double, String)> ticks;

  /// Small marks on the rim: the turns of a trip.
  final List<double> dots;

  /// The panel's colour, which the dial rises out of.
  final Color field;
  final DialKnob knob;

  /// For screen readers: "Time", and what a value reads as.
  final String label;
  final String Function(double value) valueText;

  /// Its height for a panel [width] wide.
  static double heightFor(double width) => (_bottom - 1) * width / _width;

  /// The room above the rim that the sun stands out into.
  static double headroomFor(double width) => _top * width / _width;

  /// The rim's radius, as a share of the panel's width.
  static const roundness = _radius / _width;

  @override
  State<TimeDial> createState() => _TimeDialState();
}

// The dial is drawn 390 wide and scaled to fit. The rim is an arc of a
// circle far below the screen, 24 degrees of it either side of the middle.
const _width = 390.0, _bottom = 102.0, _top = 10.0;
const _radius = 391.6, _half = 24.0;

double _angleAt(double u) => (-_half + 2 * _half * u) * math.pi / 180;

Offset _onArc(double u, double radius) {
  final a = _angleAt(u);
  return Offset(_width / 2 + radius * math.sin(a), _top + _radius - radius * math.cos(a));
}

class _TimeDialState extends State<TimeDial> {
  bool _focused = false;

  double _valueAt(Offset local, double width) {
    final x = local.dx * _width / width - _width / 2;
    final angle = math.asin((x / (_radius - 18)).clamp(-1.0, 1.0)) * 180 / math.pi;
    return ((angle + _half) / (2 * _half)).clamp(0.0, 1.0);
  }

  void _set(double value) {
    final v = value.clamp(0.0, 1.0);
    // A tick under the finger as the sun passes each hour mark.
    for (final (at, _) in widget.ticks) {
      if ((widget.value < at) != (v < at)) Feel.tick();
    }
    widget.onChanged?.call(v);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || widget.onChanged == null) return KeyEventResult.ignored;
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.arrowUp => 0.02,
      LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.arrowDown => -0.02,
      LogicalKeyboardKey.home => -1.0,
      LogicalKeyboardKey.end => 1.0,
      _ => null,
    };
    if (step == null) return KeyEventResult.ignored;
    _set(widget.value + step);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final colors = HoldfastColors.of(context);
    final enabled = widget.onChanged != null;
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        return Semantics(
          slider: true,
          enabled: enabled,
          label: widget.label,
          value: widget.valueText(widget.value),
          increasedValue: widget.valueText(math.min(1, widget.value + 0.05)),
          decreasedValue: widget.valueText(math.max(0, widget.value - 0.05)),
          onIncrease: enabled ? () => _set(widget.value + 0.05) : null,
          onDecrease: enabled ? () => _set(widget.value - 0.05) : null,
          excludeSemantics: true,
          child: Focus(
            canRequestFocus: enabled,
            onKeyEvent: _onKey,
            onFocusChange: (v) => setState(() => _focused = v),
            child: MouseRegion(
              cursor: enabled ? SystemMouseCursors.resizeLeftRight : MouseCursor.defer,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                // From the first touch, not once a drag is recognised: the
                // sun should be under the finger straight away.
                onHorizontalDragDown: enabled
                    ? (d) {
                        widget.onChangeStart?.call();
                        _set(_valueAt(d.localPosition, width));
                      }
                    : null,
                onHorizontalDragUpdate: enabled ? (d) => _set(_valueAt(d.localPosition, width)) : null,
                onHorizontalDragEnd: enabled ? (_) => widget.onChangeEnd?.call() : null,
                onHorizontalDragCancel: enabled ? widget.onChangeEnd : null,
                child: CustomPaint(
                  size: Size(width, TimeDial.heightFor(width)),
                  painter: _DialPainter(
                    value: widget.value,
                    segments: widget.segments,
                    ticks: widget.ticks,
                    dots: widget.dots,
                    field: widget.field,
                    knob: widget.knob,
                    colors: colors,
                    focused: _focused && enabled,
                    textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.25),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DialPainter extends CustomPainter {
  const _DialPainter({
    required this.value,
    required this.segments,
    required this.ticks,
    required this.dots,
    required this.field,
    required this.knob,
    required this.colors,
    required this.focused,
    required this.textScaler,
  });

  final double value;
  final List<DialSegment> segments;
  final List<(double, String)> ticks;
  final List<double> dots;
  final Color field;
  final DialKnob knob;
  final HoldfastColors colors;
  final bool focused;
  final TextScaler textScaler;

  bool get _night => colors.onField == HoldfastColors.night.onField;

  Color _tone(DialTone tone) => switch (tone) {
    DialTone.clear =>
      _night
          ? const Color(0xFF5E0E00)
          : colors.chrome.computeLuminance() > 0.5
          ? const Color(0xFF3FAE7E)
          : colors.clear,
    DialTone.soon => _night ? const Color(0xFFA31600) : colors.soon,
    DialTone.now => _night ? const Color(0xFFFF2200) : const Color(0xFFFF6F52),
  };

  Path _arc(double from, double to, double radius) => Path()
    ..addArc(
      Rect.fromCircle(center: const Offset(_width / 2, _top + _radius), radius: radius),
      _angleAt(from) - math.pi / 2,
      _angleAt(to) - _angleAt(from),
    );

  Path _under(double radius) => _arc(-0.13, 1.13, radius)
    ..lineTo(_width + 2, _bottom + 2)
    ..lineTo(-2, _bottom + 2)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset(0, -30) & Size(size.width, size.height + 30));
    canvas.scale(size.width / _width);
    canvas.drawPath(_under(_radius), Paint()..color = colors.chrome);
    canvas.drawPath(_under(_radius - 36), Paint()..color = field);
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..strokeCap = StrokeCap.round;
    for (final s in segments) {
      if (s.to > s.from) canvas.drawPath(_arc(s.from, s.to, _radius - 2), rim..color = _tone(s.tone));
    }
    for (final at in dots) {
      final p = _onArc(at, _radius - 2);
      canvas.drawCircle(p, 6, Paint()..color = colors.onChrome);
      canvas.drawCircle(p, 4, Paint()..color = colors.chrome);
    }
    for (final (at, label) in ticks) {
      // The sun covers the label it stands on.
      if ((at - value).abs() < 0.085) continue;
      final text = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(fontFamily: 'Barlow', fontWeight: FontWeight.w600, fontSize: 14.5, color: colors.onChrome),
        ),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
      )..layout();
      final p = _onArc(at, _radius - 21);
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(_angleAt(at));
      text.paint(canvas, Offset(-text.width / 2, -text.height / 2));
      canvas.restore();
      text.dispose();
    }
    _paintKnob(canvas, _onArc(value, _radius - 18));
    canvas.restore();
  }

  void _paintKnob(Canvas canvas, Offset p) {
    final sun = Paint()..color = _night ? const Color(0xFFFF2200) : const Color(0xFFFFD23F);
    canvas.save();
    canvas.translate(p.dx, p.dy);
    switch (knob) {
      case DialKnob.sun:
        canvas.drawCircle(Offset.zero, 28, Paint()..color = colors.chrome);
        canvas.drawCircle(Offset.zero, 16, sun);
        final ray = Paint()
          ..color = sun.color
          ..strokeWidth = 3.5
          ..strokeCap = StrokeCap.round;
        for (var i = 0; i < 12; i++) {
          final d = Offset.fromDirection(i * math.pi / 6);
          canvas.drawLine(d * 20.5, d * 26, ray);
        }
      case DialKnob.moon:
        canvas.drawCircle(Offset.zero, 23, Paint()..color = colors.chrome);
        canvas.drawPath(
          Path.combine(
            PathOperation.difference,
            Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 17.5)),
            Path()..addOval(Rect.fromCircle(center: const Offset(9, -6), radius: 15)),
          ),
          _night ? sun : (Paint()..color = _moonColor),
        );
      case DialKnob.arrow:
        canvas.drawCircle(Offset.zero, 24, Paint()..color = colors.chrome);
        canvas.drawCircle(Offset.zero, 20, sun);
        canvas.drawPath(
          Path()
            ..moveTo(11, 0)
            ..lineTo(-9, -9)
            ..lineTo(-4, 0)
            ..lineTo(-9, 9)
            ..close(),
          Paint()..color = _night ? Colors.black : colors.onField,
        );
    }
    if (focused) {
      canvas.drawCircle(
        Offset.zero,
        30,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = colors.onChrome,
      );
    }
    canvas.restore();
  }

  // A pale moon vanishes on Day's white rim.
  Color get _moonColor => colors.chrome.computeLuminance() > 0.5 ? const Color(0xFF17434F) : const Color(0xFFF2ECD0);

  @override
  bool shouldRepaint(_DialPainter old) =>
      old.value != value ||
      old.field != field ||
      old.knob != knob ||
      old.colors != colors ||
      old.focused != focused ||
      old.textScaler != textScaler ||
      old.segments != segments ||
      old.ticks != ticks ||
      old.dots != dots;
}

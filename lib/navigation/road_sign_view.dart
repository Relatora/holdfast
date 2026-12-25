/// The signs of the road, drawn: the speed limit beside your speed, and the
/// stop signs and traffic lights that stand on the road ahead.
///
/// Each is told by its shape alone. In night vision everything is red, and
/// not everybody tells red from green by day.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../routing/road_signs.dart';
import '../theme/night_filter.dart';

const _white = Color(0xFFFFFFFF), _black = Color(0xFF14171A), _red = Color(0xFFC4122F);

/// The posted speed limit, as it stands beside the road.
class SpeedLimitSign extends StatelessWidget {
  const SpeedLimitSign({super.key, required this.limit, required this.look});
  final SpeedLimit limit;
  final LimitLook look;

  static const size = Size(62, 78);

  @override
  Widget build(BuildContext context) {
    final number = Text(
      '${limit.number}',
      maxLines: 1,
      style: TextStyle(
        fontFamily: 'Barlow Condensed',
        fontSize: look == LimitLook.plate ? 38 : 32,
        height: 1,
        fontWeight: FontWeight.w700,
        color: _black,
      ),
    );
    return Semantics(
      label: 'Speed limit ${limit.number} ${limit.miles ? 'miles' : 'kilometres'} an hour',
      excludeSemantics: true,
      child: MediaQuery.withNoTextScaling(
        child: NightFilter(
          on: isNightVision(context),
          child: switch (look) {
            LimitLook.plate => Material(
              color: _white,
              elevation: 4,
              borderRadius: BorderRadius.circular(9),
              child: Container(
                width: size.width,
                height: size.height,
                margin: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  border: Border.all(color: _black, width: 2),
                  borderRadius: BorderRadius.circular(6),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final word in limit.miles ? const ['SPEED', 'LIMIT'] : const ['MAXIMUM'])
                        Text(
                          word,
                          style: const TextStyle(
                            fontFamily: 'Barlow Condensed',
                            fontSize: 13,
                            height: 1.05,
                            fontWeight: FontWeight.w700,
                            color: _black,
                          ),
                        ),
                      number,
                      if (!limit.miles) const Text('km/h', style: TextStyle(fontSize: 11, height: 1, color: _black)),
                    ],
                  ),
                ),
              ),
            ),
            LimitLook.ring => Material(
              color: _white,
              elevation: 4,
              shape: const CircleBorder(side: BorderSide(color: _red, width: 7)),
              child: SizedBox.square(dimension: 68, child: Center(child: number)),
            ),
          },
        ),
      ),
    );
  }
}

/// A stop sign or a traffic light on its post, to stand on the road.
class RoadSignMarker extends StatelessWidget {
  const RoadSignMarker(this.sign, {super.key});
  final RoadSign sign;

  static const size = Size(34, 52);

  @override
  Widget build(BuildContext context) => Semantics(
    label: sign.label,
    child: NightFilter(
      on: isNightVision(context),
      child: CustomPaint(size: size, painter: _SignPainter(sign)),
    ),
  );
}

class _SignPainter extends CustomPainter {
  const _SignPainter(this.sign);
  final RoadSign sign;

  @override
  void paint(Canvas canvas, Size size) {
    final middle = size.width / 2;
    canvas
      ..drawLine(Offset(middle, size.height), Offset(middle, 24), _line(_white, 6))
      ..drawLine(Offset(middle, size.height), Offset(middle, 24), _line(_black, 3));
    switch (sign) {
      case RoadSign.stop:
        final center = Offset(middle, 17);
        canvas
          ..drawPath(_octagon(center, 17), Paint()..color = _black)
          ..drawPath(_octagon(center, 15.6), Paint()..color = _white)
          ..drawPath(_octagon(center, 13.6), Paint()..color = _red);
        final word = TextPainter(
          text: const TextSpan(
            text: 'STOP',
            style: TextStyle(
              fontFamily: 'Barlow Condensed',
              fontSize: 13,
              height: 1,
              fontWeight: FontWeight.w700,
              color: _white,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        word.paint(canvas, center - Offset(word.width / 2, word.height / 2));
        word.dispose();
      case RoadSign.light:
        final body = RRect.fromRectAndRadius(Rect.fromLTWH(middle - 9, 1, 18, 38), const Radius.circular(6));
        canvas
          ..drawRRect(body.inflate(1.5), Paint()..color = _white)
          ..drawRRect(body, Paint()..color = _black);
        // All three lit: which one is, the app can't know.
        for (final (i, lamp) in const [Color(0xFFFF4B3E), Color(0xFFFFC02E), Color(0xFF3DDC74)].indexed) {
          canvas.drawCircle(Offset(middle, 8.0 + i * 12), 4.6, Paint()..color = lamp);
        }
    }
  }

  static Paint _line(Color color, double width) => Paint()
    ..color = color
    ..strokeWidth = width;

  static Path _octagon(Offset center, double radius) => Path()
    ..addPolygon([
      for (var i = 0; i < 8; i++)
        center + Offset.fromDirection(math.pi / 8 + i * math.pi / 4, radius / math.cos(math.pi / 8)),
    ], true);

  @override
  bool shouldRepaint(_SignPainter old) => old.sign != sign;
}

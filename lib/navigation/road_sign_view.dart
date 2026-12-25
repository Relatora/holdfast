/// The signs of the road, drawn: the speed limit beside your speed, the stop
/// signs, traffic lights and railway crossings that stand on the road ahead,
/// and the large one that warns you of the next.
///
/// Each is told by its shape alone. In night vision everything is red, and
/// not everybody tells red from green by day.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../routing/road_signs.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/night_filter.dart';
import 'road_watch.dart';
import 'route_track.dart' show formatTurnDistance;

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

/// A sign on its post, to stand on the road.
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

/// The stop sign or railway crossing you are about to come to, large: it has
/// to be seen without looking for it. Traffic lights are one quiet line.
class SignWarning extends StatefulWidget {
  const SignWarning(this.ahead, {super.key, this.slim = false});
  final SignAhead ahead;

  /// One line high, for when there is little room.
  final bool slim;

  @override
  State<SignWarning> createState() => _SignWarningState();
}

class _SignWarningState extends State<SignWarning> with SingleTickerProviderStateMixin {
  // It comes up larger than it stays, once.
  late final _pop = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_pop.isAnimating || _pop.isCompleted) return;
    Motion.enabledNow(context) ? _pop.forward() : _pop.value = 1;
  }

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SignAhead(:sign, :meters) = widget.ahead;
    final slim = widget.slim || !sign.warns, near = meters < 15;
    final far = near ? 'Here' : formatTurnDistance(meters);
    final ground = switch (sign) {
      RoadSign.stop => _red,
      RoadSign.rail => const Color(0xFFFFC52E),
      RoadSign.light => const Color(0xFF2B333B),
    };
    final ink = sign == RoadSign.rail ? _black : _white;
    return Semantics(
      label: near ? '${sign.label} here' : '${sign.label} in $far',
      excludeSemantics: true,
      child: NightFilter(
        on: isNightVision(context),
        child: Material(
          color: ground,
          elevation: 4,
          shadowColor: Colors.black54,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: slim ? const EdgeInsets.fromLTRB(10, 4, 16, 4) : const EdgeInsets.fromLTRB(12, 8, 20, 8),
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.2,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ScaleTransition(
                    scale: _pop.drive(
                      TweenSequence([
                        TweenSequenceItem(
                          tween: Tween(begin: 0.4, end: 1.18).chain(CurveTween(curve: Curves.easeOutCubic)),
                          weight: 55,
                        ),
                        TweenSequenceItem(
                          tween: Tween(begin: 1.18, end: 1.0).chain(CurveTween(curve: Curves.easeInOut)),
                          weight: 45,
                        ),
                      ]),
                    ),
                    child: CustomPaint(size: Size.square(slim ? 36 : 64), painter: _SignPainter(sign, post: false)),
                  ),
                  SizedBox(width: slim ? 10 : 14),
                  Flexible(
                    child: Flex(
                      direction: slim ? Axis.horizontal : Axis.vertical,
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: slim ? CrossAxisAlignment.center : CrossAxisAlignment.start,
                      spacing: slim ? 10 : 0,
                      children: [
                        Text(
                          sign.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 17, height: 1.2, fontWeight: FontWeight.w600, color: ink),
                        ),
                        Text(
                          far,
                          maxLines: 1,
                          style: TextStyle(
                            fontFamily: AppTheme.displayFamily,
                            fontSize: slim ? 24 : 34,
                            height: 1,
                            fontWeight: FontWeight.w700,
                            color: ink,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SignPainter extends CustomPainter {
  const _SignPainter(this.sign, {this.post = true});
  final RoadSign sign;

  /// On its post, or else only the sign, filling the space there is.
  final bool post;

  @override
  void paint(Canvas canvas, Size size) {
    if (post) {
      final middle = size.width / 2;
      canvas
        ..drawLine(Offset(middle, size.height), Offset(middle, 24), _line(_white, 6))
        ..drawLine(Offset(middle, size.height), Offset(middle, 24), _line(_black, 3));
      _head(canvas, middle);
    } else {
      canvas
        ..save()
        ..scale(size.width / 37);
      _head(canvas, 18.5);
      canvas.restore();
    }
  }

  void _head(Canvas canvas, double middle) {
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
      case RoadSign.rail:
        // The crossed boards that stand at a railway nearly everywhere.
        canvas
          ..save()
          ..translate(middle, 18);
        for (final (color, width, length) in const [(_black, 13.0, 18.2), (_white, 10.6, 17.0), (_red, 8.4, 15.8), (_white, 4.6, 13.6)]) {
          for (final slope in const [0.62, -0.62]) {
            final end = Offset(math.cos(slope), math.sin(slope)) * length;
            canvas.drawLine(-end, end, _line(color, width));
          }
        }
        canvas.restore();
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
  bool shouldRepaint(_SignPainter old) => old.sign != sign || old.post != post;
}

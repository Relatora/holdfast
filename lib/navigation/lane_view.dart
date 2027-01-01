/// The lanes before a turn as they are painted on the road: the ones to be in
/// bright, with the arrow to follow, and the others faint.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../routing/lanes.dart';
import '../routing/router.dart' show Turn;

class LaneRow extends StatelessWidget {
  const LaneRow(this.lanes, {super.key, required this.color});
  final List<LaneHint> lanes;
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
    label: switch (laneWords(lanes)) {
      final words? => 'Use $words',
      null => 'Lanes',
    },
    // A road with many lanes still fits a narrow sign.
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, lane) in lanes.indexed) ...[
            if (i > 0) CustomPaint(size: const Size(16, 50), painter: _Dashes(color.withValues(alpha: 0.45))),
            CustomPaint(size: const Size(44, 50), painter: LanePainter(lane, color)),
          ],
        ],
      ),
    ),
  );
}

/// The line between two lanes.
class _Dashes extends CustomPainter {
  const _Dashes(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = color
      ..strokeWidth = 2;
    for (var y = 2.0; y < size.height; y += 17) {
      canvas.drawLine(Offset(size.width / 2, y), Offset(size.width / 2, y + 11), pen);
    }
  }

  @override
  bool shouldRepaint(_Dashes old) => old.color != color;
}

class LanePainter extends CustomPainter {
  const LanePainter(this.lane, this.color);
  final LaneHint lane;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..translate((size.width - size.height) / 2, 0)
      ..scale(size.height / 24);
    final arrows = [
      for (final arrow in LaneArrow.all)
        if (lane.arrows & arrow != 0) arrow,
    ];
    // An arrow to one side alone stands in the middle of its lane.
    final sides = {for (final arrow in arrows) _side(arrow)};
    final shift = sides.length == 1 ? -3.0 * sides.single : 0.0;
    canvas.translate(shift, 0);
    // Beside another arrow one to the side leaves lower, clear of its head.
    final low = sides.length > 1;
    // Faint as one picture, or it would show where they cross.
    canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, lane.good ? 0.3 : 0.4));
    for (final arrow in arrows.where((a) => a != lane.take)) {
      _draw(canvas, arrow, color, low: low);
    }
    canvas.restore();
    // The one to follow last, over the others.
    if (lane.good) _draw(canvas, lane.take, color, low: low);
  }

  static int _side(int arrow) => switch (arrow) {
    LaneArrow.through => 0,
    LaneArrow.sharpLeft || LaneArrow.left || LaneArrow.slightLeft || LaneArrow.reverse => -1,
    _ => 1,
  };

  static void _draw(Canvas canvas, int arrow, Color color, {required bool low}) {
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeJoin = StrokeJoin.round;
    const foot = Offset(12, 22);
    final turn = LaneArrow.turnOf(arrow);
    final path = Path()..moveTo(foot.dx, foot.dy);
    final Offset tip;
    final double heading; // from straight up, to the right
    if (turn == Turn.uTurn) {
      path
        ..lineTo(12, 9)
        ..arcToPoint(const Offset(4, 9), radius: const Radius.circular(4), clockwise: false)
        ..lineTo(4, 12);
      tip = const Offset(4, 17);
      heading = math.pi;
    } else {
      heading =
          switch (turn) {
            Turn.sharpLeft => -135,
            Turn.left => -90,
            Turn.slightLeft => -45,
            Turn.slightRight => 45,
            Turn.right => 90,
            Turn.sharpRight => 135,
            _ => 0,
          } *
          math.pi /
          180;
      final way = Offset(math.sin(heading), -math.cos(heading));
      final bend = Offset(12, turn == Turn.straight || !low ? 11 : 15);
      final reach = turn == Turn.straight ? 9.5 : 10.0;
      tip = bend + way * reach;
      path
        ..lineTo(12, bend.dy + 3.5)
        ..quadraticBezierTo(bend.dx, bend.dy, (bend + way * 3.5).dx, (bend + way * 3.5).dy)
        ..lineTo((bend + way * (reach - 4)).dx, (bend + way * (reach - 4)).dy);
    }
    final way = Offset(math.sin(heading), -math.cos(heading)), across = Offset(-way.dy, way.dx);
    final neck = tip - way * 5;
    canvas
      ..drawPath(path, pen)
      ..drawPath(Path()..addPolygon([tip, neck + across * 3.8, neck - across * 3.8], true), Paint()..color = color);
  }

  @override
  bool shouldRepaint(LanePainter old) => old.lane != lane || old.color != color;
}

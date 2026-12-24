import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../deck/answer_deck.dart';
import '../routing/router.dart';
import '../theme/holdfast_colors.dart';
import 'height_tile.dart';
import 'heights.dart';

/// The hills on a way you walk or cycle: how much it climbs, and their
/// outline. Shows nothing until it knows, or when it can't.
class ClimbNote extends StatefulWidget {
  const ClimbNote({super.key, required this.plan});
  final RoutePlan plan;

  @override
  State<ClimbNote> createState() => _ClimbNoteState();
}

class _ClimbNoteState extends State<ClimbNote> {
  Climb? _climb;

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void didUpdateWidget(ClimbNote old) {
    super.didUpdateWidget(old);
    if (!identical(old.plan, widget.plan)) {
      _climb = null;
      _look();
    }
  }

  Future<void> _look() async {
    final plan = widget.plan;
    final climb = await context.read<Heights?>()?.climb(plan.points);
    if (mounted && identical(plan, widget.plan)) setState(() => _climb = climb);
  }

  @override
  Widget build(BuildContext context) {
    final climb = _climb;
    if (climb == null) return const SizedBox.shrink();
    return Row(
      children: [
        Expanded(child: DeckNote(icon: Icons.terrain_rounded, text: '${climb.words}.')),
        if (!climb.flat)
          Padding(
            padding: const EdgeInsets.only(left: 10),
            child: ExcludeSemantics(
              child: CustomPaint(
                size: const Size(96, 26),
                painter: _Outline(climb.heights, HoldfastColors.of(context).onField),
              ),
            ),
          ),
      ],
    );
  }
}

class _Outline extends CustomPainter {
  const _Outline(this.heights, this.color);
  final List<double> heights;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (heights.length < 2) return;
    final low = heights.reduce(math.min), high = heights.reduce(math.max);
    // At least 30 m from bottom to top: a bump shouldn't look like a mountain.
    final range = math.max(high - low, 30.0);
    final line = Path();
    for (final (i, h) in heights.indexed) {
      final x = i / (heights.length - 1) * size.width;
      final y = size.height - 2 - (h - low) / range * (size.height - 4);
      i == 0 ? line.moveTo(x, y) : line.lineTo(x, y);
    }
    final ground = Path.from(line)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(ground, Paint()..color = color.withValues(alpha: 0.18));
    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_Outline old) => old.heights != heights || old.color != color;
}

/// The past week along the bottom: how much began when, and which moment
/// the globe shows. Dragged, or played.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../platform/pointer.dart';
import 'centre_look.dart';
import 'globe/globe_look.dart';
import 'world_event.dart';
import 'world_model.dart';

class WeekLine extends StatelessWidget {
  const WeekLine({super.key, required this.playing, required this.onPlay, required this.onTouch});

  static const height = 84.0;

  final bool playing;
  final VoidCallback onPlay;

  /// The person took hold of it.
  final VoidCallback onTouch;

  @override
  Widget build(BuildContext context) {
    final model = context.watch<WorldModel>(), look = CentreLook.of(context);
    final from = model.from, now = model.now, span = now.difference(from).inMinutes.toDouble();
    double reached() => model.time.difference(from).inMinutes.toDouble().clamp(0.0, span);
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    String when() {
      final local = model.time.toLocal();
      return '${days[local.weekday - 1]} ${local.day}, ${_clock(context, local)}';
    }

    // The hand and the clock go on with the globe; the rest when everybody is
    // told.
    Widget gliding(WidgetBuilder build) =>
        ListenableBuilder(listenable: model.gliding, builder: (context, _) => build(context));
    return Container(
      height: height,
      color: look.slab,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Row(
        children: [
          Tooltip(
            message: '${playing ? 'Pause' : 'Replay the week'}${isDesktop ? ' (Space)' : ''}',
            child: IconButton.filled(
              onPressed: onPlay,
              iconSize: 26,
              constraints: const BoxConstraints.tightFor(width: 46, height: 46),
              style: IconButton.styleFrom(backgroundColor: look.ink, foregroundColor: look.slab),
              icon: Icon(
                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                semanticLabel: playing ? 'Pause' : 'Replay the week',
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: ExcludeSemantics(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _WeekPainter(
                          events: model.all,
                          watches: model.watches,
                          from: from,
                          now: now,
                          at: reached() / math.max(1, span),
                          look: look,
                          globe: GlobeLook.of(context),
                          scale: MediaQuery.textScalerOf(context),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: 34,
                  height: 24,
                  child: SliderTheme(
                    data: SliderThemeData(
                      trackHeight: 3,
                      activeTrackColor: look.ink,
                      inactiveTrackColor: look.line,
                      thumbColor: look.ink,
                      overlayColor: look.ink.withValues(alpha: 0.12),
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                      overlayShape: const RoundSliderOverlayShape(overlayRadius: _WeekPainter.inset),
                      trackShape: const RoundedRectSliderTrackShape(),
                    ),
                    child: gliding(
                      (_) => Slider(
                        max: math.max(1, span),
                        value: reached(),
                        semanticFormatterCallback: (_) => model.isLive ? 'Now' : when(),
                        onChangeStart: (_) => onTouch(),
                        // The last hour is now.
                        onChanged: (v) => model.at = v > span - 60 ? null : from.add(Duration(minutes: v.round())),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 116,
            child: model.isLive
                ? Text('Now', textAlign: TextAlign.right, style: condensed(24, look.ink))
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      gliding((_) => Text(when(), maxLines: 1, style: condensed(18, look.ink))),
                      const SizedBox(height: 2),
                      InkWell(
                        onTap: () {
                          onTouch();
                          model.at = null;
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            'Back to now',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: look.ink,
                              decoration: TextDecoration.underline,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  static String _clock(BuildContext context, DateTime t) => MaterialLocalizations.of(context)
      .formatTimeOfDay(TimeOfDay.fromDateTime(t), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context));
}

/// What began every six hours, stacked by kind, and the days under it.
class _WeekPainter extends CustomPainter {
  _WeekPainter({
    required this.events,
    required this.watches,
    required this.from,
    required this.now,
    required this.at,
    required this.look,
    required this.globe,
    required this.scale,
  });

  final Iterable<WorldEvent> events;
  final bool Function(WorldKind) watches;
  final DateTime from, now;
  final double at;
  final CentreLook look;
  final GlobeLook globe;
  final TextScaler scale;

  /// The slider's track starts this far in.
  static const inset = 14.0;
  static const _hours = 6;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width - 2 * inset, span = now.difference(from).inMinutes;
    if (width <= 0 || span <= 0) return;
    final bins = (span / 60 / _hours).ceil(), step = width / bins;
    final bars = List.generate(bins, (_) => <WorldKind, int>{});
    for (final event in events) {
      final since = event.from.difference(from).inMinutes;
      // Alerts are only known from when they were first seen here, and would
      // all stand at the end as if the week had got worse. And a volcano is
      // not new because it goes on when its ash is gone.
      if (event.alerts > 0 || event.sinceYear != null) continue;
      // What was going on before the week began says nothing about when.
      if (since <= 0 || since > span || !watches(event.kind)) continue;
      final bin = bars[math.min(bins - 1, since ~/ (60 * _hours))];
      bin[event.kind] = (bin[event.kind] ?? 0) + 1;
    }
    final most = bars.fold(1, (m, b) => math.max(m, b.values.fold(0, (a, n) => a + n)));
    final paint = Paint();
    for (final (i, bin) in bars.indexed) {
      var y = 40.0;
      final past = (i + 0.5) / bins <= at;
      for (final kind in WorldKind.values) {
        final n = bin[kind];
        if (n == null) continue;
        final high = 32 * n / most;
        paint.color = globe.colorOf(kind).withValues(alpha: past ? 1 : 0.35);
        canvas.drawRect(Rect.fromLTWH(inset + i * step + 1, y - high, math.max(1, step - 2), high), paint);
        y -= high;
      }
    }
    // Each day at its midnight, by the clock on the wall.
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final first = from.toLocal();
    var free = 0.0;
    for (var d = 1; d <= 8; d++) {
      final day = DateTime(first.year, first.month, first.day + d);
      final x = inset + width * day.difference(from).inMinutes / span;
      final text = TextPainter(
        text: TextSpan(
          text: '${names[day.weekday - 1]} ${day.day}',
          style: TextStyle(fontFamily: 'Barlow', fontSize: 13, color: look.soft),
        ),
        textScaler: scale.clamp(maxScaleFactor: 1.2),
        textDirection: TextDirection.ltr,
      )..layout();
      // In a narrow window not every day fits.
      if (x - text.width / 2 > free && x + text.width / 2 < size.width) {
        text.paint(canvas, Offset(x - text.width / 2, 60));
        free = x + text.width / 2 + 10;
      }
      text.dispose();
    }
  }

  @override
  bool shouldRepaint(_WeekPainter old) => true;
}

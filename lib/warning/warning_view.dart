/// The warning on the screen. A disc in the warning's colour opens over the
/// map and says what is the matter. Then it grows a point, like a map pin,
/// that touches the very line of the panel where it can be read again, and
/// pours into it.
///
/// It is all one drawing on one timeline ([WarningShow]): nothing is laid
/// out while it moves, and the map stays usable around it. A touch anywhere
/// sends it on its way.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../map/scenes/hazard_scene.dart';
import '../platform/feel.dart';
import '../theme/holdfast_colors.dart';
import '../theme/motion.dart';
import '../theme/night_filter.dart';
import '../weather/weather_view.dart' show alertIcon;
import 'warning.dart';

/// Runs one warning at a time. Tells its listeners when one starts and when
/// it is over; for the frames in between there is [clock].
class WarningShow extends ChangeNotifier {
  WarningShow(TickerProvider vsync)
    // At its own pace even where the system asks for less motion, which would
    // otherwise rush it past in a blink. That case has a still version.
    : clock = AnimationController(vsync: vsync, animationBehavior: AnimationBehavior.preserve) {
    clock.addStatusListener((status) {
      if (status != AnimationStatus.completed) return;
      _playing = false;
      notifyListeners();
    });
  }

  final AnimationController clock;

  /// The last one given. It stays after it is over: the panel then goes on
  /// knowing which question it was opened for.
  Warning? get warning => _warning;
  Warning? _warning;

  bool get playing => _playing;
  bool _playing = false;

  /// Smaller, and gone sooner: there is a road to watch.
  bool get driving => _driving;
  bool _driving = false;

  bool _moves = true;
  _Line? _line;

  // The beats, in seconds. A moment of nothing first: the panel may be
  // opening, or the map still arriving.
  static const _wait = 0.35, _open = 0.55, _aim = 0.42, _pour = 0.36, _land = 0.6;
  double _hold = 0;

  double get _aims => _wait + _open + _hold;
  double get _length => _aims + _aim + _pour + _land;

  void start(Warning warning, {required bool animate, bool driving = false}) {
    _warning = warning;
    _playing = true;
    _driving = driving;
    _moves = animate;
    _hold = driving
        ? 1.7
        : switch (warning.level) {
            WarningLevel.notice => 2.6,
            WarningLevel.soon => 3.2,
            WarningLevel.now => 4.0,
          };
    clock
      ..duration = Duration(milliseconds: (_length * 1000).round())
      ..forward(from: 0);
    if (warning.level == WarningLevel.now) {
      Feel.warn();
    } else {
      Feel.firm();
    }
    notifyListeners();
  }

  /// Read it: on to the panel.
  void hurry() {
    if (!_playing || clock.value * _length >= _aims) return;
    clock.forward(from: _aims / _length);
  }

  /// Where the moment is on the way from [from] to [to] seconds, eased.
  double _beat(double from, double to, [Curve curve = Curves.linear]) =>
      curve.transform(((clock.value * _length - from) / (to - from)).clamp(0.0, 1.0));

  _Pose get _pose {
    if (!_moves) {
      // No motion: it is there, pointing, and then it isn't.
      final there = clock.value * _length > _wait && clock.value * _length < _aims + _aim;
      return _Pose(size: there ? 1 : 0, words: there ? 1 : 0, shade: there ? 1 : 0, aim: 1, pour: 0, land: 0, waves: 0);
    }
    final opens = _wait, open = _wait + _open, aimed = _aims + _aim, poured = aimed + _pour;
    return _Pose(
      size: _beat(opens, open, Curves.easeOutBack),
      words: math.min(_beat(opens + 0.2, open + 0.05, Curves.easeOut), 1 - _beat(aimed - 0.08, aimed + 0.12)),
      shade: math.min(_beat(opens, open), 1 - _beat(_aims + 0.1, poured)),
      aim: _beat(_aims, aimed, Curves.easeInOutCubic),
      pour: _beat(aimed, poured, Curves.easeInCubic),
      land: _beat(poured - 0.04, _length, Curves.easeOutCubic),
      waves: math.max(0, math.min(clock.value * _length, _aims) - opens),
    );
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }
}

/// One moment of it. Everything runs from 0 to 1, except [waves], which is
/// for how many seconds they have been going out.
class _Pose {
  const _Pose({
    required this.size,
    required this.words,
    required this.shade,
    required this.aim,
    required this.pour,
    required this.land,
    required this.waves,
  });
  final double size, words, shade, aim, pour, land, waves;
}

/// Gives the panel the warning it is to be pointed at for.
class WarningScope extends InheritedNotifier<WarningShow> {
  const WarningScope({super.key, required WarningShow show, required super.child}) : super(notifier: show);

  static WarningShow? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WarningScope>()?.notifier;
}

/// Marks its child as the line the warning goes to.
class WarnedLine extends StatefulWidget {
  const WarnedLine({super.key, required this.on, required this.child});

  /// Off, it is only [child].
  final bool on;
  final Widget child;

  @override
  State<WarnedLine> createState() => _WarnedLineState();
}

class _WarnedLineState extends State<WarnedLine> implements _Line {
  WarningShow? _show;

  @override
  Rect? get place {
    final box = context.findRenderObject();
    if (!mounted || box is! RenderBox || !box.hasSize || !box.attached) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  void _leave() {
    // Another line may have taken over, as when the panel changes.
    if (identical(_show?._line, this)) _show!._line = null;
  }

  @override
  void dispose() {
    _leave();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _show = WarningScope.maybeOf(context);
    widget.on ? _show?._line = this : _leave();
    return widget.child;
  }
}

abstract interface class _Line {
  /// Where it is on the screen.
  Rect? get place;
}

/// Darkens the map behind the warning. It goes under the panel, which stays
/// as bright as it was.
class WarningShade extends StatelessWidget {
  const WarningShade(this.show, {super.key});
  final WarningShow show;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedBuilder(
      animation: show.clock,
      builder: (context, _) => show.playing && !show.driving
          ? ColoredBox(
              color: Colors.black.withValues(alpha: 0.5 * show._pose.shade),
              child: const SizedBox.expand(),
            )
          : const SizedBox.shrink(),
    ),
  );
}

/// The disc itself, over everything.
class WarningDisc extends StatelessWidget {
  const WarningDisc(this.show, {super.key, required this.room, required this.fallback});

  final WarningShow show;

  /// Where the map shows: what the disc has to itself.
  final Rect Function() room;

  /// The spot on the panel to point at when it has no line about this.
  final Offset Function() fallback;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: show,
    builder: (context, _) {
      final warning = show.warning;
      if (warning == null || !show.playing) return const SizedBox.shrink();
      final colors = HoldfastColors.of(context);
      final night = colors.onField == HoldfastColors.night.onField;
      final (field, ink) = switch (warning.level) {
        WarningLevel.now => (colors.now, colors.onField),
        WarningLevel.soon => (colors.soon, colors.onField),
        // Bright against the map, but not a colour that means danger.
        WarningLevel.notice when night => (colors.soon, colors.onField),
        WarningLevel.notice => (colors.onChrome, colors.chrome),
      };
      final words = _Words(warning, ink: ink);
      return Listener(
        // Anywhere, and whatever was touched still gets it: "Way out" has to
        // work the first time.
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => show.hurry(),
        child: AnimatedBuilder(
          animation: show.clock,
          child: words,
          builder: (context, words) {
            final pose = show._pose;
            final shape = _DiscShape.within(room(), small: show.driving);
            // The line is known by its place in the window. This may not start
            // at its corner: in the command centre there is a bar above.
            final corner = switch (context.findRenderObject()) {
              final RenderBox box when box.hasSize => box.localToGlobal(Offset.zero),
              _ => Offset.zero,
            };
            final line = show._line?.place?.shift(-corner);
            final inside = shape.words;
            return CustomPaint(
              painter: _WarningPainter(
                pose: pose,
                shape: shape,
                line: line,
                tip: line == null ? fallback() : _tipOn(line, shape.center),
                field: field,
                ink: ink,
                onPanel: colors.onField,
                edge: night ? const Color(0xFF8A1600) : null,
              ),
              child: Stack(
                children: [
                  if (pose.words > 0)
                    Positioned.fromRect(
                      rect: inside,
                      child: GestureDetector(
                        // Not through the disc to a marker nobody can see.
                        behavior: HitTestBehavior.opaque,
                        onTap: show.hurry,
                        child: Opacity(
                          opacity: pose.words,
                          child: Transform.scale(scale: 0.86 + 0.14 * pose.size, child: words),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      );
    },
  );

  /// On the edge of the line, near its start, where reading it begins.
  static Offset _tipOn(Rect line, Offset from) {
    final x = (line.left + math.min(line.width / 2, 120)).clamp(line.left, line.right);
    return Offset(x, from.dy < line.top ? line.top + math.min(14, line.height / 2) : line.center.dy);
  }
}

class _Words extends StatelessWidget {
  const _Words(this.warning, {required this.ink});
  final Warning warning;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final detail = '${warning.detail} ${warning.also}'.trim();
    return Semantics(
      // The panel's sentence reads itself out when it changes. A notice
      // doesn't change it, so this has to be said here.
      liveRegion: warning.level == WarningLevel.notice,
      label: '${warning.headline}. $detail',
      excludeSemantics: true,
      // Larger letters on a larger disc, and smaller ones before losing any.
      child: FittedBox(
        fit: BoxFit.contain,
        child: SizedBox(
          width: 268,
          child: DefaultTextStyle.merge(
            textAlign: TextAlign.center,
            style: TextStyle(color: ink),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (warning.hazard case final hazard?)
                  HazardScene(hazard.type, size: 84, moving: Motion.enabled(context), night: isNightVision(context))
                else
                  Icon(
                    warning.alert == null ? Icons.warning_rounded : alertIcon(warning.alert!),
                    size: 66,
                    color: ink,
                  ),
                const SizedBox(height: 8),
                Text(
                  warning.headline,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: text.headlineLarge?.copyWith(color: ink),
                ),
                const SizedBox(height: 8),
                Text(
                  detail,
                  maxLines: 6,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: ink, fontSize: 17, height: 1.3, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Where the disc sits and how large it is.
class _DiscShape {
  const _DiscShape(this.center, this.radius);
  final Offset center;
  final double radius;

  factory _DiscShape.within(Rect room, {required bool small}) {
    // As wide as the map, and tall enough to read even over a tall panel.
    final radius = math.min(math.min(room.width * 0.47, 270.0), math.max(room.height * 0.5, 150.0));
    return _DiscShape(room.center, small ? radius * 0.74 : radius);
  }

  /// The widest box that stays inside it with room to spare.
  Rect get words => Rect.fromCenter(center: center, width: radius * 1.5, height: radius * 1.42);
}

class _WarningPainter extends CustomPainter {
  _WarningPainter({
    required this.pose,
    required this.shape,
    required this.line,
    required this.tip,
    required this.field,
    required this.ink,
    required this.onPanel,
    required this.edge,
  });

  final _Pose pose;
  final _DiscShape shape;
  final Rect? line;
  final Offset tip;
  final Color field, ink, onPanel;

  /// In the dark the disc is nearly black, and needs an outline.
  final Color? edge;

  @override
  void paint(Canvas canvas, Size size) {
    if (pose.land > 0 && pose.land < 1) _landing(canvas);
    final radius = shape.radius * pose.size;
    if (radius <= 0 || pose.pour >= 1) return;
    _wavesOut(canvas, radius);

    canvas.save();
    if (pose.pour > 0) {
      // Into its own tip: the point stays where it is and takes in the rest.
      final left = 1 - pose.pour;
      canvas
        ..translate(tip.dx, tip.dy)
        ..scale(left)
        ..translate(-tip.dx, -tip.dy);
    }
    final outline = pin(shape.center, radius, tip, pose.aim);
    canvas
      ..drawPath(
        outline.shift(const Offset(0, 6)),
        Paint()
          ..color = Colors.black.withValues(alpha: 0.4)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14),
      )
      ..drawPath(outline, Paint()..color = field)
      // A thin line inside the rim, as on the folded panel's button.
      ..drawCircle(
        shape.center,
        math.max(0, radius - 9),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = ink.withValues(alpha: 0.28),
      );
    if (edge case final edge?) {
      canvas.drawPath(
        outline,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = edge,
      );
    }
    canvas.restore();
  }

  /// Slow rings going out from the disc, for as long as it says something.
  void _wavesOut(Canvas canvas, double radius) {
    const every = 0.95, lasts = 1.7;
    if (pose.aim > 0.6) return;
    for (var born = 0.15; born < pose.waves; born += every) {
      final age = (pose.waves - born) / lasts;
      if (age >= 1) continue;
      final gone = Curves.easeOutQuad.transform(age);
      canvas.drawCircle(
        shape.center,
        radius + shape.radius * 0.62 * gone,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7 * (1 - gone) + 1
          ..color = (edge ?? field).withValues(alpha: 0.6 * (1 - gone) * (1 - pose.aim)),
      );
    }
  }

  /// The line it went into lights up, and a ring runs out over the panel.
  void _landing(Canvas canvas) {
    final left = 1 - pose.land;
    if (line case final line?) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(line.inflate(8), const Radius.circular(12)),
        Paint()..color = onPanel.withValues(alpha: 0.2 * left),
      );
    }
    canvas.drawCircle(
      tip,
      6 + 64 * pose.land,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5 * left + 0.5
        ..color = onPanel.withValues(alpha: 0.7 * left),
    );
  }

  @override
  bool shouldRepaint(_WarningPainter old) => true;

  /// Only a drawing: what lies under it can be touched.
  @override
  bool? hitTest(Offset position) => false;
}

/// A disc around [center] with a point drawn out of it towards [tip], [aim]
/// of the way: a circle at 0, and at 1 a map pin standing on [tip].
@visibleForTesting
Path pin(Offset center, double radius, Offset tip, double aim) {
  final disc = Path()..addOval(Rect.fromCircle(center: center, radius: radius));
  final reach = (tip - center).distance;
  if (aim <= 0 || reach <= radius + 1) return disc;
  final along = (tip - center) / reach;
  final across = Offset(-along.dy, along.dx);
  final far = radius + (reach - radius) * aim;
  // Where the sides leave the disc: where a tangent to the point would, but
  // never so far round that the disc loses its shape.
  final open = math.min(math.acos(radius / far), 0.95);
  final end = center + along * far;
  Offset on(double side) => center + (along * math.cos(open) + across * (math.sin(open) * side)) * radius;
  Offset leaving(double side) => along * math.sin(open) - across * (math.cos(open) * side);
  final stretch = (far - radius * math.cos(open)) * 0.45;
  final left = on(1), right = on(-1);
  final out = left + leaving(1) * stretch, back = right + leaving(-1) * stretch;
  final neck = end - along * (stretch * 0.7);
  final point = Path()
    ..moveTo(left.dx, left.dy)
    ..cubicTo(out.dx, out.dy, neck.dx, neck.dy, end.dx, end.dy)
    ..cubicTo(neck.dx, neck.dy, back.dx, back.dy, right.dx, right.dy)
    ..lineTo(center.dx, center.dy)
    ..close();
  return Path.combine(PathOperation.union, disc, point);
}

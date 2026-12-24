import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../settings/app_settings.dart';
import '../theme/app_theme_mode.dart';
import '../theme/motion.dart';
import 'vehicle.dart';
import 'vehicle_model.dart';

/// Picks what you drive and its colour. The choice shows at once, here on
/// the turntable and on the road behind.
Future<void> showVehicleSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  barrierColor: Colors.black26,
  builder: (context) => const _VehicleSheet(),
);

/// How far things lean on the turntable, like the road on the tilted map.
const _lean = 50 * math.pi / 180;

class _VehicleSheet extends StatelessWidget {
  const _VehicleSheet();

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final text = Theme.of(context).textTheme, scheme = Theme.of(context).colorScheme;
    final night = settings.themeMode == AppThemeMode.nightVision;
    final paint = settings.vehicleColor.color;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Text('You on the road', style: text.titleLarge),
            ),
            _Turntable(vehicle: settings.vehicle, paint: paint, night: night, animate: Motion.enabled(context)),
            SizedBox(
              height: 92,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  for (final v in Vehicle.values)
                    if (v.drives)
                      _Choice(
                        label: v.label,
                        selected: v == settings.vehicle,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          settings.vehicle = v;
                        },
                        child: CustomPaint(
                          size: const Size(72, 52),
                          painter: VehiclePainter(vehicle: v, color: paint, angle: 0.9, night: night),
                        ),
                      ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final c in VehicleColor.values)
                    Semantics(
                      label: c.label,
                      button: true,
                      selected: c == settings.vehicleColor,
                      child: Tooltip(
                        message: c.label,
                        excludeFromSemantics: true,
                        child: InkResponse(
                          radius: 26,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            settings.vehicleColor = c;
                          },
                          child: SizedBox.square(
                            dimension: 48,
                            child: Center(
                              child: AnimatedContainer(
                                duration: Duration(milliseconds: Motion.enabled(context) ? 180 : 0),
                                width: c == settings.vehicleColor ? 40 : 32,
                                height: c == settings.vehicleColor ? 40 : 32,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: c.color,
                                  border: Border.all(
                                    color: c == settings.vehicleColor ? scheme.onSurface : scheme.outline,
                                    width: c == settings.vehicleColor ? 3 : 1,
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
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Text(
                'On foot you walk, by bike you ride and by train you are the train, in the same colour.',
                style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({required this.label, required this.selected, required this.onTap, required this.child});

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Material(
          color: selected ? scheme.primaryContainer : scheme.surfaceContainerHighest,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: selected ? BorderSide(color: scheme.primary, width: 2) : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              width: 88,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  child,
                  Text(
                    label,
                    maxLines: 1,
                    style: Theme.of(context).textTheme.labelMedium
                        ?.copyWith(color: selected ? scheme.onPrimaryContainer : scheme.onSurface),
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

/// Your vehicle turning slowly, to see it from every side. It holds still
/// when motion is off.
class _Turntable extends StatefulWidget {
  const _Turntable({required this.vehicle, required this.paint, required this.night, required this.animate});

  final Vehicle vehicle;
  final Color paint;
  final bool night, animate;

  @override
  State<_Turntable> createState() => _TurntableState();
}

class _TurntableState extends State<_Turntable> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(vsync: this, duration: const Duration(seconds: 9));

  @override
  void initState() {
    super.initState();
    if (widget.animate) _turn.repeat();
  }

  @override
  void didUpdateWidget(_Turntable old) {
    super.didUpdateWidget(old);
    if (widget.animate && !_turn.isAnimating) _turn.repeat();
    if (!widget.animate) _turn.stop();
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 170,
    child: RepaintBoundary(
      child: AnimatedBuilder(
        animation: _turn,
        builder: (context, _) => CustomPaint(
          painter: VehiclePainter(
            vehicle: widget.vehicle,
            color: widget.paint,
            angle: 0.9 + _turn.value * 2 * math.pi,
            night: widget.night,
            scale: 2.7,
            table: Theme.of(context).colorScheme.surfaceContainerHighest,
          ),
        ),
      ),
    ),
  );
}

/// One vehicle in the middle of the space, on a turntable of colour [table].
class VehiclePainter extends CustomPainter {
  const VehiclePainter({
    required this.vehicle,
    required this.color,
    required this.angle,
    this.night = false,
    this.scale = 1,
    this.table,
  });

  final Vehicle vehicle;
  final Color color;
  final double angle, scale;
  final bool night;
  final Color? table;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(size.width / 2, size.height / 2);
    if (table case final top?) {
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: 88 * scale, height: 88 * scale * math.cos(_lean)),
        Paint()..color = top,
      );
    }
    VehicleModel.of(vehicle, color, night: night).paint(canvas, angle: angle, lean: _lean, scale: scale);
  }

  @override
  bool shouldRepaint(VehiclePainter old) =>
      old.vehicle != vehicle || old.color != color || old.angle != angle || old.night != night || old.table != table;
}

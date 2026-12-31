/// The looks to choose from for the car's screen.
library;

import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../platform/feel.dart';
import '../settings/app_settings.dart';
import '../theme/choice_row.dart';

/// The colours a preview needs, the same as the car's (CarColors.kt, which has
/// the rest too). `road` is your own road.
typedef CarLook = ({
  Color land,
  Color green,
  Color water,
  Color street,
  Color streetEdge,
  Color mainRoad,
  Color highway,
  Color highwayEdge,
  Color road,
  Color roadFar,
  Color edge,
  Color card,
  Color button,
  Color onButton,
});

/// Your road stands out in each of them. The first is the usual one, and takes
/// the place of any that is no longer there.
enum CarTheme {
  sunny(
    'Sunny',
    'Light yellow roads, orange motorways',
    day: (
      land: Color(0xFFF2F0EA),
      green: Color(0xFFC3E2B0),
      water: Color(0xFF79C3EA),
      street: Color(0xFFFFFFFF),
      streetEdge: Color(0xFFC2BA9C),
      mainRoad: Color(0xFFFFF3B8),
      highway: Color(0xFFFFB648),
      highwayEdge: Color(0xFFB56A0A),
      road: Color(0xFF00796D),
      roadFar: Color(0xFF0B5C7A),
      edge: Color(0xFFFFFFFF),
      card: Color(0xFF0F4A5A),
      button: Color(0xFF0B6E78),
      onButton: Color(0xFFFFFFFF),
    ),
    dusk: (
      land: Color(0xFF1B2631),
      green: Color(0xFF1F3D35),
      water: Color(0xFF1F5377),
      street: Color(0xFF3E4E60),
      streetEdge: Color(0xFF101820),
      mainRoad: Color(0xFF605F4C),
      highway: Color(0xFF96602B),
      highwayEdge: Color(0xFF241404),
      road: Color(0xFF2FE3C6),
      roadFar: Color(0xFF5CC4F0),
      edge: Color(0xFF07222E),
      card: Color(0xFF0F4A5A),
      button: Color(0xFF0F7680),
      onButton: Color(0xFFFFFFFF),
    ),
  ),
  gold(
    'Gold',
    'Main roads and motorways in gold',
    day: (
      land: Color(0xFFF2F0EA),
      green: Color(0xFFC3E2B0),
      water: Color(0xFF79C3EA),
      street: Color(0xFFFFFFFF),
      streetEdge: Color(0xFFC2B98E),
      mainRoad: Color(0xFFFFE7A0),
      highway: Color(0xFFFFCB4D),
      highwayEdge: Color(0xFFA87A0C),
      road: Color(0xFF00796D),
      roadFar: Color(0xFF0B5C7A),
      edge: Color(0xFFFFFFFF),
      card: Color(0xFF0F4A5A),
      button: Color(0xFF0B6E78),
      onButton: Color(0xFFFFFFFF),
    ),
    dusk: (
      land: Color(0xFF1B2631),
      green: Color(0xFF1F3D35),
      water: Color(0xFF1F5377),
      street: Color(0xFF3E4E60),
      streetEdge: Color(0xFF101820),
      mainRoad: Color(0xFF6B6038),
      highway: Color(0xFF86681F),
      highwayEdge: Color(0xFF1E1604),
      road: Color(0xFF2FE3C6),
      roadFar: Color(0xFF5CC4F0),
      edge: Color(0xFF07222E),
      card: Color(0xFF0F4A5A),
      button: Color(0xFF0F7680),
      onButton: Color(0xFFFFFFFF),
    ),
  ),
  slate(
    'Slate',
    'White roads, blue-grey motorways',
    day: (
      land: Color(0xFFF2F0EA),
      green: Color(0xFFC3E2B0),
      water: Color(0xFF79C3EA),
      street: Color(0xFFFFFFFF),
      streetEdge: Color(0xFFB7BDC4),
      mainRoad: Color(0xFFFFFFFF),
      highway: Color(0xFFBCCBDB),
      highwayEdge: Color(0xFF6F869D),
      road: Color(0xFF00796D),
      roadFar: Color(0xFF0B5C7A),
      edge: Color(0xFFFFFFFF),
      card: Color(0xFF0F4A5A),
      button: Color(0xFF0B6E78),
      onButton: Color(0xFFFFFFFF),
    ),
    dusk: (
      land: Color(0xFF1B2631),
      green: Color(0xFF1F3D35),
      water: Color(0xFF1F5377),
      street: Color(0xFF3E4E60),
      streetEdge: Color(0xFF101820),
      mainRoad: Color(0xFF4B5D71),
      highway: Color(0xFF5C7590),
      highwayEdge: Color(0xFF0E1822),
      road: Color(0xFF2FE3C6),
      roadFar: Color(0xFF5CC4F0),
      edge: Color(0xFF07222E),
      card: Color(0xFF0F4A5A),
      button: Color(0xFF0F7680),
      onButton: Color(0xFFFFFFFF),
    ),
  ),
  sand(
    'Sand',
    'White roads, motorways in sand',
    day: (
      land: Color(0xFFF2F0EA),
      green: Color(0xFFC3E2B0),
      water: Color(0xFF79C3EA),
      street: Color(0xFFFFFFFF),
      streetEdge: Color(0xFFBFB9AB),
      mainRoad: Color(0xFFFFFFFF),
      highway: Color(0xFFD3CBB8),
      highwayEdge: Color(0xFF8E8369),
      road: Color(0xFF00796D),
      roadFar: Color(0xFF0B5C7A),
      edge: Color(0xFFFFFFFF),
      card: Color(0xFF0F4A5A),
      button: Color(0xFF0B6E78),
      onButton: Color(0xFFFFFFFF),
    ),
    dusk: (
      land: Color(0xFF1B2631),
      green: Color(0xFF1F3D35),
      water: Color(0xFF1F5377),
      street: Color(0xFF3E4E60),
      streetEdge: Color(0xFF101820),
      mainRoad: Color(0xFF55585B),
      highway: Color(0xFF716A5B),
      highwayEdge: Color(0xFF17140E),
      road: Color(0xFF2FE3C6),
      roadFar: Color(0xFF5CC4F0),
      edge: Color(0xFF07222E),
      card: Color(0xFF0F4A5A),
      button: Color(0xFF0F7680),
      onButton: Color(0xFFFFFFFF),
    ),
  ),
  graphite(
    'Graphite',
    'Quiet greys and a bold road',
    day: (
      land: Color(0xFFECEEEF),
      green: Color(0xFFCFE0C8),
      water: Color(0xFF93C6E2),
      street: Color(0xFFFFFFFF),
      streetEdge: Color(0xFFB9C0C5),
      mainRoad: Color(0xFFFFFFFF),
      highway: Color(0xFFD3DAE0),
      highwayEdge: Color(0xFF87929B),
      road: Color(0xFF13202A),
      roadFar: Color(0xFF13202A),
      edge: Color(0xFFFFFFFF),
      card: Color(0xFF1E272E),
      button: Color(0xFF13202A),
      onButton: Color(0xFFFFFFFF),
    ),
    dusk: (
      land: Color(0xFF20272D),
      green: Color(0xFF26382F),
      water: Color(0xFF2D5A74),
      street: Color(0xFF434E57),
      streetEdge: Color(0xFF12171B),
      mainRoad: Color(0xFF606C76),
      highway: Color(0xFF75808A),
      highwayEdge: Color(0xFF1A2025),
      road: Color(0xFFF2FBFF),
      roadFar: Color(0xFFF2FBFF),
      edge: Color(0xFF2B6F8D),
      card: Color(0xFF2D373F),
      button: Color(0xFFF2FBFF),
      onButton: Color(0xFF13202A),
    ),
  ),
  forest(
    'Forest',
    'Green, with white words',
    day: (
      land: Color(0xFFEEF3E8),
      green: Color(0xFFBBDDAA),
      water: Color(0xFF7CC4E3),
      street: Color(0xFFFFFFFF),
      streetEdge: Color(0xFFB9C4B4),
      mainRoad: Color(0xFFF6F1CF),
      highway: Color(0xFFF2C66E),
      highwayEdge: Color(0xFFB98A2C),
      road: Color(0xFF12754A),
      roadFar: Color(0xFF12754A),
      edge: Color(0xFFFFFFFF),
      card: Color(0xFF125C3C),
      button: Color(0xFF12754A),
      onButton: Color(0xFFFFFFFF),
    ),
    dusk: (
      land: Color(0xFF16241E),
      green: Color(0xFF1F4431),
      water: Color(0xFF1F5668),
      street: Color(0xFF37504A),
      streetEdge: Color(0xFF0C1511),
      mainRoad: Color(0xFF56756A),
      highway: Color(0xFFAD8A48),
      highwayEdge: Color(0xFF241B0A),
      road: Color(0xFF188050),
      roadFar: Color(0xFF188050),
      edge: Color(0xFFF4FFF9),
      card: Color(0xFF145A3B),
      button: Color(0xFF177A4A),
      onButton: Color(0xFFFFFFFF),
    ),
  ),
  sunset(
    'Sunset',
    'Pink and violet',
    day: (
      land: Color(0xFFF3EFF4),
      green: Color(0xFFCBE2BE),
      water: Color(0xFF8DBDEB),
      street: Color(0xFFFFFFFF),
      streetEdge: Color(0xFFC6BECB),
      mainRoad: Color(0xFFFFEBDD),
      highway: Color(0xFFFFBE8A),
      highwayEdge: Color(0xFFCF7E48),
      road: Color(0xFFC8006F),
      roadFar: Color(0xFFC8006F),
      edge: Color(0xFFFFFFFF),
      card: Color(0xFF23265C),
      button: Color(0xFFC8006F),
      onButton: Color(0xFFFFFFFF),
    ),
    dusk: (
      land: Color(0xFF24243F),
      green: Color(0xFF28433F),
      water: Color(0xFF36529B),
      street: Color(0xFF45466C),
      streetEdge: Color(0xFF14142A),
      mainRoad: Color(0xFF676892),
      highway: Color(0xFFC08A6A),
      highwayEdge: Color(0xFF2E1A1A),
      road: Color(0xFFFF5FAE),
      roadFar: Color(0xFFFF5FAE),
      edge: Color(0xFF33112C),
      card: Color(0xFF2B2D63),
      button: Color(0xFFC8006F),
      onButton: Color(0xFFFFFFFF),
    ),
  ),
  copper(
    'Copper',
    'Your road in warm copper',
    day: (
      land: Color(0xFFF1EFEA),
      green: Color(0xFFC3E2B0),
      water: Color(0xFF79C3EA),
      street: Color(0xFFFFFFFF),
      streetEdge: Color(0xFFC4BFB2),
      mainRoad: Color(0xFFFFFFFF),
      highway: Color(0xFFD9DDE0),
      highwayEdge: Color(0xFF8A9299),
      road: Color(0xFFB8480A),
      roadFar: Color(0xFFB8480A),
      edge: Color(0xFFFFFFFF),
      card: Color(0xFF1E272E),
      button: Color(0xFFB8480A),
      onButton: Color(0xFFFFFFFF),
    ),
    dusk: (
      land: Color(0xFF1B2631),
      green: Color(0xFF1F3D35),
      water: Color(0xFF1F5377),
      street: Color(0xFF3E4E60),
      streetEdge: Color(0xFF101820),
      mainRoad: Color(0xFF5C7086),
      highway: Color(0xFF6F7A84),
      highwayEdge: Color(0xFF14191D),
      road: Color(0xFFFF8A3C),
      roadFar: Color(0xFFFF8A3C),
      edge: Color(0xFF3A1A06),
      card: Color(0xFF2D373F),
      button: Color(0xFFFF8A3C),
      onButton: Color(0xFF2A1204),
    ),
  ),
  road(
    'Road',
    'The yellow and black of road signs',
    day: (
      land: Color(0xFFECEEEF),
      green: Color(0xFFCFE0C8),
      water: Color(0xFF93C6E2),
      street: Color(0xFFFFFFFF),
      streetEdge: Color(0xFFB9C0C5),
      mainRoad: Color(0xFFFFFFFF),
      highway: Color(0xFFD3DAE0),
      highwayEdge: Color(0xFF87929B),
      road: Color(0xFFFFC800),
      roadFar: Color(0xFFFFC800),
      edge: Color(0xFF1D2226),
      card: Color(0xFF1E272E),
      button: Color(0xFFFFC800),
      onButton: Color(0xFF1D2226),
    ),
    dusk: (
      land: Color(0xFF20272D),
      green: Color(0xFF26382F),
      water: Color(0xFF2D5A74),
      street: Color(0xFF434E57),
      streetEdge: Color(0xFF12171B),
      mainRoad: Color(0xFF606C76),
      highway: Color(0xFF8E99A2),
      highwayEdge: Color(0xFF1A2025),
      road: Color(0xFFFFD60A),
      roadFar: Color(0xFFFFD60A),
      edge: Color(0xFF1B1700),
      card: Color(0xFF2D373F),
      button: Color(0xFFFFD60A),
      onButton: Color(0xFF1D1A00),
    ),
  );

  const CarTheme(this.label, this.about, {required this.day, required this.dusk});

  final String label, about;
  final CarLook day, dusk;
}

/// Whether the car's map is light or dark as the car says, or always the same.
enum CarLight {
  car('With the car', Icons.directions_car_rounded),
  light('Light', Icons.light_mode_rounded),
  dark('Dark', Icons.dark_mode_rounded);

  const CarLight(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Picks the car's theme. A connected car changes at once.
Future<void> showCarThemeSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (context) => const CarThemeSheet(),
);

class CarThemeSheet extends StatelessWidget {
  const CarThemeSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final text = Theme.of(context).textTheme, scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Colours in the car', style: text.titleLarge),
            const SizedBox(height: 4),
            Text(
              'The card turns red in every theme when a hazard is on your road.',
              style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            ChoiceRow<CarLight>(
              options: {for (final light in CarLight.values) light: (light.label, light.icon)},
              selected: settings.carLight,
              onSelected: (light) {
                Feel.tick();
                settings.carLight = light;
              },
            ),
            const SizedBox(height: 8),
            Text(
              switch (settings.carLight) {
                CarLight.car => 'Light by day, and dark when your car says that it is.',
                CarLight.light => 'The map stays light after dark too. The car\'s own lists still go dark.',
                CarLight.dark => 'The map stays dark by day too. The car\'s own lists still go light.',
              },
              style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            for (final theme in CarTheme.values)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _ThemeCard(
                  theme: theme,
                  selected: theme == settings.carTheme,
                  onTap: () {
                    Feel.tick();
                    settings.carTheme = theme;
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ThemeCard extends StatelessWidget {
  const _ThemeCard({required this.theme, required this.selected, required this.onTap});

  final CarTheme theme;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: '${theme.label}. ${theme.about}.',
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: scheme.surfaceContainerHigh,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: selected ? scheme.primary : scheme.outlineVariant, width: selected ? 3 : 1),
        ),
        child: InkWell(
          onTap: onTap,
          child: Row(
            children: [
              // By day and after dark, side by side: you will drive in both.
              for (final look in [theme.day, theme.dusk])
                CustomPaint(size: const Size(74, 84), painter: _LookPainter(look)),
              const SizedBox(width: 14),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(theme.label, style: text.titleMedium),
                      Text(theme.about, style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Icon(
                  selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                  color: selected ? scheme.primary : scheme.outline,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A corner of the car's screen: streets, your road bending through them,
/// the card with a turn on it and the button.
class _LookPainter extends CustomPainter {
  const _LookPainter(this.look);

  final CarLook look;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..color = look.land);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void draw(Path path, Color color, double width) => canvas.drawPath(
      path,
      line
        ..color = color
        ..strokeWidth = width,
    );
    canvas.drawRect(Rect.fromLTRB(0, h * 0.44, w * 0.30, h * 0.86), Paint()..color = look.green);
    canvas.drawOval(Rect.fromLTRB(w * 0.72, h * 0.56, w * 1.3, h * 1.2), Paint()..color = look.water);
    void both(Path path, Color edge, Color color, double width) {
      draw(path, edge, width + 1.5);
      draw(path, color, width);
    }

    both(
      Path()
        ..moveTo(0, h * 0.52)
        ..lineTo(w, h * 0.40),
      look.streetEdge,
      look.street,
      3.5,
    );
    both(
      Path()
        ..moveTo(0, h * 0.80)
        ..lineTo(w, h * 0.68),
      look.streetEdge,
      look.mainRoad,
      6,
    );
    both(
      Path()
        ..moveTo(w * 0.20, 0)
        ..lineTo(w * 0.32, h),
      look.highwayEdge,
      look.highway,
      8,
    );
    final road = Path()
      ..moveTo(w * 0.64, h)
      ..lineTo(w * 0.58, h * 0.60)
      ..quadraticBezierTo(w * 0.56, h * 0.46, w * 0.72, h * 0.43)
      ..lineTo(w, h * 0.38);
    draw(road, look.edge, 12);
    line.shader = ui.Gradient.linear(Offset(0, h), Offset(0, h * 0.38), [look.road, look.roadFar]);
    draw(road, look.road, 8);
    line.shader = null;

    final card = RRect.fromRectAndRadius(Rect.fromLTWH(6, 6, w - 12, 20), const Radius.circular(6));
    canvas.drawRRect(card, Paint()..color = look.card);
    draw(
      Path()
        ..moveTo(15, 21)
        ..lineTo(15, 16)
        ..lineTo(22, 16)
        ..moveTo(19.5, 13)
        ..lineTo(22.5, 16)
        ..lineTo(19.5, 19),
      Colors.white,
      2,
    );
    draw(
      Path()
        ..moveTo(31, 16)
        ..lineTo(w - 16, 16),
      Colors.white,
      3,
    );
    final button = RRect.fromRectAndRadius(Rect.fromLTWH(6, h - 20, 30, 14), const Radius.circular(7));
    canvas.drawRRect(button, Paint()..color = look.button);
    draw(
      Path()
        ..moveTo(14, h - 13)
        ..lineTo(28, h - 13),
      look.onButton,
      2.5,
    );
  }

  @override
  bool shouldRepaint(_LookPainter old) => old.look != look;
}

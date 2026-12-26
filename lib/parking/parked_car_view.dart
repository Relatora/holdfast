/// The car on the map, in the search, and the sheet that leads back to it.
library;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';

import '../pois/poi.dart' show distanceMeters, formatDistance;
import '../theme/night_filter.dart';
import 'parked_car.dart';
import 'parking_choice.dart';

/// "just now", "25 min ago", "3 h ago", "2 days ago"
String parkedFor(Duration ago) => switch (ago) {
  _ when ago.inMinutes < 2 => 'just now',
  _ when ago.inMinutes < 60 => '${ago.inMinutes} min ago',
  _ when ago.inHours < 48 => '${ago.inHours} h ago',
  _ => '${ago.inDays} days ago',
};

/// The car where it stands. A tap opens [showParkedCarSheet].
Marker parkedCarMarker(BuildContext context, ParkedSpot spot, VoidCallback onTap) => Marker(
  key: const ValueKey('parked-car'),
  point: spot.at,
  width: 48,
  height: 56,
  alignment: Alignment.topCenter,
  child: Semantics(
    button: true,
    label: 'Your car, parked ${parkedFor(DateTime.now().difference(spot.since))}',
    child: GestureDetector(
      onTap: onTap,
      child: CustomPaint(
        painter: _PinPainter(nightSafe(context, parkingBlue), nightSafe(context, Colors.white)),
        child: Align(
          alignment: const Alignment(0, -0.5),
          child: Icon(Icons.directions_car_filled_rounded, color: nightSafe(context, Colors.white), size: 26),
        ),
      ),
    ),
  ),
);

/// A round pin with its point on the spot.
class _PinPainter extends CustomPainter {
  const _PinPainter(this.color, this.edge);
  final Color color, edge;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2 - 3, c = Offset(size.width / 2, r + 3);
    final pin = Path.combine(
      PathOperation.union,
      Path()..addOval(Rect.fromCircle(center: c, radius: r)),
      Path()
        ..moveTo(c.dx - r * 0.55, c.dy + r * 0.7)
        ..lineTo(c.dx, size.height)
        ..lineTo(c.dx + r * 0.55, c.dy + r * 0.7)
        ..close(),
    );
    canvas
      ..drawShadow(pin, Colors.black, 3, false)
      ..drawPath(pin, Paint()..color = color)
      ..drawPath(
        pin,
        Paint()
          ..color = edge
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
  }

  @override
  bool shouldRepaint(_PinPainter old) => old.color != color;
}

/// The car in the search, before anything is typed: the way back to it, or
/// with [onPark] a place to say where it is.
class ParkedCarTile extends StatelessWidget {
  const ParkedCarTile({super.key, required this.car, required this.onOpen, this.onPark, this.from});

  final ParkedCar car;
  final VoidCallback onOpen;
  final VoidCallback? onPark;
  final LatLng? from;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: car,
    builder: (context, _) {
      final spot = car.spot, from = this.from;
      if (spot == null) {
        return onPark == null
            ? const SizedBox.shrink()
            : ListTile(
                leading: const Icon(Icons.local_parking_rounded),
                title: const Text('Save where I parked'),
                subtitle: const Text('The spot you are at now, to find the car again'),
                onTap: onPark,
              );
      }
      return ListTile(
        leading: const Icon(Icons.directions_car_filled_rounded),
        title: const Text('Your car'),
        subtitle: Text(
          ['Parked ${parkedFor(DateTime.now().difference(spot.since))}', if (spot.note.isNotEmpty) spot.note].join(' · '),
        ),
        trailing: from == null
            ? null
            : Text(formatDistance(distanceMeters(from.latitude, from.longitude, spot.at.latitude, spot.at.longitude))),
        onTap: onOpen,
      );
    },
  );
}

/// What can be done about the car: walk to it, say it is where you are now,
/// or forget it.
enum ParkedCarChoice { walk, here, forget }

Future<ParkedCarChoice?> showParkedCarSheet(BuildContext context, ParkedCar car, {LatLng? from}) =>
    showModalBottomSheet<ParkedCarChoice>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _ParkedCarSheet(car: car, from: from),
    );

class _ParkedCarSheet extends StatefulWidget {
  const _ParkedCarSheet({required this.car, required this.from});
  final ParkedCar car;
  final LatLng? from;

  @override
  State<_ParkedCarSheet> createState() => _ParkedCarSheetState();
}

class _ParkedCarSheetState extends State<_ParkedCarSheet> {
  /// The one this is about: "it is parked where I am now" makes another.
  late final _spot = widget.car.spot;
  late final _note = TextEditingController(text: _spot?.note);

  @override
  void dispose() {
    // Also when the sheet is swiped away: nobody looks for a Save button to
    // write down "level 3".
    final text = _note.text, car = widget.car;
    if (_spot != null && _spot.note != text.trim()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (identical(car.spot, _spot)) car.note(text);
      });
    }
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final spot = _spot, from = widget.from;
    if (spot == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Your car', style: theme.textTheme.titleLarge),
            Text(
              [
                'Parked ${parkedFor(DateTime.now().difference(spot.since))}',
                if (from != null)
                  '${formatDistance(distanceMeters(from.latitude, from.longitude, spot.at.latitude, spot.at.longitude))} from you',
              ].join(' · '),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _note,
              maxLength: 80,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Note', hintText: 'Level 3, by the lift', counterText: ''),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, ParkedCarChoice.walk),
              icon: const Icon(Icons.directions_walk_rounded),
              label: const Text('Walk to my car'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => Navigator.pop(context, ParkedCarChoice.here),
              child: const Text('It is parked where I am now'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, ParkedCarChoice.forget),
              child: const Text('Remove this spot'),
            ),
          ],
        ),
      ),
    );
  }
}

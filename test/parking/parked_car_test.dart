import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/parking/parked_car.dart';
import 'package:holdfast/parking/parked_car_view.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _lot = LatLng(43.65, -79.38);

/// [metres] north of the lot.
LatLng _north(double metres) => LatLng(_lot.latitude + metres / 111195, _lot.longitude);

void main() {
  late SharedPreferences prefs;
  late ParkedCar car;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    car = ParkedCar.from(prefs);
  });

  test('the spot and its note survive a restart, until it is removed', () {
    car
      ..park(_lot, now: DateTime(2026, 12, 26, 9))
      ..note('  Level 3 ');
    final again = ParkedCar.from(prefs).spot!;
    expect(again.at, _lot);
    expect(again.since.toLocal(), DateTime(2026, 12, 26, 9));
    expect(again.note, 'Level 3');
    car.forget();
    expect(ParkedCar.from(prefs).spot, isNull);
  });

  test('what cannot be read is no parked car, not a crash', () async {
    for (final bad in ['', 'x', '[]', '{"lat":1}', '{"lat":200,"lon":0,"since":"2026-12-26"}', '{"lat":1,"lon":1,"since":"soon"}']) {
      await prefs.setString('parkedCar', bad);
      expect(ParkedCar.from(prefs).spot, isNull, reason: bad);
    }
  });

  test('unplugged where it was saved by hand, the note stays; elsewhere it is a new spot', () {
    car
      ..park(_lot)
      ..note('By the lift')
      ..leftAt(_north(40));
    expect(car.spot!.note, 'By the lift');
    car.leftAt(_north(300));
    expect(car.spot!.at, _north(300));
    expect(car.spot!.note, isEmpty);
  });

  test('driven away, it is no longer there', () {
    car
      ..park(_lot)
      ..droveTo(_north(100));
    expect(car.spot, isNotNull, reason: 'still in the parking lot');
    car.droveTo(_north(400));
    expect(car.spot, isNull);
  });

  test('how long ago', () {
    expect(parkedFor(const Duration(seconds: 30)), 'just now');
    expect(parkedFor(const Duration(minutes: 25)), '25 min ago');
    expect(parkedFor(const Duration(hours: 3)), '3 h ago');
    expect(parkedFor(const Duration(days: 2, hours: 3)), '2 days ago');
  });

  testWidgets('the search offers to save the spot, then leads back to it', (tester) async {
    final asked = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ParkedCarTile(
            car: car,
            from: _north(500),
            onOpen: () => asked.add('open'),
            onPark: () => asked.add('park'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Save where I parked'));
    car.park(_lot);
    await tester.pump();
    expect(find.text('Your car'), findsOneWidget);
    expect(find.text('500 m'), findsOneWidget);
    await tester.tap(find.text('Your car'));
    expect(asked, ['park', 'open']);
  });

  testWidgets('a note is kept however the sheet is closed', (tester) async {
    car.park(_lot);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(onPressed: () => showParkedCarSheet(context, car), child: const Text('Open')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Level 3');
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Walk to my car'), findsNothing);
    expect(car.spot!.note, 'Level 3');
  });
}

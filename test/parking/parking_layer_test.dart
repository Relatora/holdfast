import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/deck/answer_deck.dart';
import 'package:holdfast/map/map_palette.dart';
import 'package:holdfast/parking/parking_choice.dart';
import 'package:holdfast/pois/poi.dart';
import 'package:holdfast/routing/directions.dart';
import 'package:holdfast/routing/router.dart';
import 'package:holdfast/theme/app_theme.dart';
import 'package:holdfast/theme/holdfast_colors.dart';
import 'package:material_ui/material_ui.dart';

import '../photo.dart';
import '../routing/router_test.dart' show se, sw, town;

Poi _lot(String id, double lon, [Map<String, String> tags = const {}, String name = '']) =>
    Poi(id: id, category: PoiCategory.parking, name: name, latitude: 45, longitude: lon, tags: tags);

void main() {
  testWidgets('a bar under the parking cards is for a mouse', (tester) async {
    final directions = Directions(
      loadPack: (_) async => town().build(),
      mapCenter: () => sw,
      locate: () async => sw,
      parkingNear: (_) => [_lot('a', -74.98676), _lot('b', -74.9892)],
    );
    addTearDown(directions.dispose);
    await tester.runAsync(
      () => directions.open(to: se, label: 'The shop', regionId: 'town', avoid: const [], by: TravelMode.car),
    );
    await ownLetters(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Material(
          child: DeckScope(
            field: HoldfastColors.dusk.clear,
            onAction: HoldfastColors.dusk.clear,
            child: Center(
              child: SizedBox(width: 200, child: ParkingStrip(directions: directions, onPick: (_) {})),
            ),
          ),
        ),
      ),
    );
    final before = tester.getTopLeft(find.text('At the door')).dx;
    await tester.drag(find.text('At the door'), const Offset(-60, 0));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getTopLeft(find.text('At the door')).dx, lessThan(before), reason: 'there is more to see');
    await photo(tester, 'parking-cards-${debugDefaultTargetPlatformOverride!.name}');
    final phone = debugDefaultTargetPlatformOverride == TargetPlatform.android;
    expect(find.byType(Scrollbar), phone ? findsNothing : findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.windows}));

  testWidgets('the parking around the place is on the map, and picked there', (tester) async {
    final directions = Directions(
      loadPack: (_) async => town().build(),
      mapCenter: () => sw,
      locate: () async => sw,
      parkingNear: (_) => [_lot('a', -74.98676, {'fee': 'no'}), _lot('b', -74.9892)],
    );
    addTearDown(directions.dispose);
    await tester.runAsync(
      () => directions.open(to: se, label: 'The shop', regionId: 'town', avoid: const [], by: TravelMode.car),
    );
    final map = MapController();
    var looked = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: FlutterMap(
          mapController: map,
          options: MapOptions(initialCenter: se, initialZoom: 12),
          children: [
            ListenableBuilder(
              listenable: directions,
              builder: (context, _) => ParkingLayer(
                directions: directions,
                map: MapPalette.day,
                onPick: directions.park,
                onLook: () => looked++,
              ),
            ),
          ],
        ),
      ),
    );
    // Too far out to tell them apart: one sign that leads in.
    expect(find.bySemanticsLabel(RegExp('^Park here')), findsNothing);
    await tester.tap(find.textContaining('Parking', findRichText: true));
    expect(looked, 1);

    map.move(se, 17);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('^Park here')), findsNWidgets(2));
    expect(find.byIcon(Icons.flag_rounded), findsNothing, reason: 'the way ends at the door');
    await tester.tap(find.bySemanticsLabel(RegExp('^Park here: Parking lot, 60 m')));
    await tester.pumpAndSettle();
    expect(directions.parkedAt!.lot.id, 'a');
    expect(find.bySemanticsLabel(RegExp('^You park here')), findsOneWidget);
    await tester.tap(find.byIcon(Icons.flag_rounded));
    await tester.pumpAndSettle();
    expect(directions.parkedAt, isNull);
    expect(directions.destination, se);
  });

  test('a lot is told from the next by what is known about it', () {
    expect(parkingInShort(_lot('a', 0, {'fee': 'no', 'access': 'customers'})), 'Customers only');
    expect(parkingInShort(_lot('a', 0, {'fee': 'yes'}, 'Green P')), 'Paid');
    expect(parkingInShort(_lot('a', 0, {'fee': 'yes', 'charge': '4 CAD/hour'}, 'Green P')), '4 CAD/hour');
    expect(parkingInShort(_lot('a', 0, {'fee': 'yes', 'charge': 'First hour is free. \$1 per 1/2 hour.'})), 'See price');
    expect(parkingInShort(_lot('a', 0, const {}, 'Green P')), 'Green P');
    expect(parkingInShort(_lot('a', 0, {'capacity': '45'})), '45 spaces');
    expect(parkingInShort(_lot('a', 0)), 'Parking lot');
  });
}

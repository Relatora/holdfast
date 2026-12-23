import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/placement/place_flow.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a drill searches only this device, and does not blame offline mode', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PlacementBanner(
          type: HazardType.gasLeak,
          practice: true,
          searchOffline: (_) async => const [],
          searchOnline: null,
          onResult: (_) {},
          onCancel: () {},
        ),
      ),
    ));
    await tester.enterText(find.byType(TextField), 'nowhere road');
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.textContaining('Drills search only the map on this device'), findsOneWidget);
    expect(find.textContaining('Offline mode'), findsNothing);
  });
}

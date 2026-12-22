import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/hazards/hazard_engine.dart';
import 'package:holdfast/map/hazard_marker.dart';
import 'package:material_ui/material_ui.dart';

final _now = DateTime.utc(2026, 12, 22, 12);

Hazard _fire({DateTime? planned}) => Hazard(
  id: 'h',
  type: HazardType.fire,
  severity: HazardSeverity.extreme,
  latitude: 42.97,
  longitude: -82.4,
  reportedBy: 'a',
  reportedAt: _now,
  details: hazardDetails(startsAt: planned),
);

void main() {
  test('a marker says in words what its look says', () {
    expect(hazardMarkerLabel(_fire(), HazardStatus.verified, now: _now), 'Fire, extreme severity, confirmed');
    expect(
      hazardMarkerLabel(_fire(planned: _now.add(const Duration(hours: 5))), HazardStatus.unverified, now: _now),
      'Fire, planned, extreme severity, not confirmed yet',
    );
  });

  testWidgets('a screen reader can find a marker and press it', (tester) async {
    final handle = tester.ensureSemantics();
    final hazard = _fire();
    var pressed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: GestureDetector(
            onTap: () => pressed++,
            child: HazardMarker(hazard: hazard, assessment: assessHazard(hazard, _now), animate: false),
          ),
        ),
      ),
    );
    final marker = find.bySemanticsLabel(RegExp('^Fire, extreme severity'));
    expect(marker, findsOneWidget);
    await tester.tap(marker);
    expect(pressed, 1);
    handle.dispose();
  });

  test('votes read as a sentence', () {
    expect(describeVotes(assessHazard(_fire(), _now)), 'No confirmations yet');
  });
}

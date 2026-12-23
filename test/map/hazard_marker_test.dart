import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/hazards/hazard.dart';
import 'package:holdfast/hazards/hazard_details.dart';
import 'package:holdfast/hazards/hazard_engine.dart';
import 'package:holdfast/map/hazard_marker.dart';
import 'package:holdfast/map/scenes/hazard_scene.dart';
import 'package:material_ui/material_ui.dart';

final _now = DateTime.utc(2026, 12, 22, 12);

HazardVote _vote(String device, [VoteKind kind = VoteKind.confirm]) =>
    HazardVote(deviceId: device, kind: kind, at: _now, distanceMeters: 200);

Hazard _fire({DateTime? planned, List<HazardVote> votes = const []}) => Hazard(
  id: 'h',
  type: HazardType.fire,
  severity: HazardSeverity.extreme,
  latitude: 42.97,
  longitude: -82.4,
  reportedBy: 'a',
  reportedAt: _now,
  details: hazardDetails(startsAt: planned),
  votes: votes,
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

  testWidgets('a marker shows an hourglass until it is confirmed, then a check mark', (tester) async {
    Future<void> show(Hazard hazard) => tester.pumpWidget(
      MaterialApp(
        home: Center(child: HazardMarker(hazard: hazard, assessment: assessHazard(hazard, _now), animate: false)),
      ),
    );
    final hourglass = find.byIcon(Icons.hourglass_top_rounded), check = find.byIcon(Icons.check_rounded);

    await show(_fire());
    expect((hourglass.evaluate().length, check.evaluate().length), (1, 0));
    await show(_fire(votes: [_vote('b')]));
    expect((hourglass.evaluate().length, check.evaluate().length), (1, 0), reason: 'one of the two it needs');
    await show(_fire(votes: [_vote('b'), _vote('c')]));
    await tester.pump();
    expect((hourglass.evaluate().length, check.evaluate().length), (0, 1));
    await show(_fire(votes: [_vote('b'), _vote('c'), _vote('d', VoteKind.clear)]));
    await tester.pump();
    expect(find.byIcon(Icons.question_mark_rounded), findsOneWidget);
  });

  testWidgets('the badge sits beside the icon, moving or still', (tester) async {
    for (final animate in [true, false]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: HazardMarker(hazard: _fire(), assessment: assessHazard(_fire(), _now), animate: animate),
          ),
        ),
      );
      final icon = tester.getRect(find.byType(HazardScene));
      final badge = tester.getRect(find.byType(HazardStatusBadge));
      expect(badge.left, greaterThan(icon.center.dx), reason: 'animate: $animate');
      expect(badge.bottom, lessThan(icon.center.dy), reason: 'animate: $animate');
    }
    await tester.pumpWidget(const SizedBox());
  });

  test('each confirmation closes more of the ring', () {
    double share(List<HazardVote> votes) => assessHazard(_fire(votes: votes), _now).confirmedShare;
    expect(share([]), 0);
    expect(share([_vote('b')]), 0.5);
    expect(share([_vote('b'), _vote('c')]), 1);
    expect(share([_vote('a'), _vote('a')]), 0, reason: 'the reporter cannot confirm their own report');
  });

  test('votes read as a sentence', () {
    expect(describeVotes(assessHazard(_fire(), _now)), 'No confirmations yet');
    expect(describeVotes(assessHazard(_fire(votes: [_vote('b')]), _now)), 'Confirmations worth 1 of the 2 needed');
    expect(describeVotes(assessHazard(_fire(votes: [_vote('b'), _vote('c')]), _now)), 'Confirmations worth 2');
  });
}
